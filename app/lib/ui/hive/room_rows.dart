// The lines of a room's talk. What agents say has no bubble: a mark and a name, then the
// words, their point first. What the person says is a block of their colour. An answer hangs
// on a hook under what it answers. A task done is a cell that fills, with what it made folded
// under it; whatever else happened is said small.
//
// ```
//   ◉ Codex
//   只看 lib/auth 就够吗？
//   ╰ ✳ Claude
//     够，别的地方没调用它。
//                          19 分钟前
//   ⬢ 找出重复提交                       ▬▭▭▭▭ 1/5
//     Codex 已完成 · 14 分钟 · 4 个文件 ⌄
//   找到了：连点两次会发出两个请求。
//   看原文 · 197 字 ⌄
//                      ( 好，先发测试版。 )
// ```

import 'dart:async';
import 'dart:math';

import 'package:dsh_client/dsh_client.dart' show RoomFile, headlineOf;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../feel/feel.dart';
import '../../l10n/l10n.dart';
import '../../state/hive_state.dart';
import '../chat/render/markdown_body.dart';
import '../common/expand_reveal.dart';
import '../common/fluid_bits.dart';
import '../common/pressable.dart';
import '../common/sliding_number.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';
import 'hive_bits.dart';
import 'hive_files.dart';
import 'hive_layout.dart' show hiveHexagon;
import 'hive_tint.dart';
import 'room_entries.dart';
import 'room_live.dart' show roomSpan;
import 'room_made.dart';

/// The air over [entry].
double roomGap(RoomEntry entry) => switch (entry) {
  RoomSaid(settles: true) => 7,
  RoomSaid(goesOn: true) || RoomAsked(goesOn: true) => 10,
  RoomSaid(under: true) => 10,
  RoomNote() => 12,
  _ => 22,
};

/// What [seat] is called in the room, which may be before it ever spoke.
String roomCellName(HiveRoom room, HiveCell? cell) {
  if (cell == null) return '';
  final id = room.cells.entries.where((each) => each.key != HiveCell.you && each.value == cell.id).firstOrNull?.key;
  final seat = id == null ? null : room.view.seats[id];
  return seat != null ? hiveSeatName(seat) : cell.name;
}

class RoomRow extends StatelessWidget {
  const RoomRow({
    super.key,
    required this.entry,
    required this.room,
    required this.model,
    required this.now,
    required this.fresh,
    required this.onEnter,
  });

  final RoomEntry entry;
  final HiveRoom room;
  final HiveModel model;
  final int now;

  /// It just happened: what there is to it plays, once.
  final bool fresh;
  final ValueChanged<HiveCell> onEnter;

  @override
  Widget build(BuildContext context) => switch (entry) {
    RoomPause(:final time) => _Pause(hiveAgo(context.l10n, time, now)),
    final RoomSaid said when said.event.from == HiveCell.you => _Mine(said: said, room: room),
    final RoomSaid said => _Theirs(said: said, room: room, model: model, onEnter: onEnter),
    final RoomAsked asked => _Asked(asked: asked, room: room, model: model, onEnter: onEnter),
    RoomAnswered(:final text) => _Block(text: text),
    final RoomFinished done => _Finished(done: done, room: room, model: model, fresh: fresh),
    RoomNote(:final event) => _Note(event: event, room: room, model: model),
  };
}

class _Pause extends StatelessWidget {
  const _Pause(this.time);

  final String time;

  @override
  Widget build(BuildContext context) => Text(
    time,
    textAlign: TextAlign.center,
    style: AppType.tabular(Theme.of(context).textTheme.labelSmall!.copyWith(color: DshColors.of(context).textTertiary)),
  );
}

void _copy(BuildContext context, String text) {
  Feel.press();
  unawaited(Clipboard.setData(ClipboardData(text: text)));
  ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(context.l10n.commonCopied)));
}

List<RoomFile> _filesOf(HiveRoom room, HiveEvent event) =>
    room.view.records.where((record) => record.id == event.id).firstOrNull?.files ?? const [];

/// The person's own words.
class _Mine extends StatelessWidget {
  const _Mine({required this.said, required this.room});

  final RoomSaid said;
  final HiveRoom room;

  @override
  Widget build(BuildContext context) {
    final event = said.event, files = _filesOf(room, event);
    final to = room.cells.entries.where((each) => each.value == event.to.firstOrNull).firstOrNull?.key;
    final seat = event.all ? null : room.view.seats[to];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.end,
      spacing: 6,
      children: [
        _Block(
          text: event.text,
          lead: seat == null ? null : _To(agent: seat.agent, name: hiveSeatName(seat)),
        ),
        if (files.isNotEmpty) HiveSaidFiles(room: room.id, files: files, watch: room.source.watch),
      ],
    );
  }
}

/// A block of the person's colour, on their side.
class _Block extends StatelessWidget {
  const _Block({required this.text, this.lead});

  final String text;
  final Widget? lead;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context), dark = theme.brightness == Brightness.dark;
    return Align(
      alignment: AlignmentDirectional.centerEnd,
      child: Padding(
        padding: const EdgeInsetsDirectional.only(start: 56),
        child: HoldLift(
          onLongPress: () => _copy(context, text),
          child: DecoratedBox(
            decoration: ShapeDecoration(
              color: theme.colorScheme.primary.withValues(alpha: dark ? 0.24 : 0.13),
              shape: const RoundedSuperellipseBorder(borderRadius: AppShape.radiusLg),
            ),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 9, 14, 10),
              child: _Lines(text: text, lead: lead),
            ),
          ),
        ),
      ),
    );
  }
}

/// 「@ ◉ Codex」: the sign first, then who, by mark and by name. On a tint of its own, or it
/// would read as who speaks.
class _To extends StatelessWidget {
  const _To({required this.agent, required this.name});

  final String agent;
  final String name;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context), scheme = theme.colorScheme;
    final style = theme.textTheme.bodyMedium?.copyWith(color: scheme.primary, fontWeight: FontWeight.w600, height: 1.3);
    return DecoratedBox(
      decoration: ShapeDecoration(
        color: scheme.primary.withValues(alpha: theme.brightness == Brightness.dark ? 0.2 : 0.09),
        shape: const RoundedSuperellipseBorder(borderRadius: BorderRadius.all(Radius.circular(8))),
      ),
      child: Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(6, 1, 7, 2),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('@', style: style),
            const SizedBox(width: 3),
            HiveGlyph(agent, name: name, size: 14),
            const SizedBox(width: 4),
            Text(name, style: style),
          ],
        ),
      ),
    );
  }
}

/// Words as they are: a line of text with whom it is for in front of it, or marked up.
class _Lines extends StatelessWidget {
  const _Lines({required this.text, this.lead});

  final String text;
  final Widget? lead;

  static final _marked = RegExp(r'[\n`*_#\[|>]');

  @override
  Widget build(BuildContext context) {
    final words = text.trim(), theme = Theme.of(context);
    if (!words.contains(_marked)) {
      return Text.rich(
        TextSpan(
          children: [
            if (lead case final lead?)
              WidgetSpan(
                alignment: PlaceholderAlignment.middle,
                // The line it stands in scales it already.
                child: MediaQuery.withNoTextScaling(
                  child: Padding(padding: const EdgeInsetsDirectional.only(end: 7), child: lead),
                ),
              ),
            TextSpan(text: words),
          ],
        ),
        style: theme.textTheme.bodyMedium?.copyWith(height: 1.55),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      spacing: 5,
      children: [?lead, _Marked(words)],
    );
  }
}

/// Marked up words, of the size of the lines around them: the chat's own are a size up.
class _Marked extends StatelessWidget {
  const _Marked(this.text);

  final String text;

  /// The markdown keeps what it works out off a theme with that theme.
  static final _sized = Expando<ThemeData>();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context), type = theme.textTheme;
    return Theme(
      data: _sized[theme] ??= theme.copyWith(
        textTheme: type.copyWith(
          bodyLarge: type.bodyLarge?.copyWith(fontSize: type.bodyMedium?.fontSize, height: 1.55),
        ),
      ),
      child: MarkdownBody(text: text, selectable: false),
    );
  }
}

/// Who speaks, over the words, and where they are in a room on more than one device.
class _Name extends StatelessWidget {
  const _Name({required this.cell, required this.room, required this.model, required this.onEnter});

  final HiveCell? cell;
  final HiveRoom room;
  final HiveModel model;
  final ValueChanged<HiveCell> onEnter;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context), cell = this.cell, name = roomCellName(room, cell);
    return Align(
      alignment: AlignmentDirectional.centerStart,
      child: Pressable(
        onTap: cell == null ? null : () => onEnter(cell),
        semanticLabel: cell == null ? null : context.l10n.hiveOpenChatOf(name),
        behavior: HitTestBehavior.opaque,
        child: Padding(
          padding: const EdgeInsets.only(bottom: 4),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            spacing: 7,
            children: [
              HiveGlyph.of(cell, size: 18),
              Flexible(
                child: Text.rich(
                  TextSpan(
                    text: name,
                    children: [
                      if (room.spread && cell != null)
                        if (model.placeOf(cell) case final place?)
                          TextSpan(
                            text: '  $place',
                            style: theme.textTheme.labelMedium?.copyWith(color: DshColors.of(context).textTertiary),
                          ),
                    ],
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w600),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// What was put to the person to decide: it stands out as what a task came to does.
class _Asked extends StatelessWidget {
  const _Asked({required this.asked, required this.room, required this.model, required this.onEnter});

  final RoomAsked asked;
  final HiveRoom room;
  final HiveModel model;
  final ValueChanged<HiveCell> onEnter;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (!asked.goesOn) _Name(cell: model.who(asked.event.from), room: room, model: model, onEnter: onEnter),
      Text(
        asked.event.headline,
        style: Theme.of(context).textTheme.bodyLarge?.copyWith(fontWeight: FontWeight.w600, height: 1.45),
      ),
    ],
  );
}

/// What an agent said.
class _Theirs extends StatefulWidget {
  const _Theirs({required this.said, required this.room, required this.model, required this.onEnter});

  final RoomSaid said;
  final HiveRoom room;
  final HiveModel model;
  final ValueChanged<HiveCell> onEnter;

  @override
  State<_Theirs> createState() => _TheirsState();
}

class _TheirsState extends State<_Theirs> {
  static final _block = RegExp(r'^(?:[-*+>|]|#{1,6}\s|\d+[.)]\s|```|\$\$)');
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n, theme = Theme.of(context), scheme = theme.colorScheme, colors = DshColors.of(context);
    final said = widget.said, event = said.event, model = widget.model, room = widget.room;
    final cell = model.who(event.from), quote = said.quote, files = _filesOf(room, event);
    final text = event.text.trim(), first = text.split('\n').first;
    // The point, then what it rests on: a line of its own at the start says the first.
    final parted = first.length < text.length && first.length <= 120 && !_block.hasMatch(first);
    final rest = parted ? text.substring(first.length).trim() : '', long = rest.length > 80 || text.length > 320;
    // To the person, or in answer to what stands right above, goes without saying.
    final to = event.all || event.to.firstOrNull == HiveCell.you || quote != null
        ? null
        : model.who(event.to.firstOrNull);
    final lead = to == null ? null : _To(agent: to.agent, name: roomCellName(room, to));
    final faint = theme.textTheme.labelMedium?.copyWith(color: colors.textTertiary);

    final body = !long && !parted
        ? _Lines(text: text, lead: lead)
        : Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 5,
            children: [
              ?lead,
              if (parted)
                Text(
                  headlineOf(first),
                  style: theme.textTheme.bodyLarge?.copyWith(fontWeight: FontWeight.w600, height: 1.45),
                ),
              if (!long)
                _Marked(rest)
              else ...[
                // A taste of the rest, till it is asked for.
                ExpandReveal(
                  open: !_open,
                  child: Text(
                    _plain(parted ? rest : text),
                    maxLines: parted ? 2 : 4,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: parted ? scheme.onSurfaceVariant : scheme.onSurface,
                      height: 1.55,
                    ),
                  ),
                ),
                ExpandReveal(open: _open, child: _Marked(parted ? rest : text)),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  spacing: 4,
                  children: [
                    FluidTextSwap(
                      value: '$_open',
                      child: Text(_open ? l10n.roomLess : l10n.roomWhole(event.text.length), style: faint),
                    ),
                    _Turn(_open),
                  ],
                ),
              ],
            ],
          );

    final words = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (!said.goesOn) _Name(cell: cell, room: room, model: model, onEnter: widget.onEnter),
        HoldLift(
          onLongPress: () => _copy(context, event.text),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: long
                ? () {
                    Feel.tap();
                    setState(() => _open = !_open);
                  }
                : null,
            child: body,
          ),
        ),
        if (files.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: HiveSaidFiles(room: room.id, files: files, watch: room.source.watch),
          ),
      ],
    );
    if (quote == null) {
      // What a task came to hangs under the line that it is done.
      return Padding(
        padding: EdgeInsetsDirectional.only(start: said.settles ? _tick + _tickGap : 0, end: said.settles ? 0 : 20),
        child: words,
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // What it answers, said again when that is further up.
        if (!said.under)
          Padding(
            padding: const EdgeInsets.only(bottom: 7),
            child: Text(
              '${roomCellName(room, model.who(quote.from))}：${quote.headline}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall?.copyWith(color: colors.textTertiary),
            ),
          ),
        CustomPaint(
          painter: _Hook(HiveTint.of(context).ghost.withValues(alpha: 0.32)),
          child: Padding(padding: const EdgeInsetsDirectional.only(start: 24, end: 12), child: words),
        ),
      ],
    );
  }

  /// Text off its marks, for a line or two of it.
  static String _plain(String text) => text
      .replaceAll(RegExp(r'```[\s\S]*?(?:```|$)'), '')
      .split('\n')
      .map((line) => headlineOf(line))
      .where((line) => line.isNotEmpty)
      .join('  ');
}

/// From what is asked down to who answers it.
class _Hook extends CustomPainter {
  const _Hook(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    const middle = 10.0, from = 8.0;
    canvas.drawPath(
      Path()
        ..moveTo(from, -5)
        ..lineTo(from, middle - 7)
        ..quadraticBezierTo(from, middle, from + 7, middle)
        ..lineTo(from + 10, middle),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.4
        ..strokeCap = StrokeCap.round
        ..color = color,
    );
  }

  @override
  bool shouldRepaint(_Hook old) => old.color != color;
}

/// Down while folded, up once open.
class _Turn extends StatelessWidget {
  const _Turn(this.open);

  final bool open;

  @override
  Widget build(BuildContext context) => AnimatedRotation(
    turns: open ? 0.5 : 0,
    duration: AppMotion.of(context, AppMotion.collapse),
    curve: AppMotion.collapseCurve,
    child: Icon(AppIcons.expand, size: 11, color: DshColors.of(context).textTertiary),
  );
}

/// The cell in front of a task done, and the air after it.
const _tick = 34.0, _tickGap = 11.0;

/// A task done. As it happens its cell fills, is ticked off, and the room's count goes on by one.
class _Finished extends StatefulWidget {
  const _Finished({required this.done, required this.room, required this.model, required this.fresh});

  final RoomFinished done;
  final HiveRoom room;
  final HiveModel model;
  final bool fresh;

  @override
  State<_Finished> createState() => _FinishedState();
}

class _FinishedState extends State<_Finished> with SingleTickerProviderStateMixin {
  late final _at = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1600),
    value: widget.fresh ? 0 : 1,
  )..addListener(_counted);
  bool _open = false, _count = false;

  /// The number goes on as the cell is full.
  void _counted() {
    if (_count != _at.value >= 0.5) setState(() => _count = _at.value >= 0.5);
  }

  @override
  void initState() {
    super.initState();
    _count = !widget.fresh;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_at.value > 0) return;
    AppMotion.reduced(context) ? _at.value = 1 : unawaited(_at.forward());
  }

  @override
  void dispose() {
    _at.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n, theme = Theme.of(context), scheme = theme.colorScheme, colors = DshColors.of(context);
    final tint = HiveTint.of(context), done = widget.done, task = done.task, made = task.made;
    final took = task.since == null ? 0 : done.event.time - task.since!;
    final faint = AppType.tabular(theme.textTheme.labelMedium!.copyWith(color: colors.textTertiary));
    // One or two are named; more of them are a number that opens.
    final many = made.length > 2;
    return Semantics(
      container: true,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: _tickGap,
        children: [
          CustomPaint(size: const Size.square(_tick), painter: _Tick(_at, tint)),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  spacing: 9,
                  children: [
                    Expanded(
                      child: Text(
                        task.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600, height: 1.35),
                      ),
                    ),
                    if (done.total > 1) ...[
                      if (done.total <= 8)
                        CustomPaint(
                          size: Size(done.total * 8.0, 4),
                          painter: _Pieces(_at, done.count, done.total, tint),
                        ),
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.baseline,
                        textBaseline: TextBaseline.alphabetic,
                        children: [
                          SlidingNumber(_count ? done.count : done.count - 1, style: faint),
                          Text('/${done.total}', style: faint.copyWith(height: 1)),
                        ],
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 1),
                Pressable(
                  onTap: many ? () => setState(() => _open = !_open) : null,
                  behavior: HitTestBehavior.opaque,
                  child: Padding(
                    padding: const EdgeInsets.only(bottom: 3),
                    child: Row(
                      children: [
                        Flexible(
                          child: Text(
                            [
                              l10n.hiveMsgTaskDoneBy(roomCellName(widget.room, widget.model.who(done.event.from))),
                              if (took >= 60_000) roomSpan(l10n, 0, took),
                              if (many) '',
                            ].join(' · '),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: faint,
                          ),
                        ),
                        if (many) ...[
                          Text(
                            l10n.roomMadeCount(made.length),
                            style: faint.copyWith(color: scheme.onSurfaceVariant, fontWeight: FontWeight.w600),
                          ),
                          const SizedBox(width: 4),
                          _Turn(_open),
                        ],
                      ],
                    ),
                  ),
                ),
                if (headlineOf(task.result ?? '') case final result when result.isNotEmpty)
                  ExpandReveal(
                    open: !done.told,
                    child: Padding(
                      padding: const EdgeInsets.only(top: 2, bottom: 2),
                      child: Text(
                        result,
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodyMedium?.copyWith(height: 1.5),
                      ),
                    ),
                  ),
                if (made.isNotEmpty)
                  ExpandReveal(
                    open: _open || !many,
                    child: Padding(
                      padding: const EdgeInsets.only(top: 5, bottom: 3),
                      child: RoomMadeChips(room: widget.room, task: task),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// The cell of a task done: honey rises in it, a light goes over it, it is ticked off.
class _Tick extends CustomPainter {
  _Tick(this.at, this.tint) : super(repaint: at);

  final Animation<double> at;
  final HiveTint tint;

  @override
  void paint(Canvas canvas, Size size) {
    final t = at.value, middle = size.center(Offset.zero), outer = size.width / 2, shape = hiveHexagon(middle, outer);
    // Not before the line itself has come in.
    final full = Curves.easeInOutCubic.transform(((t - 0.12) / 0.4).clamp(0.0, 1.0)), box = Offset.zero & size;
    canvas
      ..drawPath(shape, Paint()..color = tint.ghost.withValues(alpha: tint.dark ? 0.1 : 0.075))
      ..save()
      ..clipPath(shape);
    final top = size.height * (1 - full), lean = sin(t * pi * 5) * 2.4 * (1 - t) * (t < 0.6 ? 1 : 0);
    canvas.drawPath(
      Path()
        ..moveTo(0, top - lean)
        ..quadraticBezierTo(middle.dx, top + lean, size.width, top - lean)
        ..lineTo(size.width, size.height)
        ..lineTo(0, size.height)
        ..close(),
      Paint()..color = tint.honeyIn.withValues(alpha: (tint.honeyIn.a * 1.3).clamp(0.0, 1.0)),
    );
    final sweep = ((t - 0.5) / 0.4).clamp(0.0, 1.0);
    if (sweep > 0 && sweep < 1) {
      canvas.drawRect(
        box,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment(-3 + sweep * 4, -0.4),
            end: Alignment(-1 + sweep * 4, 0.4),
            colors: [
              Colors.white.withValues(alpha: 0),
              Colors.white.withValues(alpha: tint.dark ? 0.3 : 0.75),
              Colors.white.withValues(alpha: 0),
            ],
          ).createShader(box),
      );
    }
    canvas.restore();
    final drawn = Curves.easeOutCubic.transform(((t - 0.48) / 0.2).clamp(0.0, 1.0));
    if (drawn <= 0) return;
    final path =
        (Path()
              ..moveTo(middle.dx - 5.4, middle.dy + 0.3)
              ..lineTo(middle.dx - 1.5, middle.dy + 4)
              ..lineTo(middle.dx + 5.6, middle.dy - 4))
            .computeMetrics()
            .first;
    canvas.drawPath(
      path.extractPath(0, path.length * drawn),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..color = tint.honeyInk,
    );
  }

  @override
  bool shouldRepaint(_Tick old) => old.tint != tint;
}

/// How far the room was with that: a piece a task, this one's filling last.
class _Pieces extends CustomPainter {
  _Pieces(this.at, this.count, this.total, this.tint) : super(repaint: at);

  final Animation<double> at;
  final int count;
  final int total;
  final HiveTint tint;

  @override
  void paint(Canvas canvas, Size size) {
    const gap = 2.0, round = Radius.circular(2);
    final wide = (size.width - gap * (total - 1)) / total, paint = Paint();
    final filling = AppMotion.glide.transform(((at.value - 0.35) / 0.35).clamp(0.0, 1.0));
    for (var i = 0; i < total; i++) {
      final piece = Rect.fromLTWH(i * (wide + gap), 0, wide, size.height);
      canvas.drawRRect(
        RRect.fromRectAndRadius(piece, round),
        paint..color = tint.ghost.withValues(alpha: tint.dark ? 0.18 : 0.15),
      );
      final part = i < count - 1
          ? 1.0
          : i == count - 1
          ? filling
          : 0.0;
      if (part <= 0) continue;
      canvas.drawRRect(
        RRect.fromRectAndRadius(Rect.fromLTWH(piece.left, 0, wide * part, size.height), round),
        paint..color = tint.honey,
      );
    }
  }

  @override
  bool shouldRepaint(_Pieces old) => old.count != count || old.total != total || old.tint != tint;
}

/// A task taken or put down, a conversation begun anew; and what kept somebody from going on,
/// which is worth more than that.
class _Note extends StatelessWidget {
  const _Note({required this.event, required this.room, required this.model});

  final HiveEvent event;
  final HiveRoom room;
  final HiveModel model;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context), colors = DshColors.of(context), cell = model.who(event.from);
    final trouble = event.kind == HiveEventKind.trouble, need = event.kind == HiveEventKind.need;
    final ink = trouble
        ? colors.warning
        : need
        ? theme.colorScheme.primary
        : colors.textTertiary;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 7,
      children: [
        SizedBox(
          width: 18,
          // As high as its first line, however large that is.
          height: MediaQuery.textScalerOf(context).scale(17.5),
          child: Center(child: HiveGlyph.of(cell, size: trouble || need ? 16 : 13)),
        ),
        Expanded(
          child: Text(
            '${roomCellName(room, cell)} ${hiveEventText(context.l10n, event)}',
            maxLines: trouble || need ? 3 : 1,
            overflow: TextOverflow.ellipsis,
            style: (trouble || need ? theme.textTheme.bodySmall : theme.textTheme.labelMedium)?.copyWith(
              color: ink,
              height: 1.4,
            ),
          ),
        ),
      ],
    );
  }
}
