// A room's side: everything about it that is not the talk. On a phone it comes in from the
// right with the finger, from anywhere on the page (the edge belongs to the system's "back"),
// as the chat's own side panel does.
//
// ```
//  登录重构
//  分工做 · 12 分钟前开始
//  ┌ 任务 2/5 ┬ 发言 14 ┬ 用时 12 分钟 ┐
//  成员      ◉ Codex  书房电脑 · 编辑 login_test.dart   (@) ›
//  图片和文件 ▢ ▢ ▤
//  工作目录   ~/code/app                              复制
//  ■ 全部停下
// ```

import 'dart:async';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../feel/feel.dart';
import '../../l10n/l10n.dart';
import '../../state/hive_state.dart';
import '../chat/model_sheet.dart' show effortLabel;
import '../shell/drawer_drag.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';
import 'hive_bits.dart';
import 'hive_doing.dart';
import 'hive_files.dart';
import 'hive_map.dart' show hiveCellState;
import 'hive_member_config_sheet.dart';
import 'hive_mode_badge.dart';
import 'room_actions.dart';
import 'room_chronicle.dart';
import 'room_live.dart' show roomSpan;
import 'room_made.dart';

/// [child] with [side] a pull to the left away. Without [side] it is [child] alone.
class RoomSideSheet extends StatefulWidget {
  const RoomSideSheet({super.key, required this.child, required this.side, this.keepOut});

  final Widget child;
  final Widget? side;

  /// A widget the pull never starts on: its own gestures run on raw pointers (the dial's slide to the left),
  /// which no arena can tell from this pull.
  final GlobalKey? keepOut;

  @override
  State<RoomSideSheet> createState() => RoomSideSheetState();
}

class RoomSideSheetState extends State<RoomSideSheet> with SingleTickerProviderStateMixin {
  late final _side = AnimationController(vsync: this)..addListener(_shownChanged);
  bool _shown = false;

  @override
  void dispose() {
    _side.dispose();
    super.dispose();
  }

  /// "Back" closes the side first; that needs a rebuild only when it comes or goes.
  void _shownChanged() {
    if ((_side.value > 0) != _shown) setState(() => _shown = _side.value > 0);
  }

  double get _width => (MediaQuery.sizeOf(context).width * 0.86).clamp(280.0, 380.0);

  void open() {
    FocusManager.instance.primaryFocus?.unfocus();
    unawaited(_side.animateTo(1, curve: AppMotion.glide, duration: AppMotion.of(context, AppMotion.emphasized)));
  }

  void close() =>
      unawaited(_side.animateBack(0, curve: AppMotion.glide, duration: AppMotion.of(context, AppMotion.standard)));

  /// [velocity]: widths a second towards open.
  void _let(double velocity) {
    if (velocity.abs() * _width < kMinFlingVelocity) return _side.value >= 0.5 ? open() : close();
    final target = velocity > 0 ? 1.0 : 0.0;
    if (AppMotion.reduced(context)) {
      _side.value = target;
      return;
    }
    // The controller's bounds clip the spring: its bounce shapes the arrival, nothing passes the edge.
    final spring = AppMotion.settle(AppMotion.flingSpring, _side.value, target, velocity, landing: false);
    unawaited(velocity > 0 ? _side.animateWith(spring) : _side.animateBackWith(spring));
  }

  @override
  Widget build(BuildContext context) {
    final side = widget.side;
    if (side == null) return widget.child;
    final theme = Theme.of(context), settings = MediaQuery.maybeGestureSettingsOf(context);
    return PopScope(
      canPop: !_shown,
      onPopInvokedWithResult: (popped, _) {
        if (!popped) close();
      },
      child: RawGestureDetector(
        gestures: {
          _SideDrag: GestureRecognizerFactoryWithHandlers<_SideDrag>(
            () => _SideDrag(
              keepOut: widget.keepOut,
              isOpen: () => _side.value > 0,
              onStart: () {
                _side.stop();
                FocusManager.instance.primaryFocus?.unfocus();
              },
              onDelta: (dx) => _side.value = (_side.value - dx / _width).clamp(0.0, 1.0),
              onEnd: (velocity) => _let(-velocity / _width),
              debugOwner: this,
            ),
            (recognizer) => recognizer.gestureSettings = settings,
          ),
        },
        child: Stack(
          children: [
            widget.child,
            if (_shown) ...[
              // The page steps back; a tap on it puts the side away.
              Positioned.fill(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: close,
                  child: FadeTransition(
                    opacity: _side,
                    child: ColoredBox(
                      color: Colors.black.withValues(alpha: theme.brightness == Brightness.dark ? 0.5 : 0.28),
                    ),
                  ),
                ),
              ),
              PositionedDirectional(
                top: 0,
                bottom: 0,
                end: 0,
                width: _width,
                child: SlideTransition(
                  position: Tween(begin: const Offset(1, 0), end: Offset.zero).animate(_side),
                  child: DecoratedBox(
                    // A soft shade on the page it lies over, not an edge.
                    decoration: BoxDecoration(
                      borderRadius: const BorderRadiusDirectional.horizontal(start: Radius.circular(AppShape.xl)),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: theme.brightness == Brightness.dark ? 0.4 : 0.14),
                          blurRadius: 36,
                          offset: const Offset(-6, 0),
                        ),
                      ],
                    ),
                    child: Material(
                      color: Color.alphaBlend(
                        theme.colorScheme.onSurface.withValues(alpha: 0.02),
                        theme.colorScheme.surface,
                      ),
                      shape: const RoundedSuperellipseBorder(
                        borderRadius: BorderRadiusDirectional.horizontal(start: Radius.circular(AppShape.xl)),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: side,
                    ),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _SideDrag extends QuickPanelDragRecognizer {
  _SideDrag({
    required this.keepOut,
    required super.isOpen,
    required super.onStart,
    required super.onDelta,
    required super.onEnd,
    super.debugOwner,
  });

  final GlobalKey? keepOut;

  @override
  bool isPointerAllowed(PointerDownEvent event) {
    final box = keepOut?.currentContext?.findRenderObject();
    final out =
        box is RenderBox && box.attached && (box.localToGlobal(Offset.zero) & box.size).contains(event.position);
    return !out && super.isPointerAllowed(event);
  }
}

/// What the side shows of [room].
class RoomSide extends StatelessWidget {
  const RoomSide({
    super.key,
    required this.room,
    required this.model,
    required this.now,
    required this.onEnter,
    required this.onSayTo,
    this.onSeatRemoved,
    this.onDeleted,
  });

  final HiveRoom room;
  final HiveModel model;
  final int now;

  /// Into a member's own conversation.
  final ValueChanged<HiveCell> onEnter;

  /// The next words are for this seat.
  final ValueChanged<String> onSayTo;

  /// Called after a seat is removed from the room.
  final ValueChanged<String>? onSeatRemoved;

  /// Called after the person confirms deleting this room.
  final VoidCallback? onDeleted;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n, theme = Theme.of(context), colors = DshColors.of(context), view = room.view;
    final label = theme.textTheme.labelLarge?.copyWith(color: colors.textTertiary);
    final quiet = theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    final watch = room.source.watch, began = view.records.firstOrNull?.time ?? now;
    final files = [for (final record in view.records) ...record.files];
    final said = view.records.where((record) => record.say != null).length;
    Widget title(String text) => Padding(
      padding: const EdgeInsets.fromLTRB(20, 22, 20, 6),
      child: Text(text, style: label),
    );
    final canAddMember =
        watch != null && view.seats.length < hiveMaxRoomSeats && hiveAddableDevices(model, room).isNotEmpty;
    return SafeArea(
      child: ListView(
        padding: const EdgeInsets.only(top: 16, bottom: 24),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 4),
            child: Text(
              view.title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Text(
              [
                view.each ? l10n.hiveHowEach : l10n.hiveHowSplit,
                l10n.roomSideStarted(hiveAgo(l10n, began, now)),
              ].join(' · '),
              style: quiet,
            ),
          ),
          // How far it is, in three numbers.
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
            child: HivePane(
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 11),
                child: IntrinsicHeight(
                  child: Row(
                    children: [
                      _Figure(
                        value: view.tasks.isEmpty ? '–' : '${room.done}/${view.tasks.length}',
                        label: l10n.roomSideTasks,
                      ),
                      VerticalDivider(width: 1, thickness: 0.5, color: colors.textTertiary.withValues(alpha: 0.3)),
                      _Figure(value: '$said', label: l10n.roomSideSaid),
                      VerticalDivider(width: 1, thickness: 0.5, color: colors.textTertiary.withValues(alpha: 0.3)),
                      _Figure(value: roomSpan(l10n, began, room.over ? room.last : now), label: l10n.roomSideTime),
                    ],
                  ),
                ),
              ),
            ),
          ),
          // Where it stands: what got done, what is held up, what waits for the person.
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
            child: RoomDigest(room: room, model: model, now: now),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 22, 12, 6),
            child: Row(
              children: [
                Expanded(child: Text(l10n.roomMembersTitle, style: label)),
                if (canAddMember)
                  TextButton.icon(
                    key: const ValueKey('room-side-add-member'),
                    style: TextButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                      minimumSize: const Size(0, 32),
                      textStyle: theme.textTheme.labelMedium?.copyWith(fontWeight: FontWeight.w600),
                    ),
                    onPressed: () => unawaited(showAddHiveMemberSheet(context, room: room, model: model)),
                    icon: const Icon(AppIcons.addMember, size: 15),
                    label: Text(l10n.roomAddMember),
                  )
                else if (watch != null && view.seats.length >= hiveMaxRoomSeats)
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: Text(
                      l10n.hiveRoomSeatLimitReached(hiveMaxRoomSeats),
                      key: const ValueKey('room-side-seat-limit'),
                      style: theme.textTheme.labelSmall?.copyWith(color: colors.textTertiary),
                    ),
                  ),
              ],
            ),
          ),
          if (view.seats.isEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
              child: RoomMembersEmpty(
                canAdd: canAddMember,
                onAdd: canAddMember ? () => unawaited(showAddHiveMemberSheet(context, room: room, model: model)) : null,
              ),
            ),
          for (final seat in view.seats.values)
            if (model.who(room.cells[seat.id]) case final cell?)
              RoomMemberRow(
                cell: cell,
                name: hiveSeatName(seat),
                place: room.places[seat.id],
                now: now,
                mode: hiveSeatEffectiveMode(room, seat, cell),
                model: hiveSeatEffectiveModel(room, seat, cell),
                effort: hiveSeatEffectiveEffort(room, seat, cell),
                cwd: hiveSeatEffectiveCwd(room, seat, cell),
                roomCwd: view.cwd,
                syntheticBypass: hiveSeatSyntheticBypass(room, cell),
                // What it has brought to the room so far.
                done: view.tasks.values.where((task) => task.who == seat.id && task.state == RoomTaskState.done).length,
                said: view.records.where((record) => record.by == seat.id && record.say != null).length,
                onTap: cell.device < 0 ? null : () => onEnter(cell),
                onSayTo: watch == null ? null : () => onSayTo(seat.id),
                onModeTap: watch == null || cell.device < 0 || cell.isYou
                    ? null
                    : () => unawaited(
                        showHiveSeatModeSheet(
                          context,
                          agentId: seat.agent,
                          name: hiveSeatName(seat),
                          currentMode: hiveSeatEffectiveMode(room, seat, cell),
                          syntheticBypass: hiveSeatSyntheticBypass(room, cell),
                          onApply: (next) => setHiveSeatMode(room, seat.id, next),
                        ),
                      ),
                onConfigure: watch == null || cell.isYou
                    ? null
                    : () => unawaited(
                        showConfigureHiveMemberSheet(
                          context,
                          room: room,
                          model: model,
                          seat: seat,
                          cell: cell,
                        ).then((outcome) {
                          if (outcome == HiveMemberEditOutcome.removed) onSeatRemoved?.call(seat.id);
                        }),
                      ),
                onManage: watch == null || cell.isYou
                    ? null
                    : () => unawaited(
                        showHiveSeatActionsSheet(context, room: room, model: model, seat: seat, cell: cell).then((removed) {
                          if (removed) onSeatRemoved?.call(seat.id);
                        }),
                      ),
              ),
          // What the tasks came to: what was said of each, and the files it named.
          if (RoomMadeList.of(room).isNotEmpty) ...[title(l10n.roomMade), RoomMadeList(room: room, now: now)],
          if (files.isNotEmpty) ...[
            title(l10n.roomSideFiles),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: HiveSaidFiles(room: room.id, files: files, watch: watch),
            ),
          ],
          if (view.cwd case final cwd? when cwd.isNotEmpty) ...[
            title(l10n.roomSideFolder),
            Padding(
              padding: const EdgeInsetsDirectional.fromSTEB(20, 0, 8, 0),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      cwd,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: AppType.monoSmall(color: theme.colorScheme.onSurfaceVariant),
                    ),
                  ),
                  IconButton(
                    tooltip: l10n.roomSideCopyFolder,
                    iconSize: 16,
                    visualDensity: VisualDensity.compact,
                    color: theme.colorScheme.onSurfaceVariant,
                    onPressed: () {
                      Feel.tap();
                      unawaited(Clipboard.setData(ClipboardData(text: cwd)));
                      ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(l10n.commonCopied)));
                    },
                    icon: const Icon(AppIcons.copy),
                  ),
                ],
              ),
            ),
          ],
          if (watch != null &&
              !view.paused &&
              view.seats.values.any((seat) => model.cells[room.cells[seat.id]]?.busy ?? false))
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 24, 16, 0),
              child: HivePane(
                onTap: () => unawaited(hiveTry(context, () => watch.stopRoom(room.id))),
                label: l10n.roomStopAll,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                  child: Row(
                    spacing: 10,
                    children: [
                      Icon(AppIcons.stop, size: 15, color: theme.colorScheme.error),
                      Text(
                        l10n.roomStopAll,
                        style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.error),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          if (watch != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
              child: RoomDeleteButton(
                key: const ValueKey('room-delete-button'),
                label: l10n.roomDelete,
                onTap: () => unawaited(
                  confirmDeleteHiveRoom(context, room).then((deleted) {
                    if (deleted) onDeleted?.call();
                  }),
                ),
              ),
            ),
          // Its hours read back, the latest first.
          if (model.events.any((event) => event.room == room.id)) ...[
            title(l10n.roomChronicleTitle),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 16, 0),
              child: RoomChronicle(room: room, model: model, now: now),
            ),
          ],
        ],
      ),
    );
  }
}

class _Figure extends StatelessWidget {
  const _Figure({required this.value, required this.label});

  final String value;
  final String label;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Expanded(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          spacing: 3,
          children: [
            Text(
              value,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppType.tabular(theme.textTheme.titleSmall!.copyWith(fontWeight: FontWeight.w600)),
            ),
            Text(label, style: theme.textTheme.labelSmall?.copyWith(color: DshColors.of(context).textTertiary)),
          ],
        ),
      ),
    );
  }
}

/// Empty state when a room currently has zero active members, with a clean CTA to add one.
class RoomMembersEmpty extends StatelessWidget {
  const RoomMembersEmpty({super.key, required this.canAdd, this.onAdd});

  final bool canAdd;
  final VoidCallback? onAdd;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n, theme = Theme.of(context), scheme = theme.colorScheme;
    return HivePane(
      key: const ValueKey('room-members-empty'),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 18, 16, 18),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          spacing: 8,
          children: [
            Icon(AppIcons.team, size: 24, color: DshColors.of(context).textTertiary),
            Text(
              l10n.roomNoMembers,
              textAlign: TextAlign.center,
              style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600),
            ),
            Text(
              l10n.roomNoMembersAbout,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
            ),
            if (canAdd && onAdd != null) ...[
              const SizedBox(height: 2),
              FilledButton.tonalIcon(
                key: const ValueKey('room-members-empty-add'),
                onPressed: onAdd,
                icon: const Icon(AppIcons.addMember, size: 16),
                label: Text(l10n.roomAddMember),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Subtle primary-tinted action button to invite another member into an existing room.
class RoomAddMemberButton extends StatelessWidget {
  const RoomAddMemberButton({super.key, required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context), scheme = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    final shape = RoundedSuperellipseBorder(
      borderRadius: AppShape.radiusLg,
      side: BorderSide(color: scheme.primary.withValues(alpha: dark ? 0.30 : 0.22), width: 0.6),
    );
    return Semantics(
      button: true,
      label: label,
      excludeSemantics: true,
      onTap: feelTap(onTap),
      child: Material(
        color: scheme.primary.withValues(alpha: dark ? 0.14 : 0.08),
        shape: shape,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: feelTap(onTap),
          customBorder: shape,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            child: Row(
              spacing: 10,
              children: [
                Icon(AppIcons.addMember, size: 16, color: scheme.primary),
                Text(
                  label,
                  style: theme.textTheme.bodyMedium?.copyWith(color: scheme.primary, fontWeight: FontWeight.w500),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A member of a room: where it is, what it is configured with, and what it is at.
/// A tap goes to its own conversation; the keys at its end speak to or manage it.
class RoomMemberRow extends StatelessWidget {
  const RoomMemberRow({
    super.key,
    required this.cell,
    this.name,
    required this.place,
    required this.now,
    this.mode,
    this.model,
    this.effort,
    this.cwd,
    this.roomCwd,
    this.syntheticBypass = false,
    this.done = 0,
    this.said = 0,
    this.onTap,
    this.onSayTo,
    this.onModeTap,
    this.onConfigure,
    this.onManage,
  });

  final HiveCell cell;

  /// Display name for this room seat (falls back to [cell.name]).
  final String? name;

  /// The device it is on, as the person calls it; null while that is out of reach.
  final String? place;
  final int now;
  final String? mode;
  final String? model;
  final String? effort;
  final String? cwd;
  final String? roomCwd;
  final bool syntheticBypass;
  final VoidCallback? onTap;
  final VoidCallback? onSayTo;
  final VoidCallback? onModeTap;
  final VoidCallback? onConfigure;
  final VoidCallback? onManage;

  /// Tasks it finished and times it spoke in the room; shown when there are any.
  final int done;
  final int said;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n, theme = Theme.of(context), scheme = theme.colorScheme;
    final faint = DshColors.of(context).textTertiary;
    final dark = theme.brightness == Brightness.dark;
    final label = name ?? cell.name;
    final shortModel = hiveShortModelLabel(model ?? cell.model);
    final eff = effort ?? cell.effort;
    final effText = eff != null && eff.isNotEmpty ? effortLabel(eff) : '';
    final modelSummary = [if (shortModel.isNotEmpty) shortModel, if (effText.isNotEmpty) effText].join(' · ');
    final effectiveCwd = cwd ?? cell.cwd;
    final customCwd =
        effectiveCwd != null && effectiveCwd.isNotEmpty && effectiveCwd != roomCwd ? hiveFolderTail(effectiveCwd) : '';

    Widget microBadge(IconData icon, String text) {
      final pill = DecoratedBox(
        decoration: ShapeDecoration(
          color: scheme.onSurface.withValues(alpha: dark ? 0.08 : 0.055),
          shape: const StadiumBorder(),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            spacing: 3.5,
            children: [
              Icon(icon, size: 10.5, color: scheme.onSurfaceVariant),
              Flexible(
                child: Text(
                  text,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelSmall?.copyWith(color: scheme.onSurfaceVariant, height: 1.15),
                ),
              ),
            ],
          ),
        ),
      );
      return onConfigure == null
          ? pill
          : GestureDetector(behavior: HitTestBehavior.opaque, onTap: feelTap(onConfigure!), child: pill);
    }

    Widget count(IconData icon, int n) => Row(
      mainAxisSize: MainAxisSize.min,
      spacing: 3,
      children: [
        Icon(icon, size: 11.5, color: faint),
        Text('$n', style: AppType.tabular(theme.textTheme.labelSmall!.copyWith(color: faint))),
      ],
    );
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(20, 9, 8, 9),
        child: Row(
          spacing: 12,
          children: [
            HiveMark(cell.agent, name: label, size: 34),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 3,
                children: [
                  Wrap(
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 6,
                    runSpacing: 4,
                    children: [
                      Text(label, style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600)),
                      if (!cell.isYou)
                        HiveModeBadge(
                          mode: mode ?? cell.mode,
                          memberName: label,
                          syntheticBypass: syntheticBypass || cell.syntheticBypass,
                          compact: true,
                          onTap: onModeTap,
                        ),
                    ],
                  ),
                  Text(
                    [
                      place ?? l10n.roomMemberAway,
                      hiveNowText(l10n, cell, now) ?? hiveCellState(l10n, cell),
                    ].join(' · '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: cell.waiting ? scheme.primary : scheme.onSurfaceVariant,
                    ),
                  ),
                  if (!cell.isYou && (modelSummary.isNotEmpty || customCwd.isNotEmpty))
                    Wrap(
                      spacing: 5,
                      runSpacing: 4,
                      children: [
                        if (modelSummary.isNotEmpty) microBadge(AppIcons.model, modelSummary),
                        if (customCwd.isNotEmpty) microBadge(AppIcons.folder, customCwd),
                      ],
                    ),
                ],
              ),
            ),
            if (done > 0) count(AppIcons.done, done),
            if (said > 0) count(AppIcons.conversations, said),
            if (onSayTo != null && !cell.isYou)
              IconButton(
                tooltip: l10n.roomSideSayTo(label),
                iconSize: 16,
                visualDensity: VisualDensity.compact,
                color: scheme.onSurfaceVariant,
                onPressed: feelTap(onSayTo!),
                icon: const Icon(AppIcons.reply),
              )
            else if (onTap != null && onManage == null)
              Padding(
                padding: const EdgeInsetsDirectional.only(end: 8),
                child: Icon(AppIcons.disclosure, size: 14, color: faint),
              ),
            if (onManage != null && !cell.isYou)
              IconButton(
                key: ValueKey('room-seat-manage-${cell.id}'),
                tooltip: l10n.roomSeatActions(label),
                iconSize: 16,
                visualDensity: VisualDensity.compact,
                color: scheme.onSurfaceVariant,
                onPressed: feelTap(onManage!),
                icon: const Icon(AppIcons.more),
              ),
          ],
        ),
      ),
    );
  }
}
