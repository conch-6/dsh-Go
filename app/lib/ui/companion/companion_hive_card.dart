// A room in the hive as a rich interactive card in 伙伴小屋: live status badge,
// progress segments, scrollable per-seat config pills (tap to configure or add
// members), inline task decisions and tool permission approvals, and quick actions.

import 'dart:async';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../companion/companion_hive.dart';
import '../../feel/feel.dart';
import '../../l10n/l10n.dart';
import '../../state/agent_settings_state.dart' show agentModeIsBypass;
import '../../state/hive_state.dart';
import '../chat/model_sheet.dart' show effortLabel;
import '../common/edge_fade.dart';
import '../common/expand_reveal.dart';
import '../common/pressable.dart';
import '../common/smooth_size.dart';
import '../common/status_chip.dart' show StatusChip, StatusDot, StatusTone;
import '../hive/hive_ask.dart';
import '../hive/hive_bits.dart';
import '../hive/hive_member_config_sheet.dart';
import '../hive/hive_mode_badge.dart' show hiveModeLabel;
import '../hive/hive_page.dart' show hiveClockProvider;
import '../hive/room_page.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';

class CompanionHiveCard extends ConsumerWidget {
  const CompanionHiveCard({
    super.key,
    required this.room,
    this.solid = false,
    this.compact = false,
    this.showQuickActions = true,
    this.onAskCompanion,
  });

  final String room;

  /// Over her stage, not over a page.
  final bool solid;

  /// Compact dock variant: keeps member pills & inline approvals while hiding
  /// the bottom quick-action strip to preserve stage headroom.
  final bool compact;

  /// Whether to show the bottom quick-actions row when not [compact].
  final bool showQuickActions;

  /// Optional callback asking Companion to summarize or message this room.
  final ValueChanged<HiveRoom>? onAskCompanion;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final kept = ref.watch(companionHiveProvider.select((hive) => hive.room(room)));
    final model = ref.watch(hiveProvider), live = model.room(room);
    if (live == null && kept == null) return const SizedBox.shrink();

    final l10n = context.l10n, theme = Theme.of(context), scheme = theme.colorScheme;
    final dsh = DshColors.of(context), quiet = dsh.textTertiary;
    final dark = theme.brightness == Brightness.dark;
    final now = ref.read(hiveClockProvider)();
    final question = live?.question, options = question?.options ?? const [];
    final watch = live?.source.watch;
    final heldUp = live == null ? const <HiveCell>[] : model.heldUp(live);
    final roomAsks = live == null ? const <HiveAskView>[] : hiveAsksOf(model, room: room);
    final anyBusy =
        live != null && live.cells.values.any((id) => model.cells[id]?.busy ?? false);

    final String status;
    var mine = false;
    if (live != null) {
      (status, mine) = roomStatus(l10n, live, model, now);
    } else {
      final away = !model.devices.any((device) => device.host == kept!.host && device.watch != null);
      status = away ? l10n.companionHiveAway(_apart(l10n, kept!.device)) : '';
    }

    final title = live?.view.title ?? kept!.title;
    final tasks = live?.view.tasks.length ?? 0;
    final seats = live?.view.seats.values.toList() ?? const <RoomSeat>[];
    final canAddMember =
        live != null &&
        watch != null &&
        seats.length < hiveMaxRoomSeats &&
        hiveAddableDevices(model, live).isNotEmpty;
    final watched = kept?.watched ?? false;

    final (StatusTone badgeTone, String badgeLabel) = _statusBadge(
      l10n,
      live: live,
      hasDecision: question != null,
      hasApproval: heldUp.isNotEmpty || roomAsks.isNotEmpty,
      anyBusy: anyBusy,
    );

    void openRoom() {
      if (live == null) return;
      unawaited(Navigator.of(context).push(RoomPage.route(room)));
    }

    final visibleAsks = compact && roomAsks.length > 2 ? roomAsks.take(2).toList() : roomAsks;

    return HivePane(
      solid: solid,
      radius: solid ? 24 : AppShape.lg,
      onTap: live == null ? null : openRoom,
      // When live, inner member pills / approval cards / quick actions carry their own semantics.
      label: live == null ? l10n.companionHiveCard(title, status) : null,
      child: Padding(
        padding: solid ? const EdgeInsets.fromLTRB(16, 12, 16, 13) : const EdgeInsets.fromLTRB(15, 12, 15, 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // ── Header: title, mode chip, semantic status pill, ago, chevron ──
            Row(
              spacing: 6,
              children: [
                Expanded(
                  child: Row(
                    spacing: 6,
                    children: [
                      Flexible(
                        child: Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600),
                        ),
                      ),
                      if (live != null)
                        _ModeChip(
                          label: live.view.each ? l10n.companionHiveModeEach : l10n.companionHiveModeSplit,
                        ),
                    ],
                  ),
                ),
                if (live != null)
                  _CompactStatusBadge(tone: badgeTone, label: badgeLabel)
                else
                  AnimatedOpacity(
                    opacity: 0.5,
                    duration: AppMotion.of(context, AppMotion.standard),
                    child: HiveMarkStack(kept!.agents, size: 18),
                  ),
                if (live != null && live.last > 0)
                  Text(
                    hiveAgo(l10n, live.last, now),
                    style: AppType.tabular(theme.textTheme.labelSmall!.copyWith(color: quiet)),
                  ),
                if (live != null) Icon(AppIcons.disclosure, size: 14, color: quiet),
              ],
            ),

            // ── Progress segments + tabular done/total ──
            ExpandReveal(
              open: tasks > 0,
              child: Padding(
                padding: const EdgeInsets.only(top: 9),
                child: Row(
                  spacing: 8,
                  children: [
                    Expanded(child: live == null ? const SizedBox(height: 4) : HiveSegments(live.view, height: 5)),
                    if (live != null && tasks > 0)
                      Text(
                        '${live.done}/$tasks',
                        style: AppType.tabular(
                          theme.textTheme.labelSmall!.copyWith(color: quiet, fontWeight: FontWeight.w600),
                        ),
                      ),
                  ],
                ),
              ),
            ),

            // ── Scrollable live member pills strip ──
            if (live != null && (seats.isNotEmpty || canAddMember))
              Padding(
                padding: const EdgeInsets.only(top: 9),
                child: HorizontalEdgeFade(
                  child: SingleChildScrollView(
                    key: ValueKey('companion-hive-members-strip-$room'),
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      spacing: 6,
                      children: [
                        for (final seat in seats)
                          _LiveMemberPill(
                            key: ValueKey('companion-hive-member-${seat.id}'),
                            room: live,
                            seat: seat,
                            cell: model.who(live.cells[seat.id]),
                            compact: compact,
                            onTap: watch == null
                                ? null
                                : () {
                                    final cell = model.who(live.cells[seat.id]);
                                    if (cell == null || cell.isYou) return;
                                    unawaited(
                                      showConfigureHiveMemberSheet(
                                        context,
                                        room: live,
                                        model: model,
                                        seat: seat,
                                        cell: cell,
                                      ),
                                    );
                                  },
                          ),
                        if (canAddMember)
                          _AddMemberPill(
                            key: ValueKey('companion-hive-add-member-$room'),
                            label: l10n.companionHiveAddMember,
                            compact: compact,
                            onTap: () => unawaited(showAddHiveMemberSheet(context, room: live, model: model)),
                          ),
                      ],
                    ),
                  ),
                ),
              ),

            // ── Status / active question headline ──
            if (status.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: _Changing(
                  question == null ? status : headlineOf(question.question ?? question.title),
                  lines: question == null ? 1 : 3,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: mine ? scheme.primary : scheme.onSurfaceVariant,
                    fontWeight: mine ? FontWeight.w600 : null,
                  ),
                ),
              ),

            // ── Inline task decision keys ──
            ExpandReveal(
              open: watch != null && question != null && options.isNotEmpty,
              child: Padding(
                padding: const EdgeInsets.only(top: 9),
                child: Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final option in options)
                      HiveKey(
                        label: option,
                        on: true,
                        onTap: () {
                          final activeWatch = watch;
                          final activeQuestion = question;
                          if (activeWatch == null || activeQuestion == null) return;
                          Feel.press();
                          unawaited(hiveTry(context, () => activeWatch.answer(room, activeQuestion.id, option)));
                        },
                      ),
                  ],
                ),
              ),
            ),

            // ── Inline pending tool permission / member asks (HiveAskCard) ──
            ExpandReveal(
              open: live != null && visibleAsks.isNotEmpty,
              child: Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Column(
                  key: ValueKey('companion-hive-inline-asks-$room'),
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 8,
                  children: [
                    for (final ask in visibleAsks)
                      HiveAskCard(
                        key: ValueKey('companion-hive-ask-${ask.cell}-${ask.id}'),
                        ask: ask,
                        onAnswer: (a, {option, text}) => answerHiveAsk(model, a, option: option, text: text),
                        onAllowForRoom: ask.permission
                            ? (a) => allowHiveAskForRoom(model, a, room: live)
                            : null,
                      ),
                  ],
                ),
              ),
            ),

            // ── Bottom quick actions ──
            if (live != null && showQuickActions && !compact) ...[
              Padding(
                padding: const EdgeInsets.only(top: 10, bottom: 8),
                child: Divider(
                  height: 1,
                  thickness: 0.5,
                  color: scheme.onSurface.withValues(alpha: dark ? 0.10 : 0.07),
                ),
              ),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  _QuickActionChip(
                    key: ValueKey('companion-hive-action-enter-$room'),
                    icon: AppIcons.conversations,
                    label: l10n.companionHiveActionEnter,
                    onTap: openRoom,
                  ),
                  if (watch != null && !live.view.paused && anyBusy)
                    _QuickActionChip(
                      key: ValueKey('companion-hive-action-stop-$room'),
                      icon: AppIcons.stop,
                      label: l10n.companionHiveActionStop,
                      danger: true,
                      onTap: () => unawaited(hiveTry(context, () => watch.stopRoom(room))),
                    )
                  else if (watch != null && live.view.paused)
                    _QuickActionChip(
                      key: ValueKey('companion-hive-action-resume-$room'),
                      icon: AppIcons.play,
                      label: l10n.companionHiveActionResume,
                      accent: true,
                      onTap: () => unawaited(hiveTry(context, () => watch.say(room, l10n.companionHiveResumePrompt))),
                    ),
                  _QuickActionChip(
                    key: ValueKey('companion-hive-action-watch-$room'),
                    icon: watched ? AppIcons.notificationsOn : AppIcons.notifications,
                    label: watched ? l10n.companionHiveWatchOn : l10n.companionHiveWatchOff,
                    accent: watched,
                    onTap: () {
                      Feel.tick();
                      ref.read(companionHiveProvider.notifier).watch(live, model, on: !watched);
                    },
                  ),
                  if (onAskCompanion != null)
                    _QuickActionChip(
                      key: ValueKey('companion-hive-action-report-$room'),
                      icon: AppIcons.companionInvite,
                      label: l10n.companionHiveActionReport,
                      onTap: () => onAskCompanion!(live),
                    ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  static (StatusTone, String) _statusBadge(
    L10n l10n, {
    required HiveRoom? live,
    required bool hasDecision,
    required bool hasApproval,
    required bool anyBusy,
  }) {
    if (live == null) return (StatusTone.idle, l10n.roomMemberAway);
    if (hasDecision) return (StatusTone.warn, l10n.companionHiveStateDecide);
    if (hasApproval) return (StatusTone.warn, l10n.companionHiveStateApprove);
    if (live.view.paused) return (StatusTone.idle, l10n.companionHiveStatePaused);
    if (live.over) return (StatusTone.ok, l10n.companionHiveStateDone);
    if (anyBusy) return (StatusTone.busy, l10n.companionHiveStateWorking);
    return (StatusTone.idle, l10n.companionHiveStateIdle);
  }
}

class _ModeChip extends StatelessWidget {
  const _ModeChip({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    return DecoratedBox(
      decoration: ShapeDecoration(
        color: scheme.onSurface.withValues(alpha: dark ? 0.09 : 0.06),
        shape: const StadiumBorder(),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6.5, vertical: 2),
        child: Text(
          label,
          maxLines: 1,
          softWrap: false,
          style: theme.textTheme.labelSmall?.copyWith(color: scheme.onSurfaceVariant, height: 1.15),
        ),
      ),
    );
  }
}

class _CompactStatusBadge extends StatelessWidget {
  const _CompactStatusBadge({required this.tone, required this.label});

  final StatusTone tone;
  final String label;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final (bg, fg) = StatusChip.colorsFor(context, tone);
    return DecoratedBox(
      decoration: ShapeDecoration(color: bg, shape: const StadiumBorder()),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          spacing: 4.5,
          children: [
            StatusDot(tone: tone, size: 5.5),
            Text(
              label,
              maxLines: 1,
              softWrap: false,
              style: theme.textTheme.labelSmall?.copyWith(
                color: fg,
                fontWeight: FontWeight.w600,
                height: 1.15,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _LiveMemberPill extends StatelessWidget {
  const _LiveMemberPill({
    super.key,
    required this.room,
    required this.seat,
    required this.cell,
    required this.compact,
    this.onTap,
  });

  final HiveRoom room;
  final RoomSeat seat;
  final HiveCell? cell;
  final bool compact;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dsh = DshColors.of(context);
    final dark = theme.brightness == Brightness.dark;

    final name = hiveSeatName(seat);
    final modelStr = hiveShortModelLabel(hiveSeatEffectiveModel(room, seat, cell));
    final effortStr = hiveSeatEffectiveEffort(room, seat, cell);
    final effortText = effortStr != null && effortStr.isNotEmpty ? effortLabel(effortStr) : '';
    final mode = hiveSeatEffectiveMode(room, seat, cell);
    final bypass = agentModeIsBypass(mode);
    final away = cell == null || cell!.device < 0;
    final busy = cell?.busy ?? false;
    final waiting = cell?.waiting ?? false;

    final dotColor = waiting
        ? dsh.warning
        : busy
        ? scheme.primary
        : away
        ? dsh.textDisabled
        : dsh.success;

    final metaParts = <String>[
      if (modelStr.isNotEmpty) modelStr,
      if (!compact && effortText.isNotEmpty) effortText,
    ];
    final meta = metaParts.join(' · ');

    final shape = StadiumBorder(
      side: BorderSide(
        color: waiting
            ? dsh.warning.withValues(alpha: dark ? 0.48 : 0.36)
            : bypass
            ? dsh.warning.withValues(alpha: dark ? 0.34 : 0.24)
            : scheme.onSurface.withValues(alpha: dark ? 0.12 : 0.08),
        width: 0.6,
      ),
    );

    final body = Padding(
      padding: const EdgeInsets.fromLTRB(4.5, 3.5, 8.5, 3.5),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: 5,
        children: [
          Stack(
            clipBehavior: Clip.none,
            children: [
              HiveMark(seat.agent, name: name, size: 18),
              Positioned(
                right: -1.5,
                bottom: -1.5,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: dotColor,
                    shape: BoxShape.circle,
                    border: Border.all(color: theme.colorScheme.surface, width: 1.2),
                  ),
                  child: const SizedBox.square(dimension: 7),
                ),
              ),
            ],
          ),
          Text(
            name,
            maxLines: 1,
            softWrap: false,
            style: theme.textTheme.labelMedium?.copyWith(
              fontWeight: FontWeight.w600,
              color: away ? dsh.textTertiary : scheme.onSurface,
              height: 1.15,
            ),
          ),
          if (meta.isNotEmpty)
            Text(
              meta,
              maxLines: 1,
              softWrap: false,
              style: theme.textTheme.labelSmall?.copyWith(color: dsh.textTertiary, height: 1.15),
            ),
          if (bypass)
            DecoratedBox(
              decoration: ShapeDecoration(
                color: dsh.warningContainer.withValues(alpha: dark ? 0.72 : 0.92),
                shape: const StadiumBorder(),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                child: Text(
                  hiveModeLabel(l10n, mode),
                  maxLines: 1,
                  softWrap: false,
                  style: theme.textTheme.labelSmall?.copyWith(
                    fontSize: 10,
                    color: dsh.onWarningContainer,
                    fontWeight: FontWeight.w600,
                    height: 1.1,
                  ),
                ),
              ),
            ),
        ],
      ),
    );

    final pill = Material(
      color: scheme.onSurface.withValues(alpha: dark ? 0.08 : 0.045),
      shape: shape,
      clipBehavior: Clip.antiAlias,
      child: onTap == null ? body : InkWell(onTap: feelTap(onTap!), customBorder: shape, child: body),
    );

    return Semantics(
      button: onTap != null,
      label: l10n.roomSeatConfigureTitle(name),
      onTap: onTap,
      excludeSemantics: true,
      child: onTap == null ? pill : Pressable(child: pill),
    );
  }
}

class _AddMemberPill extends StatelessWidget {
  const _AddMemberPill({super.key, required this.label, required this.compact, required this.onTap});

  final String label;
  final bool compact;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    final shape = StadiumBorder(
      side: BorderSide(color: scheme.primary.withValues(alpha: dark ? 0.36 : 0.24), width: 0.6),
    );
    final pill = Material(
      color: scheme.primary.withValues(alpha: dark ? 0.14 : 0.08),
      shape: shape,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: feelTap(onTap),
        customBorder: shape,
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: compact ? 7.5 : 9, vertical: 5),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            spacing: 3.5,
            children: [
              Icon(AppIcons.add, size: 13, color: scheme.primary),
              if (!compact)
                Text(
                  label,
                  maxLines: 1,
                  softWrap: false,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: scheme.primary,
                    fontWeight: FontWeight.w600,
                    height: 1.15,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
    return Semantics(
      button: true,
      label: context.l10n.roomAddMember,
      onTap: onTap,
      excludeSemantics: true,
      child: Pressable(child: pill),
    );
  }
}

class _QuickActionChip extends StatelessWidget {
  const _QuickActionChip({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
    this.accent = false,
    this.danger = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool accent;
  final bool danger;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dsh = DshColors.of(context);
    final dark = theme.brightness == Brightness.dark;

    final Color bg;
    final Color fg;
    if (danger) {
      bg = dsh.danger.withValues(alpha: dark ? 0.16 : 0.09);
      fg = dsh.danger;
    } else if (accent) {
      bg = scheme.primary.withValues(alpha: dark ? 0.20 : 0.11);
      fg = scheme.primary;
    } else {
      bg = scheme.onSurface.withValues(alpha: dark ? 0.08 : 0.055);
      fg = scheme.onSurfaceVariant;
    }

    const shape = StadiumBorder();
    return Semantics(
      button: true,
      label: label,
      onTap: onTap,
      excludeSemantics: true,
      child: Pressable(
        child: Material(
          color: bg,
          shape: shape,
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: feelTap(onTap),
            customBorder: shape,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5.5),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                spacing: 4.5,
                children: [
                  Icon(icon, size: 13, color: fg),
                  Text(
                    label,
                    maxLines: 1,
                    softWrap: false,
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: fg,
                      fontWeight: accent || danger ? FontWeight.w600 : FontWeight.w500,
                      height: 1.15,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A name in Latin letters stands apart from the Chinese around it.
String _apart(L10n l10n, String name) =>
    l10n.localeName.startsWith('zh') && RegExp(r'^[ -~]+$').hasMatch(name) ? '$name ' : name;

/// Words that give way softly to the next ones.
class _Changing extends StatelessWidget {
  const _Changing(this.text, {required this.style, required this.lines});

  final String text;
  final TextStyle? style;
  final int lines;

  @override
  Widget build(BuildContext context) => AnimatedSwitcher(
    duration: AppMotion.of(context, AppMotion.standard),
    switchInCurve: AppMotion.enter,
    switchOutCurve: AppMotion.exit,
    layoutBuilder: (current, previous) =>
        Stack(alignment: AlignmentDirectional.topStart, children: [...previous, ?current]),
    child: Text(text, key: ValueKey(text), maxLines: lines, overflow: TextOverflow.ellipsis, style: style),
  );
}

/// Where the card stands under her words on her stage. It stays while the room is at work,
/// and leaves with what she says once that is over; a swipe puts it away. When multiple
/// active/attention rooms exist, pager dots and a `+N more ›` chip open the Command Center.
class CompanionHiveDock extends ConsumerStatefulWidget {
  const CompanionHiveDock({
    super.key,
    required this.room,
    required this.speaking,
    required this.onDismissed,
    this.onDismissRoom,
    this.allActiveRooms,
    this.onOpenHub,
  });

  final String? room;
  final bool speaking;
  final VoidCallback onDismissed;

  /// Invoked with the exact dismissed room id on every swipe so the host page
  /// can persist per-room dismissal across dock unmount/remount cycles.
  final ValueChanged<String>? onDismissRoom;

  /// Optional list of active or attention-needing rooms so older rooms stay reachable.
  final List<CompanionHiveRoom>? allActiveRooms;

  /// Opens the Companion Hive Command Center sheet when tapping `+N more ›`.
  final VoidCallback? onOpenHub;

  @override
  ConsumerState<CompanionHiveDock> createState() => _CompanionHiveDockState();
}

class _CompanionHiveDockState extends ConsumerState<CompanionHiveDock> {
  int _selectedIndex = 0;
  final Set<String> _dismissedIds = <String>{};

  @override
  void didUpdateWidget(CompanionHiveDock oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.room != oldWidget.room) {
      _selectedIndex = 0;
      if (widget.room != null) {
        _dismissedIds.remove(widget.room);
      }
    }
    final activeIds = <String>{
      if (widget.room != null) widget.room!,
      for (final extra in widget.allActiveRooms ?? const <CompanionHiveRoom>[])
        if (!extra.finished) extra.id,
    };
    _dismissedIds.retainAll(activeIds);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dsh = DshColors.of(context);

    final id = widget.room;
    final kept = ref.watch(companionHiveProvider.select((hive) => hive.room(id ?? '')));
    final primaryShown = id != null && (widget.speaking || (kept != null && !kept.finished)) ? id : null;

    final visibleIds = <String>[
      if (primaryShown != null && !_dismissedIds.contains(primaryShown)) primaryShown,
      for (final extra in widget.allActiveRooms ?? const <CompanionHiveRoom>[])
        if (!extra.finished && extra.id != primaryShown && !_dismissedIds.contains(extra.id)) extra.id,
    ];

    final index = visibleIds.isEmpty ? 0 : _selectedIndex.clamp(0, visibleIds.length - 1);
    final shown = visibleIds.isEmpty ? null : visibleIds[index];
    final extraCount = visibleIds.length > 1 ? visibleIds.length - 1 : 0;

    return SmoothSize(
      duration: AppMotion.of(context, AppMotion.emphasized),
      curve: AppMotion.glide,
      alignment: Alignment.bottomCenter,
      child: AnimatedSwitcher(
        duration: AppMotion.of(context, AppMotion.emphasized),
        switchInCurve: AppMotion.enter,
        switchOutCurve: AppMotion.exit,
        layoutBuilder: (current, previous) =>
            Stack(alignment: Alignment.bottomCenter, children: [...previous, ?current]),
        child: shown == null
            ? const SizedBox(width: double.infinity)
            : Padding(
                key: ValueKey('dock-$shown'),
                padding: const EdgeInsets.only(top: 8),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 6,
                  children: [
                    Dismissible(
                      key: ValueKey('hive-$shown'),
                      onDismissed: (_) {
                        final shouldNotifyParent = shown == primaryShown || visibleIds.length <= 1;
                        setState(() {
                          _dismissedIds.add(shown);
                          if (_selectedIndex >= visibleIds.length - 1) {
                            _selectedIndex = 0;
                          }
                        });
                        widget.onDismissRoom?.call(shown);
                        if (shouldNotifyParent) {
                          widget.onDismissed();
                        }
                      },
                      child: CompanionHiveCard(room: shown, solid: true, compact: true),
                    ),
                    if (extraCount > 0)
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 6),
                        child: Row(
                          children: [
                            Expanded(
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                spacing: 5,
                                children: [
                                  for (var i = 0; i < visibleIds.length; i++)
                                    GestureDetector(
                                      key: ValueKey('companion-hive-dock-dot-$i'),
                                      behavior: HitTestBehavior.opaque,
                                      onTap: () {
                                        if (i == index) return;
                                        Feel.tick();
                                        setState(() => _selectedIndex = i);
                                      },
                                      child: Padding(
                                        padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 2),
                                        child: AnimatedContainer(
                                          duration: AppMotion.of(context, AppMotion.quick),
                                          curve: AppMotion.std,
                                          width: i == index ? 16 : 6,
                                          height: 6,
                                          decoration: BoxDecoration(
                                            color: i == index
                                                ? scheme.primary
                                                : dsh.textTertiary.withValues(alpha: 0.45),
                                            borderRadius: BorderRadius.circular(3),
                                          ),
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                            if (widget.onOpenHub != null)
                              Pressable(
                                onTap: widget.onOpenHub,
                                child: DecoratedBox(
                                  key: const ValueKey('companion-hive-dock-more'),
                                  decoration: ShapeDecoration(
                                    color: scheme.surface.withValues(
                                      alpha: theme.brightness == Brightness.dark ? 0.72 : 0.88,
                                    ),
                                    shape: StadiumBorder(
                                      side: BorderSide(color: scheme.primary.withValues(alpha: 0.25), width: 0.5),
                                    ),
                                  ),
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3.5),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      spacing: 3,
                                      children: [
                                        Text(
                                          l10n.companionHiveMoreRooms(extraCount),
                                          style: AppType.tabular(
                                            theme.textTheme.labelSmall!.copyWith(
                                              color: scheme.primary,
                                              fontWeight: FontWeight.w600,
                                            ),
                                          ),
                                        ),
                                        Icon(AppIcons.disclosure, size: 11, color: scheme.primary),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
      ),
    );
  }
}
