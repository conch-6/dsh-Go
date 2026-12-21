// Rich, glass-styled tool execution cards for 伙伴小屋 (Full Mode and Light Mode):
// single expandable tool cards, multi-step grouped tool rails, and the live stage
// execution pill. Zero raw `companion_*` names or internal room UUIDs are exposed.

import 'dart:convert';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';

import '../../feel/feel.dart';
import '../../l10n/l10n.dart';
import '../chat/model_sheet.dart' show effortLabel;
import '../chat/run_info.dart' show formatSpan;
import '../chat/tool_view.dart';
import '../chat/turn_summary.dart' show ToolKind, toolKindOf;
import '../chat/widgets/live_clock.dart';
import '../chat/widgets/stream_row.dart';
import '../chat/widgets/tool_row.dart' show ToolDetail;
import '../common/expand_reveal.dart';
import '../common/fluid_bits.dart';
import '../common/pressable.dart';
import '../common/smooth_size.dart';
import '../common/text_shimmer.dart';
import '../common/tool_glyph.dart';
import '../fx/orbs/thinking_orb.dart';
import '../hive/hive_bits.dart' show HiveMark;
import '../hive/hive_member_config_sheet.dart' show hiveFolderTail, hiveShortModelLabel;
import '../hive/hive_mode_badge.dart' show HiveModeBadge, hiveModeLabel;
import '../theme/app_icons.dart';
import '../theme/theme.dart';
import 'companion_backdrop.dart' show companionCardGlass;

/// Lifecycle status of a Companion tool call across Full Mode and Light Mode.
enum CompanionToolStatus { running, succeeded, failed, denied, cancelled }

/// Immutable UI snapshot of one Companion tool invocation, buildable from either
/// a Full Mode `(ToolChatItem, TraceSpan?)` or a Light Mode tool call record.
@immutable
class CompanionToolEntry {
  const CompanionToolEntry({
    required this.id,
    required this.name,
    required this.status,
    this.duration,
    this.startedAt,
    this.args = const {},
    this.resultJson,
    this.resultText,
    this.errorText,
    this.resolvedRoomId,
    this.resolvedRoomTitle,
    this.toolView,
  });

  /// Builds a snapshot from a Full Mode [ToolChatItem] and optional [TraceSpan].
  factory CompanionToolEntry.fromChatItem(
    ToolChatItem item, {
    TraceSpan? span,
    String? resolvedRoomId,
    String? resolvedRoomTitle,
  }) {
    final view = ToolView.of(item);
    final args = view.args ?? const <String, Object?>{};
    final resultJson = view.resultJson;
    final canonical = ToolGlyphs.canonicalName(item.name);
    final status = _statusFromChat(item.status, resultJson);
    final error = (status == CompanionToolStatus.failed || status == CompanionToolStatus.denied)
        ? (_str(resultJson, 'message') ?? view.failureText)
        : null;
    final roomId = resolvedRoomId ?? _resolveRoomId(canonical, resultJson);
    final roomTitle = resolvedRoomTitle ?? _resolveRoomTitle(canonical, args, resultJson);
    return CompanionToolEntry(
      id: item.callId,
      name: item.name,
      status: status,
      duration: span?.duration,
      startedAt: span?.start,
      args: args,
      resultJson: resultJson,
      resultText: item.resultText.isEmpty ? null : item.resultText,
      errorText: error,
      resolvedRoomId: roomId,
      resolvedRoomTitle: roomTitle,
      toolView: view,
    );
  }

  /// Builds a snapshot from Light Mode tool call fields (matching `CompanionLightToolCall`).
  factory CompanionToolEntry.fromLight({
    required String id,
    required String name,
    required CompanionToolStatus status,
    Map<String, Object?> args = const {},
    Map<String, Object?>? resultJson,
    String? resultText,
    String? errorText,
    DateTime? startedAt,
    DateTime? finishedAt,
    Duration? duration,
    String? resolvedRoomId,
    String? resolvedRoomTitle,
  }) {
    final decoded = resultJson ?? _decodeMap(resultText);
    final canonical = ToolGlyphs.canonicalName(name);
    final effectiveStatus = status == CompanionToolStatus.failed && _isUserDenied(decoded)
        ? CompanionToolStatus.denied
        : status;
    final effectiveError = (effectiveStatus == CompanionToolStatus.failed ||
            effectiveStatus == CompanionToolStatus.denied)
        ? (errorText?.trim().isNotEmpty == true ? errorText!.trim() : _str(decoded, 'message'))
        : errorText;
    final effectiveDuration =
        duration ??
        (startedAt != null && finishedAt != null && !finishedAt.isBefore(startedAt)
            ? finishedAt.difference(startedAt)
            : null);
    return CompanionToolEntry(
      id: id,
      name: name,
      status: effectiveStatus,
      duration: effectiveDuration,
      startedAt: startedAt,
      args: args,
      resultJson: decoded,
      resultText: resultText,
      errorText: effectiveError,
      resolvedRoomId: resolvedRoomId ?? _resolveRoomId(canonical, decoded),
      resolvedRoomTitle: resolvedRoomTitle ?? _resolveRoomTitle(canonical, args, decoded),
    );
  }

  final String id;
  final String name;
  final CompanionToolStatus status;
  final Duration? duration;
  final DateTime? startedAt;
  final Map<String, Object?> args;
  final Map<String, Object?>? resultJson;
  final String? resultText;
  final String? errorText;
  final String? resolvedRoomId;
  final String? resolvedRoomTitle;
  final ToolView? toolView;

  String get canonicalName => ToolGlyphs.canonicalName(name);
  bool get isRunning => status == CompanionToolStatus.running;
  bool get isFailed => status == CompanionToolStatus.failed;
  bool get isDenied => status == CompanionToolStatus.denied;
  bool get isHiveTool => canonicalName.startsWith('hive_');
  bool get isMemoryTool => const {
    'remember',
    'recall',
    'forget',
    'revise',
    'related',
    'merge',
    'person',
    'diary',
    'relationship',
    'impression',
  }.contains(canonicalName);
  bool get isDeviceTool =>
      canonicalName == 'reminder' ||
      canonicalName == 'map_open' ||
      canonicalName == 'photo_view' ||
      canonicalName.startsWith('photos_') ||
      canonicalName == 'recent_notices' ||
      canonicalName == 'notify_user';
  bool get isHostTool => !isHiveTool && !isMemoryTool && !isDeviceTool;
  bool get isDeletedRoom => canonicalName == 'hive_delete' && status == CompanionToolStatus.succeeded;
  bool get canOpenRoom => !isDeletedRoom && resolvedRoomId != null && resolvedRoomId!.isNotEmpty;
  bool get isNeedsApproval => resultJson?['needs_approval'] == true || resultJson?['code'] == 'needs_approval';
  String get verb => toolView?.verb ?? ToolGlyphs.labelFor(name);

  static bool _isUserDenied(Map<String, Object?>? json) =>
      json?['denied'] == true || json?['code'] == 'user_denied';

  static CompanionToolStatus _statusFromChat(ToolStatus status, Map<String, Object?>? resultJson) {
    if (_isUserDenied(resultJson)) return CompanionToolStatus.denied;
    return switch (status) {
      ToolStatus.streaming || ToolStatus.running || ToolStatus.awaitingApproval => CompanionToolStatus.running,
      ToolStatus.succeeded => CompanionToolStatus.succeeded,
      ToolStatus.failed => CompanionToolStatus.failed,
      ToolStatus.denied => CompanionToolStatus.denied,
      ToolStatus.cancelled => CompanionToolStatus.cancelled,
    };
  }

  static Map<String, Object?>? _decodeMap(String? raw) {
    if (raw == null) return null;
    final trimmed = raw.trim();
    if (!trimmed.startsWith('{') || !trimmed.endsWith('}')) return null;
    try {
      final parsed = jsonDecode(trimmed);
      return parsed is Map ? parsed.map((k, v) => MapEntry('$k', v)) : null;
    } on FormatException {
      return null;
    }
  }

  static String? _resolveRoomId(String canonical, Map<String, Object?>? resultJson) {
    if (!canonical.startsWith('hive_')) return null;
    return _str(resultJson, 'room');
  }

  static String? _resolveRoomTitle(String canonical, Map<String, Object?> args, Map<String, Object?>? resultJson) {
    if (!canonical.startsWith('hive_')) return null;
    return _str(resultJson, 'title') ?? (canonical == 'hive_start' ? _str(args, 'title') : null);
  }
}

/// Expandable glass card presenting a single Companion tool execution with rich
/// semantic badges for Hive member/room operations and structured details on expand.
class CompanionToolCard extends StatefulWidget {
  const CompanionToolCard({
    super.key,
    required this.entry,
    this.onOpenRoom,
    this.expandedImagesBuilder,
    this.initiallyExpanded = false,
    this.nested = false,
  });

  final CompanionToolEntry entry;
  final ValueChanged<String>? onOpenRoom;

  /// Optional lazy builder for tool-output image previews, invoked only when
  /// the expanded body is built so collapsed tool folds never leak images.
  final Widget? Function(BuildContext context)? expandedImagesBuilder;
  final bool initiallyExpanded;

  /// Slightly lighter visual weight when placed inside [CompanionToolGroupCard].
  final bool nested;

  @override
  State<CompanionToolCard> createState() => _CompanionToolCardState();
}

class _CompanionToolCardState extends State<CompanionToolCard> {
  late bool _expanded = widget.initiallyExpanded;

  void _toggle() {
    Feel.tick();
    setState(() => _expanded = !_expanded);
  }

  GlassStyle _cardStyle(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dsh = DshColors.of(context);
    final dark = theme.brightness == Brightness.dark;
    final base = companionCardGlass(context);
    final entry = widget.entry;
    if (entry.isDenied || entry.isNeedsApproval) {
      return base.copyWith(
        fill: Color.alphaBlend(dsh.warning.withValues(alpha: dark ? 0.10 : 0.05), base.fill),
        fallbackFill: Color.alphaBlend(dsh.warning.withValues(alpha: dark ? 0.12 : 0.05), base.fallbackFill),
        hairline: dsh.warning.withValues(alpha: dark ? 0.42 : 0.32),
        rim: dsh.warning.withValues(alpha: dark ? 0.24 : 0.18),
        shadows: widget.nested ? const [] : base.shadows,
      );
    }
    if (entry.isFailed) {
      return base.copyWith(
        fill: Color.alphaBlend(dsh.danger.withValues(alpha: dark ? 0.12 : 0.06), base.fill),
        fallbackFill: Color.alphaBlend(dsh.danger.withValues(alpha: dark ? 0.14 : 0.06), base.fallbackFill),
        hairline: dsh.danger.withValues(alpha: dark ? 0.44 : 0.34),
        rim: dsh.danger.withValues(alpha: dark ? 0.28 : 0.20),
        shadows: widget.nested ? const [] : base.shadows,
      );
    }
    if (entry.isRunning) {
      return base.copyWith(
        hairline: scheme.primary.withValues(alpha: dark ? 0.42 : 0.28),
        rim: scheme.primary.withValues(alpha: dark ? 0.28 : 0.18),
        shadows: widget.nested ? const [] : base.shadows,
      );
    }
    return widget.nested ? base.copyWith(shadows: const []) : base;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dsh = DshColors.of(context);
    final entry = widget.entry;
    final canTapRoom = entry.canOpenRoom && widget.onOpenRoom != null;
    final roomTitle = entry.resolvedRoomTitle;
    final showRoomPill = roomTitle != null && roomTitle.isNotEmpty;
    final subtitle = _buildContextRow(context, entry);

    return GlassSurface(
      key: ValueKey('companion-tool-card-${entry.id}'),
      tier: GlassTier.card,
      style: _cardStyle(context),
      borderRadius: AppShape.radiusMd,
      blur: false,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            button: true,
            expanded: _expanded,
            label: '${entry.verb}${showRoomPill ? ' $roomTitle' : ''}',
            child: InkWell(
              key: ValueKey('companion-tool-header-${entry.id}'),
              onTap: _toggle,
              borderRadius: AppShape.radiusMd,
              child: Padding(
                padding: EdgeInsets.fromLTRB(12, widget.nested ? 9 : 10, 10, subtitle == null ? 10 : 8),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      spacing: 8,
                      children: [
                        ToolGlyph(name: entry.name, size: 22),
                        Expanded(
                          child: Row(
                            spacing: 6,
                            children: [
                              Flexible(
                                child: TextShimmer(
                                  entry.verb,
                                  active: entry.isRunning,
                                  exclusive: true,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.labelLarge?.copyWith(
                                    fontWeight: FontWeight.w600,
                                    color: scheme.onSurface,
                                  ),
                                ),
                              ),
                              if (showRoomPill)
                                _RoomPill(
                                  key: ValueKey('companion-tool-room-pill-${entry.id}'),
                                  title: roomTitle,
                                  onTap: canTapRoom ? () => widget.onOpenRoom!(entry.resolvedRoomId!) : null,
                                ),
                            ],
                          ),
                        ),
                        _StatusTrail(entry: entry),
                        if (entry.duration case final d?)
                          Text(
                            formatSpan(d),
                            style: AppType.tabular(
                              theme.textTheme.labelSmall!.copyWith(color: dsh.textTertiary),
                            ),
                          ),
                        StreamChevron(open: _expanded),
                      ],
                    ),
                    if (subtitle != null) Padding(padding: const EdgeInsets.only(top: 7, left: 30), child: subtitle),
                  ],
                ),
              ),
            ),
          ),
          ExpandReveal(
            open: _expanded,
            duration: AppMotion.collapse,
            curve: AppMotion.collapseCurve,
            child: _ExpandedBody(
              entry: entry,
              onOpenRoom: canTapRoom ? () => widget.onOpenRoom!(entry.resolvedRoomId!) : null,
              openRoomLabel: l10n.companionToolOpenRoom,
              expandedImagesBuilder: widget.expandedImagesBuilder,
            ),
          ),
        ],
      ),
    );
  }

  Widget? _buildContextRow(BuildContext context, CompanionToolEntry entry) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final dsh = DshColors.of(context);

    // 1. Approval / Denied / Failure reasons always take priority for clarity.
    if (entry.isNeedsApproval) {
      final summary = _str(entry.resultJson, 'summary') ?? entry.errorText;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 4,
        children: [
          _ToneTag(
            icon: AppIcons.approval,
            label: l10n.companionToolNeedsApproval,
            bg: dsh.warningContainer,
            fg: dsh.onWarningContainer,
          ),
          if (summary != null && summary.isNotEmpty)
            Text(
              summary,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall?.copyWith(color: dsh.warning),
            ),
        ],
      );
    }

    if (entry.isDenied) {
      final msg = entry.errorText;
      return Wrap(
        spacing: 6,
        runSpacing: 4,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          _ToneTag(
            icon: AppIcons.blocked,
            label: l10n.commonDeclined,
            bg: dsh.warningContainer,
            fg: dsh.onWarningContainer,
          ),
          if (msg != null && msg.isNotEmpty)
            Text(
              msg,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall?.copyWith(color: dsh.warning),
            ),
        ],
      );
    }

    if (entry.isFailed) {
      final msg = entry.errorText ?? l10n.hiveAskFailed;
      final candidates = _extractCandidates(entry.resultJson);
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 5,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 5,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 1.5),
                child: Icon(AppIcons.warning, size: 13, color: dsh.danger),
              ),
              Expanded(
                child: Text(
                  msg,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(color: dsh.danger, height: 1.35),
                ),
              ),
            ],
          ),
          if (candidates.isNotEmpty) ...[
            Builder(
              builder: (_) {
                final counts = <String, int>{};
                for (final candidate in candidates) {
                  counts[candidate.name] = (counts[candidate.name] ?? 0) + 1;
                }
                return Wrap(
                  spacing: 5,
                  runSpacing: 4,
                  children: [
                    for (final candidate in candidates)
                      _MemberPill(
                        agent: candidate.agent,
                        name: (counts[candidate.name] ?? 0) > 1 && candidate.seat.isNotEmpty
                            ? '${candidate.name} (${candidate.seat})'
                            : candidate.name,
                      ),
                  ],
                );
              },
            ),
          ],
        ],
      );
    }

    if (entry.status == CompanionToolStatus.cancelled) {
      return _ToneTag(
        icon: AppIcons.stopped,
        label: l10n.commonCancelled,
        bg: dsh.codeWellBg,
        fg: dsh.textTertiary,
      );
    }

    final succeeded = entry.status == CompanionToolStatus.succeeded;

    // 2. Rich contextual rows per Hive / Companion tool.
    switch (entry.canonicalName) {
      case 'hive_invite':
        final members = _extractMemberItems(
          entry.resultJson?['added'] ?? entry.args['members'] ?? entry.args['agents'],
        );
        if (members.isEmpty) return null;
        return Wrap(
          spacing: 5,
          runSpacing: 5,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            if (succeeded)
              _ToneTag(
                label: l10n.companionToolBadgeJoined,
                bg: dsh.successContainer,
                fg: dsh.onSuccessContainer,
              ),
            for (final member in members) ...[
              _MemberPill(agent: member.agent, name: member.name),
              if (member.model case final model? when model.isNotEmpty)
                _MicroChip(icon: AppIcons.model, label: hiveShortModelLabel(model)),
              if (member.effort case final effort? when effort.isNotEmpty)
                _MicroChip(icon: AppIcons.featured, label: effortLabel(effort)),
              if (member.cwd case final cwd? when cwd.isNotEmpty)
                _MicroChip(icon: AppIcons.folder, label: hiveFolderTail(cwd)),
              if (member.mode case final mode? when mode.isNotEmpty) HiveModeBadge(mode: mode, compact: true),
            ],
          ],
        );

      case 'hive_kick':
        final removed = _asMap(entry.resultJson?['removed']);
        final name = _str(removed, 'name') ?? _str(entry.args, 'member');
        final agent = _str(removed, 'agent') ?? '';
        if (name == null) return null;
        return Wrap(
          spacing: 6,
          runSpacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            if (succeeded)
              _ToneTag(
                label: l10n.companionToolBadgeRemoved,
                bg: dsh.dangerContainer,
                fg: dsh.onDangerContainer,
              ),
            _MemberPill(agent: agent, name: name),
          ],
        );

      case 'hive_member_config':
        final current = _asMap(entry.resultJson?['current']);
        final memberName = _str(entry.resultJson, 'member') ?? _str(current, 'name') ?? _str(entry.args, 'member');
        final agent = _str(entry.resultJson, 'agent') ?? _str(current, 'agent') ?? '';
        final changes = _asMap(entry.resultJson?['changes']) ?? entry.args;
        final chips = _configChangeChips(context, changes, resetFlag: entry.resultJson?['reset'] == true);
        if (memberName == null && chips.isEmpty) return null;
        return Wrap(
          spacing: 5,
          runSpacing: 5,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            if (memberName != null) _MemberPill(agent: agent, name: memberName),
            ...chips,
          ],
        );

      case 'hive_start':
        final members = _extractMemberItems(
          entry.resultJson?['members'] ?? entry.resultJson?['agents'] ?? entry.args['members'] ?? entry.args['agents'],
        );
        final each = entry.resultJson?['each'] == true || entry.args['each'] == true;
        final folder = _str(entry.resultJson, 'folder') ?? _str(entry.args, 'folder');
        final job = _str(entry.args, 'job');
        if (members.isEmpty && folder == null && job == null) return null;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 5,
          children: [
            if (members.isNotEmpty || folder != null)
              Wrap(
                spacing: 5,
                runSpacing: 5,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  _MicroChip(
                    icon: AppIcons.team,
                    label: each ? l10n.companionHiveModeEach : l10n.companionHiveModeSplit,
                  ),
                  for (final member in members.take(4)) _MemberPill(agent: member.agent, name: member.name),
                  if (members.length > 4) _MicroChip(label: '+${members.length - 4}'),
                  if (folder != null) _MicroChip(icon: AppIcons.folder, label: hiveFolderTail(folder)),
                ],
              ),
            if (job != null && members.isEmpty)
              Text(
                headlineOf(job),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
              ),
          ],
        );

      case 'hive_look':
        return _buildHiveLookRow(context, entry);

      case 'hive_say':
        final to = _str(entry.resultJson, 'to') ?? _str(entry.args, 'to');
        final text = _str(entry.args, 'text');
        if (to == null && text == null) return null;
        return Row(
          spacing: 6,
          children: [
            if (to != null) _MicroChip(icon: AppIcons.mention, label: to),
            if (text != null)
              Expanded(
                child: Text(
                  headlineOf(text),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                ),
              ),
          ],
        );

      case 'hive_answer':
        final text = _str(entry.args, 'text');
        final taskTitle = _str(entry.resultJson, 'taskTitle');
        if (text == null && taskTitle == null) return null;
        return Wrap(
          spacing: 6,
          runSpacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            if (taskTitle != null) _MicroChip(icon: AppIcons.todo, label: taskTitle),
            if (text != null)
              _ToneTag(
                icon: AppIcons.toConfirm,
                label: headlineOf(text),
                bg: theme.colorScheme.primary.withValues(alpha: 0.12),
                fg: theme.colorScheme.primary,
              ),
          ],
        );

      case 'hive_task':
        final action = _str(entry.resultJson, 'action') ?? _str(entry.args, 'action');
        final taskTitle = _str(entry.resultJson, 'taskTitle') ?? _str(entry.args, 'title');
        final to = _str(entry.resultJson, 'to') ?? _str(entry.args, 'to');
        final isAssign = action == 'assign' || (action == null && _str(entry.args, 'task') != null);
        return Wrap(
          spacing: 6,
          runSpacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            if (succeeded)
              _ToneTag(
                label: isAssign ? l10n.companionToolBadgeTaskAssigned : l10n.companionToolBadgeTaskCreated,
                bg: dsh.infoContainer,
                fg: dsh.onInfoContainer,
              ),
            if (taskTitle != null)
              Text(
                headlineOf(taskTitle),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurface),
              ),
            if (to != null) _MicroChip(icon: AppIcons.mention, label: to),
          ],
        );

      case 'hive_stop':
        if (entry.status != CompanionToolStatus.succeeded) return null;
        return Text(
          l10n.companionToolBadgeStopped,
          style: theme.textTheme.bodySmall?.copyWith(color: dsh.textTertiary),
        );

      case 'hive_delete':
        if (entry.status != CompanionToolStatus.succeeded) return null;
        return _ToneTag(
          icon: AppIcons.delete,
          label: l10n.companionToolBadgeDeleted,
          bg: dsh.dangerContainer,
          fg: dsh.onDangerContainer,
        );

      default:
        final summary = _genericSummary(entry);
        if (summary.isEmpty) return null;
        final isCode = entry.toolView?.summaryIsCode ?? false;
        return Text(
          summary,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: isCode
              ? AppType.mono(size: 12, color: dsh.textTertiary)
              : theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
        );
    }
  }

  Widget? _buildHiveLookRow(BuildContext context, CompanionToolEntry entry) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final dsh = DshColors.of(context);
    final res = entry.resultJson;
    if (res == null) return null;

    // Room detail lookup.
    if (res.containsKey('room')) {
      final done = _str(res, 'done');
      final watchArg = entry.args['watch'];
      final memberCount = res['memberCount'] is int ? res['memberCount']! as int : null;
      final pendingAsks = res['pendingAsks'] is int ? res['pendingAsks']! as int : 0;
      return Wrap(
        spacing: 5,
        runSpacing: 4,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          if (watchArg is bool)
            _ToneTag(
              icon: watchArg ? AppIcons.notificationsOn : AppIcons.notificationsOff,
              label: watchArg ? l10n.companionToolBadgeWatching : l10n.companionToolBadgeUnwatched,
              bg: watchArg ? theme.colorScheme.primary.withValues(alpha: 0.13) : dsh.codeWellBg,
              fg: watchArg ? theme.colorScheme.primary : dsh.textTertiary,
            ),
          if (done != null) _MicroChip(icon: AppIcons.todo, label: done),
          if (memberCount != null && memberCount > 0)
            _MicroChip(icon: AppIcons.team, label: '$memberCount'),
          if (pendingAsks > 0)
            _ToneTag(
              icon: AppIcons.approval,
              label: '${l10n.companionHiveStateApprove} $pendingAsks',
              bg: dsh.warningContainer,
              fg: dsh.onWarningContainer,
            ),
        ],
      );
    }

    // Overview lookup.
    final devices = res['devices'];
    final rooms = res['rooms'];
    if (devices is List || rooms is List) {
      final deviceCount = devices is List ? devices.length : 0;
      var agentCount = 0;
      if (devices is List) {
        for (final device in devices) {
          if (device is Map && device['agents'] is List) {
            agentCount += (device['agents']! as List).length;
          }
        }
      }
      final roomCount = res['totalRooms'] is int
          ? res['totalRooms']! as int
          : (rooms is List ? rooms.length : 0);
      final label = agentCount > 0
          ? l10n.companionToolHiveLookFullCounts(deviceCount, agentCount, roomCount)
          : l10n.companionToolHiveLookCounts(deviceCount, roomCount);
      return Text(
        label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: AppType.tabular(theme.textTheme.bodySmall!.copyWith(color: theme.colorScheme.onSurfaceVariant)),
      );
    }
    return null;
  }

  List<Widget> _configChangeChips(
    BuildContext context,
    Map<String, Object?> changes, {
    required bool resetFlag,
  }) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final chips = <Widget>[];
    if (changes.containsKey('name')) {
      final v = changes['name'];
      chips.add(
        _MicroChip(
          icon: AppIcons.rename,
          label: _isClearValue(v) ? l10n.companionToolBadgeDefault : '$v'.trim(),
        ),
      );
    }
    if (changes.containsKey('model')) {
      final v = changes['model'];
      chips.add(
        _MicroChip(
          icon: AppIcons.model,
          label: _isClearValue(v) ? l10n.companionToolBadgeDefault : hiveShortModelLabel('$v'),
        ),
      );
    }
    if (changes.containsKey('effort')) {
      final v = changes['effort'];
      chips.add(
        _MicroChip(
          icon: AppIcons.featured,
          label: _isClearValue(v) ? l10n.companionToolBadgeDefault : effortLabel('$v'.trim()),
        ),
      );
    }
    if (changes.containsKey('cwd')) {
      final v = changes['cwd'];
      chips.add(
        _MicroChip(
          icon: AppIcons.folder,
          label: _isClearValue(v) ? l10n.roomMemberCwdFollowRoom : hiveFolderTail('$v'.trim()),
        ),
      );
    }
    if (changes.containsKey('mode')) {
      final v = changes['mode'];
      if (_isClearValue(v)) {
        chips.add(_MicroChip(icon: AppIcons.permissions, label: l10n.companionToolBadgeDefault));
      } else {
        chips.add(HiveModeBadge(mode: '$v'.trim(), compact: true));
      }
    }
    if (changes['reset'] == true || resetFlag) {
      chips.add(
        _ToneTag(
          icon: AppIcons.restart,
          label: l10n.companionToolBadgeResetSession,
          bg: scheme.primary.withValues(alpha: 0.13),
          fg: scheme.primary,
        ),
      );
    }
    return chips;
  }

  static String _genericSummary(CompanionToolEntry entry) {
    if (entry.toolView case final view?) return view.summary;
    for (final key in const ['content', 'text', 'query', 'title', 'message', 'place', 'command', 'file_path', 'path']) {
      if (_str(entry.args, key) case final value?) return headlineOf(value);
    }
    return '';
  }
}

/// Groups consecutive multi-step tool calls under a categorized header with live
/// progress while running and an expandable [StreamThread] vertical rail.
class CompanionToolGroupCard extends StatefulWidget {
  const CompanionToolGroupCard({
    super.key,
    required this.entries,
    this.onOpenRoom,
    this.expandedImagesBuilder,
    this.initiallyExpanded = false,
  });

  final List<CompanionToolEntry> entries;
  final ValueChanged<String>? onOpenRoom;
  final Widget? Function(CompanionToolEntry entry)? expandedImagesBuilder;
  final bool initiallyExpanded;

  @override
  State<CompanionToolGroupCard> createState() => _CompanionToolGroupCardState();
}

class _CompanionToolGroupCardState extends State<CompanionToolGroupCard> {
  late bool _expanded = widget.initiallyExpanded;

  void _toggle() {
    Feel.tick();
    setState(() => _expanded = !_expanded);
  }

  @override
  Widget build(BuildContext context) {
    final entries = widget.entries;
    if (entries.isEmpty) return const SizedBox.shrink();
    if (entries.length == 1) {
      return CompanionToolCard(
        entry: entries.single,
        onOpenRoom: widget.onOpenRoom,
        expandedImagesBuilder: widget.expandedImagesBuilder == null
            ? null
            : (_) => widget.expandedImagesBuilder!(entries.single),
        initiallyExpanded: widget.initiallyExpanded,
      );
    }

    final l10n = context.l10n;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dsh = DshColors.of(context);
    final dark = theme.brightness == Brightness.dark;

    var hiveCount = 0;
    var memoryCount = 0;
    var deviceCount = 0;
    var hostCount = 0;
    var failedCount = 0;
    var completedCount = 0;
    var totalMs = 0;
    CompanionToolEntry? activeEntry;

    for (final entry in entries) {
      if (entry.isHiveTool) {
        hiveCount++;
      } else if (entry.isMemoryTool) {
        memoryCount++;
      } else if (entry.isDeviceTool) {
        deviceCount++;
      } else {
        hostCount++;
      }
      if (entry.isFailed && !entry.isNeedsApproval) failedCount++;
      if (entry.isRunning) {
        activeEntry = entry;
      } else {
        completedCount++;
      }
      if (entry.duration case final d?) totalMs += d.inMilliseconds;
    }

    final running = activeEntry != null;
    final segments = <String>[
      if (hiveCount > 0) l10n.companionToolCatHive(hiveCount),
      if (memoryCount > 0) l10n.companionToolCatMemory(memoryCount),
      if (deviceCount > 0) l10n.companionToolCatDevice(deviceCount),
      if (hostCount > 0) l10n.companionToolCatHost(hostCount),
    ];
    final summaryTitle = segments.join(' · ');
    final baseGlass = companionCardGlass(context);
    final groupStyle = failedCount > 0
        ? baseGlass.copyWith(hairline: dsh.danger.withValues(alpha: dark ? 0.42 : 0.30))
        : running
        ? baseGlass.copyWith(hairline: scheme.primary.withValues(alpha: dark ? 0.40 : 0.28))
        : baseGlass;

    final leadGlyph = running
        ? (AppMotion.fluid(context)
              ? SizedBox.square(
                  dimension: 22,
                  child: Center(child: QuietArc(size: 15, color: scheme.primary)),
                )
              : SizedBox.square(
                  dimension: 22,
                  child: Center(child: ThinkingOrb(state: _orbFor(activeEntry), size: OrbSize.px20, displaySize: 16)),
                ))
        : failedCount > 0
        ? SizedBox.square(
            dimension: 22,
            child: DecoratedBox(
              decoration: ShapeDecoration(
                color: dsh.dangerContainer,
                shape: const RoundedSuperellipseBorder(borderRadius: BorderRadius.all(Radius.circular(7))),
              ),
              child: Icon(AppIcons.error, size: 13.5, color: dsh.onDangerContainer),
            ),
          )
        : ToolGlyph(name: hiveCount > 0 ? 'hive_look' : entries.first.name, size: 22);

    final liveEntry = !_expanded ? activeEntry : null;
    return GlassSurface(
      key: const ValueKey('companion-tool-group-card'),
      tier: GlassTier.card,
      style: groupStyle,
      borderRadius: AppShape.radiusMd,
      blur: false,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            button: true,
            expanded: _expanded,
            label: summaryTitle,
            child: InkWell(
              key: const ValueKey('companion-tool-group-header'),
              onTap: _toggle,
              borderRadius: AppShape.radiusMd,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 10, 10, 10),
                child: Row(
                  spacing: 8,
                  children: [
                    leadGlyph,
                    Expanded(
                      child: TextShimmer(
                        summaryTitle,
                        active: running,
                        exclusive: true,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w600),
                      ),
                    ),
                    if (failedCount > 0)
                      _ToneTag(
                        key: const ValueKey('companion-tool-group-failed'),
                        label: l10n.companionToolFailedCount(failedCount),
                        bg: dsh.dangerContainer,
                        fg: dsh.onDangerContainer,
                      ),
                    if (running)
                      Container(
                        key: const ValueKey('companion-tool-group-progress'),
                        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                        decoration: ShapeDecoration(
                          color: scheme.primary.withValues(alpha: dark ? 0.20 : 0.11),
                          shape: const StadiumBorder(),
                        ),
                        child: Text(
                          '${completedCount + 1}/${entries.length}',
                          style: AppType.tabular(
                            theme.textTheme.labelSmall!.copyWith(
                              color: scheme.primary,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      )
                    else if (totalMs > 0)
                      Text(
                        formatSpan(Duration(milliseconds: totalMs)),
                        style: AppType.tabular(theme.textTheme.labelSmall!.copyWith(color: dsh.textTertiary)),
                      ),
                    StreamChevron(open: _expanded),
                  ],
                ),
              ),
            ),
          ),
          if (liveEntry != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 0, 10, 10),
              child: CompanionToolCard(
                key: ValueKey('companion-tool-group-live-${liveEntry.id}'),
                entry: liveEntry,
                onOpenRoom: widget.onOpenRoom,
                expandedImagesBuilder: widget.expandedImagesBuilder == null
                    ? null
                    : (_) => widget.expandedImagesBuilder!(liveEntry),
                nested: true,
              ),
            ),
          ExpandReveal(
            open: _expanded,
            duration: AppMotion.collapse,
            curve: AppMotion.collapseCurve,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(10, 2, 10, 10),
              child: StreamThread(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 6,
                  children: [
                    for (final entry in entries)
                      CompanionToolCard(
                        key: ValueKey('companion-tool-group-item-${entry.id}'),
                        entry: entry,
                        onOpenRoom: widget.onOpenRoom,
                        expandedImagesBuilder: widget.expandedImagesBuilder == null
                            ? null
                            : (_) => widget.expandedImagesBuilder!(entry),
                        nested: true,
                      ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Live stage execution pill: `[ToolGlyph(18)] <localized verb> · <target>`.
/// Per `flutter-motion` §5, elapsed seconds and subtle spinner appear only once
/// `elapsed >= 2s` so sub-2s calls stay quiet and glitch-free.
class CompanionLiveToolBadge extends StatelessWidget {
  const CompanionLiveToolBadge({
    super.key,
    required this.name,
    this.target,
    this.startedAt,
    this.elapsed,
    this.onTap,
    this.grouped = false,
  });

  final String name;
  final String? target;
  final DateTime? startedAt;

  /// Optional explicit elapsed override for deterministic tests & previews.
  final Duration? elapsed;
  final VoidCallback? onTap;
  final bool grouped;

  static const _showElapsedAfter = Duration(seconds: 2);

  @override
  Widget build(BuildContext context) {
    final verb = ToolGlyphs.labelFor(name);
    final cleanTarget = target?.trim();
    final label = cleanTarget != null && cleanTarget.isNotEmpty ? '$verb · $cleanTarget' : verb;

    Widget buildPill(Duration? currentElapsed) {
      final theme = Theme.of(context);
      final scheme = theme.colorScheme;
      final dsh = DshColors.of(context);
      final showElapsed = currentElapsed != null && currentElapsed >= _showElapsedAfter;

      final pill = GlassSurface(
        key: const ValueKey('companion-live-tool-badge'),
        tier: GlassTier.pill,
        style: companionCardGlass(context).copyWith(
          hairline: scheme.primary.withValues(alpha: theme.brightness == Brightness.dark ? 0.36 : 0.24),
        ),
        grouped: grouped,
        stadium: true,
        padding: const EdgeInsets.fromLTRB(7, 5, 11, 5),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          spacing: 7,
          children: [
            ToolGlyph(name: name, size: 18),
            Flexible(
              child: TextShimmer(
                label,
                active: true,
                exclusive: true,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                  color: scheme.onSurface,
                ),
              ),
            ),
            SmoothSize(
              duration: AppMotion.of(context, AppMotion.quick),
              alignment: AlignmentDirectional.centerEnd,
              child: showElapsed
                  ? Row(
                      key: const ValueKey('companion-live-tool-elapsed'),
                      mainAxisSize: MainAxisSize.min,
                      spacing: 5,
                      children: [
                        if (AppMotion.fluid(context))
                          QuietArc(size: 11, color: scheme.primary)
                        else
                          ThinkingOrb(state: OrbState.working, size: OrbSize.px20, displaySize: 13),
                        Text(
                          formatSpan(Duration(seconds: currentElapsed.inSeconds)),
                          style: AppType.tabular(theme.textTheme.labelSmall!.copyWith(color: dsh.textTertiary)),
                        ),
                      ],
                    )
                  : const SizedBox.shrink(),
            ),
          ],
        ),
      );

      return onTap == null ? pill : Pressable(onTap: onTap, semanticLabel: label, child: pill);
    }

    if (elapsed != null || startedAt == null) {
      return buildPill(elapsed);
    }
    return LiveElapsed(since: startedAt, builder: (_, liveElapsed) => buildPill(liveElapsed));
  }
}

class _StatusTrail extends StatelessWidget {
  const _StatusTrail({required this.entry});

  final CompanionToolEntry entry;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final dsh = DshColors.of(context);
    if (entry.isNeedsApproval) {
      return Icon(AppIcons.approval, size: 14, color: dsh.warning);
    }
    return switch (entry.status) {
      CompanionToolStatus.running => AppMotion.fluid(context)
          ? QuietArc(size: 14, color: scheme.primary)
          : ThinkingOrb(state: _orbFor(entry), size: OrbSize.px20, displaySize: 16),
      CompanionToolStatus.succeeded => AppMotion.reduced(context)
          ? Icon(AppIcons.done, size: 14, color: dsh.success)
          : DrawnCheck(size: 14, color: dsh.success),
      CompanionToolStatus.failed => Icon(AppIcons.failed, size: 14, color: dsh.danger),
      CompanionToolStatus.denied => Icon(AppIcons.blocked, size: 14, color: dsh.warning),
      CompanionToolStatus.cancelled => Icon(AppIcons.stopped, size: 14, color: dsh.textTertiary),
    };
  }
}

OrbState _orbFor(CompanionToolEntry entry) {
  if (entry.toolView case final view?) {
    return switch (toolKindOf(view.item)) {
      ToolKind.command => OrbState.solving,
      ToolKind.edit => OrbState.composing,
      ToolKind.read || ToolKind.search || ToolKind.web => OrbState.searching,
      ToolKind.agent => OrbState.working,
      ToolKind.todo => OrbState.weaving,
      ToolKind.other => OrbState.working,
    };
  }
  return switch (entry.canonicalName) {
    'hive_look' || 'recall' => OrbState.searching,
    'hive_task' || 'remember' || 'reminder' => OrbState.weaving,
    _ => OrbState.working,
  };
}

class _RoomPill extends StatelessWidget {
  const _RoomPill({super.key, required this.title, this.onTap});

  final String title;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    final pill = DecoratedBox(
      decoration: ShapeDecoration(
        color: scheme.primary.withValues(alpha: dark ? 0.20 : 0.11),
        shape: StadiumBorder(
          side: BorderSide(color: scheme.primary.withValues(alpha: dark ? 0.30 : 0.18), width: 0.5),
        ),
      ),
      child: Padding(
        padding: EdgeInsets.fromLTRB(7, 2.5, onTap == null ? 7 : 5, 2.5),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          spacing: 3.5,
          children: [
            Icon(AppIcons.hive, size: 11, color: scheme.primary),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 120),
              child: Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelSmall?.copyWith(
                  color: scheme.primary,
                  fontWeight: FontWeight.w600,
                  height: 1.15,
                ),
              ),
            ),
            if (onTap != null) Icon(AppIcons.disclosure, size: 10.5, color: scheme.primary.withValues(alpha: 0.8)),
          ],
        ),
      ),
    );
    if (onTap == null) return pill;
    return Semantics(
      button: true,
      label: title,
      child: GestureDetector(behavior: HitTestBehavior.opaque, onTap: feelTap(onTap!), child: pill),
    );
  }
}

class _MemberPill extends StatelessWidget {
  const _MemberPill({required this.agent, required this.name});

  final String agent;
  final String name;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    return DecoratedBox(
      decoration: ShapeDecoration(
        color: scheme.onSurface.withValues(alpha: dark ? 0.09 : 0.055),
        shape: const StadiumBorder(),
      ),
      child: Padding(
        padding: EdgeInsets.fromLTRB(agent.isNotEmpty ? 4 : 7, 2.5, 7.5, 2.5),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          spacing: 4.5,
          children: [
            if (agent.isNotEmpty) HiveMark(agent, name: name, size: 15),
            Text(
              name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.labelSmall?.copyWith(
                color: scheme.onSurface,
                fontWeight: FontWeight.w500,
                height: 1.15,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _MicroChip extends StatelessWidget {
  const _MicroChip({this.icon, required this.label});

  final IconData? icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    return DecoratedBox(
      decoration: ShapeDecoration(
        color: scheme.onSurface.withValues(alpha: dark ? 0.08 : 0.05),
        shape: const StadiumBorder(),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6.5, vertical: 2.5),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          spacing: 3.5,
          children: [
            if (icon != null) Icon(icon, size: 10.5, color: scheme.onSurfaceVariant),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.labelSmall?.copyWith(color: scheme.onSurfaceVariant, height: 1.15),
            ),
          ],
        ),
      ),
    );
  }
}

class _ToneTag extends StatelessWidget {
  const _ToneTag({super.key, this.icon, required this.label, required this.bg, required this.fg});

  final IconData? icon;
  final String label;
  final Color bg;
  final Color fg;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return DecoratedBox(
      decoration: ShapeDecoration(color: bg, shape: const StadiumBorder()),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          spacing: 3.5,
          children: [
            if (icon != null) Icon(icon, size: 11, color: fg),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.labelSmall?.copyWith(color: fg, fontWeight: FontWeight.w600, height: 1.15),
            ),
          ],
        ),
      ),
    );
  }
}

class _ExpandedBody extends StatelessWidget {
  const _ExpandedBody({
    required this.entry,
    required this.onOpenRoom,
    required this.openRoomLabel,
    this.expandedImagesBuilder,
  });

  final CompanionToolEntry entry;
  final VoidCallback? onOpenRoom;
  final String openRoomLabel;
  final Widget? Function(BuildContext context)? expandedImagesBuilder;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dsh = DshColors.of(context);
    final dark = theme.brightness == Brightness.dark;
    final expandedImages = expandedImagesBuilder?.call(context);

    // Host tools (bash / edit / read / grep / ...) reuse the full chat ToolDetail.
    if (entry.toolView != null && entry.isHostTool) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(10, 0, 10, 10),
        child: expandedImages == null
            ? ToolDetail(view: entry.toolView!)
            : Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 8,
                children: [
                  ToolDetail(view: entry.toolView!, showImages: false),
                  expandedImages,
                ],
              ),
      );
    }

    final paramRows = _structuredParamRows(context, entry);
    final resultRows = _structuredResultRows(context, entry);
    final fallbackResult = resultRows.isEmpty ? _fallbackResultText(entry) : null;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Divider(height: 1, thickness: 0.5, color: scheme.outlineVariant.withValues(alpha: 0.5)),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 10,
            children: [
              if (paramRows.isNotEmpty)
                _DetailSection(
                  title: l10n.chatParameters,
                  child: _KeyValueTable(rows: paramRows),
                ),
              if (entry.isFailed || entry.isDenied || entry.isNeedsApproval)
                _DetailSection(
                  title: entry.isDenied || entry.isNeedsApproval ? l10n.commonStatus : l10n.chatError,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: (entry.isDenied || entry.isNeedsApproval ? dsh.warning : dsh.danger).withValues(
                        alpha: dark ? 0.14 : 0.08,
                      ),
                      borderRadius: AppShape.radiusSm,
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                      child: Text(
                        entry.errorText ??
                            (entry.isNeedsApproval
                                ? l10n.companionToolNeedsApproval
                                : entry.isDenied
                                ? l10n.chatToolDeclined
                                : l10n.hiveAskFailed),
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: entry.isDenied || entry.isNeedsApproval ? dsh.warning : dsh.danger,
                          height: 1.4,
                        ),
                      ),
                    ),
                  ),
                )
              else if (entry.status == CompanionToolStatus.cancelled)
                _DetailSection(
                  title: l10n.commonStatus,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    spacing: 6,
                    children: [
                      Icon(AppIcons.stopped, size: 14, color: dsh.textTertiary),
                      Text(
                        l10n.commonCancelled,
                        style: theme.textTheme.bodySmall?.copyWith(color: dsh.textTertiary),
                      ),
                    ],
                  ),
                )
              else if (resultRows.isNotEmpty)
                _DetailSection(
                  title: l10n.chatResult,
                  child: _KeyValueTable(rows: resultRows),
                )
              else if (entry.isRunning)
                Text(
                  l10n.chatToolRunning,
                  style: theme.textTheme.bodySmall?.copyWith(color: dsh.textTertiary),
                )
              else if (fallbackResult != null)
                _DetailSection(
                  title: l10n.chatResult,
                  child: DecoratedBox(
                    decoration: BoxDecoration(color: dsh.codeWellBg, borderRadius: AppShape.radiusSm),
                    child: Padding(
                      padding: const EdgeInsets.all(9),
                      child: Text(
                        fallbackResult,
                        maxLines: 6,
                        overflow: TextOverflow.ellipsis,
                        style: AppType.monoSmall(color: dsh.codeWellFg),
                      ),
                    ),
                  ),
                ),
              ?expandedImages,
              if (onOpenRoom != null)
                Align(
                  alignment: AlignmentDirectional.centerEnd,
                  child: FilledButton.tonal(
                    key: ValueKey('companion-tool-open-room-${entry.id}'),
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(0, 32),
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      textStyle: theme.textTheme.labelMedium?.copyWith(fontWeight: FontWeight.w600),
                    ),
                    onPressed: feelTap(onOpenRoom!),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      spacing: 5,
                      children: [
                        const Icon(AppIcons.hive, size: 13.5),
                        Text(openRoomLabel),
                        const Icon(AppIcons.disclosure, size: 12),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

class _DetailSection extends StatelessWidget {
  const _DetailSection({required this.title, required this.child});

  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final dsh = DshColors.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 5,
      children: [
        Text(title, style: AppType.eyebrow(color: dsh.textTertiary).copyWith(fontSize: 11, letterSpacing: 0.4)),
        child,
      ],
    );
  }
}

class _KeyValueTable extends StatelessWidget {
  const _KeyValueTable({required this.rows});

  final List<({String label, String value, bool mono})> rows;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dsh = DshColors.of(context);
    final dark = theme.brightness == Brightness.dark;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: scheme.onSurface.withValues(alpha: dark ? 0.05 : 0.035),
        borderRadius: AppShape.radiusSm,
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 5,
          children: [
            for (final row in rows)
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 10,
                children: [
                  SizedBox(
                    width: 68,
                    child: Text(
                      row.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelSmall?.copyWith(color: dsh.textTertiary),
                    ),
                  ),
                  Expanded(
                    child: Text(
                      row.value,
                      maxLines: 4,
                      overflow: TextOverflow.ellipsis,
                      style: row.mono
                          ? AppType.monoSmall(color: scheme.onSurface)
                          : theme.textTheme.bodySmall?.copyWith(color: scheme.onSurface, height: 1.35),
                    ),
                  ),
                ],
              ),
          ],
        ),
      ),
    );
  }
}

List<({String label, String value, bool mono})> _structuredParamRows(BuildContext context, CompanionToolEntry entry) {
  final l10n = context.l10n;
  final rows = <({String label, String value, bool mono})>[];
  void add(String label, String? value, {bool mono = false}) {
    final clean = value?.trim();
    if (clean != null && clean.isNotEmpty) rows.add((label: label, value: clean, mono: mono));
  }

  if (entry.resolvedRoomTitle case final title? when title.isNotEmpty) {
    add(l10n.companionToolFieldRoom, title);
  }

  final args = entry.args;
  if (_str(args, 'member') case final member?) add(l10n.companionToolFieldMember, member);
  if (_str(args, 'device') case final device?) add(l10n.companionToolFieldDevice, device);
  if (_str(args, 'to') case final to?) add(l10n.companionToolFieldMember, to);
  if (_str(args, 'title') case final title? when title != entry.resolvedRoomTitle) {
    add(entry.canonicalName == 'hive_task' ? l10n.companionToolFieldTask : l10n.companionToolFieldRoom, title);
  }

  final members = _extractMemberItems(args['members'] ?? args['agents']);
  if (members.isNotEmpty) {
    add(
      l10n.companionToolFieldMembers,
      [
        for (final m in members)
          [
            m.name,
            if (m.model != null) hiveShortModelLabel(m.model),
            if (m.effort != null) effortLabel(m.effort!),
          ].join(' · '),
      ].join('、'),
    );
  }

  if (args.containsKey('name')) {
    final v = args['name'];
    add(l10n.companionToolFieldMember, _isClearValue(v) ? l10n.companionToolBadgeDefault : '$v');
  }
  if (args.containsKey('model')) {
    final v = args['model'];
    add(l10n.companionToolFieldModel, _isClearValue(v) ? l10n.companionToolBadgeDefault : '$v', mono: !_isClearValue(v));
  }
  if (args.containsKey('effort')) {
    final v = args['effort'];
    add(l10n.companionToolFieldEffort, _isClearValue(v) ? l10n.companionToolBadgeDefault : effortLabel('$v'.trim()));
  }
  if (args.containsKey('cwd') || args.containsKey('folder')) {
    final v = args.containsKey('cwd') ? args['cwd'] : args['folder'];
    add(l10n.companionToolFieldCwd, _isClearValue(v) ? l10n.roomMemberCwdFollowRoom : '$v', mono: !_isClearValue(v));
  }
  if (args.containsKey('mode')) {
    final v = args['mode'];
    add(l10n.companionToolFieldMode, _isClearValue(v) ? l10n.companionToolBadgeDefault : hiveModeLabel(l10n, '$v'));
  }
  if (args['reset'] == true) {
    add(l10n.companionToolFieldReset, l10n.companionToolBadgeResetSession);
  }
  if (_str(args, 'job') ??
          _str(args, 'text') ??
          _str(args, 'content') ??
          _str(args, 'question') ??
          _str(args, 'address') ??
          _str(args, 'query')
      case final text?) {
    add(l10n.companionToolFieldMessage, text);
  }

  return rows;
}

List<({String label, String value, bool mono})> _structuredResultRows(BuildContext context, CompanionToolEntry entry) {
  final l10n = context.l10n;
  final res = entry.resultJson;
  if (res == null) return const [];
  final rows = <({String label, String value, bool mono})>[];
  void add(String label, String? value, {bool mono = false}) {
    final clean = value?.trim();
    if (clean != null && clean.isNotEmpty) rows.add((label: label, value: clean, mono: mono));
  }

  switch (entry.canonicalName) {
    case 'hive_invite':
      final added = _extractMemberItems(res['added']);
      if (added.isNotEmpty) {
        add(l10n.companionToolBadgeJoined, added.map((m) => m.name).join('、'));
      }
    case 'hive_kick':
      final removed = _asMap(res['removed']);
      add(l10n.companionToolBadgeRemoved, _str(removed, 'name'));
    case 'hive_member_config':
      final current = _asMap(res['current']);
      if (current != null) {
        add(l10n.companionToolFieldMember, _str(current, 'name'));
        if (_str(current, 'model') case final model?) add(l10n.companionToolFieldModel, hiveShortModelLabel(model));
        if (_str(current, 'effort') case final effort?) add(l10n.companionToolFieldEffort, effortLabel(effort));
        if (_str(current, 'cwd') case final cwd?) add(l10n.companionToolFieldCwd, cwd, mono: true);
        if (_str(current, 'mode') case final mode?) add(l10n.companionToolFieldMode, hiveModeLabel(l10n, mode));
      }
      if (res['reset'] == true) add(l10n.companionToolFieldReset, l10n.companionToolBadgeResetSession);
    case 'hive_start':
      add(l10n.companionToolFieldDevice, _str(res, 'device'));
      if (_str(res, 'folder') case final folder?) add(l10n.companionToolFieldCwd, folder, mono: true);
      final members = _extractMemberItems(res['members'] ?? res['agents']);
      if (members.isNotEmpty) add(l10n.companionToolFieldMembers, members.map((m) => m.name).join('、'));
    case 'hive_task':
      add(l10n.companionToolFieldTask, _str(res, 'taskTitle'));
      add(l10n.companionToolFieldMember, _str(res, 'to'));
    case 'hive_look':
      if (res['devices'] is List) {
        final deviceNames = [
          for (final d in res['devices']! as List)
            if (d is Map && d['name'] is String) d['name']! as String,
        ];
        if (deviceNames.isNotEmpty) add(l10n.companionToolFieldDevice, deviceNames.join('、'));
      }
      if (res['rooms'] is List) {
        final titles = [
          for (final r in res['rooms']! as List)
            if (r is Map && r['title'] is String) r['title']! as String,
        ];
        if (titles.isNotEmpty) add(l10n.companionToolFieldRoom, titles.take(5).join('、'));
      } else {
        if (_str(res, 'device') case final device?) add(l10n.companionToolFieldDevice, device);
        if (_str(res, 'done') case final done?) add(l10n.companionToolFieldTask, done);
        final members = _extractMemberItems(res['members']);
        if (members.isNotEmpty) add(l10n.companionToolFieldMembers, members.map((m) => m.name).join('、'));
      }
    case 'hive_say':
      add(l10n.companionToolFieldMember, _str(res, 'to'));
    case 'hive_answer':
      add(l10n.companionToolFieldTask, _str(res, 'taskTitle'));
    case 'hive_stop':
      if (res['stopped'] == true) add(l10n.commonStatus, l10n.companionToolBadgeStopped);
    case 'hive_delete':
      if (res['deleted'] == true) add(l10n.commonStatus, l10n.companionToolBadgeDeleted);
    default:
      if (_str(res, 'message') ?? _str(res, 'description') ?? _str(res, 'summary') case final msg?) {
        add(l10n.chatResult, msg);
      }
  }

  final candidates = _extractCandidates(res);
  if (candidates.isNotEmpty) {
    add(l10n.companionToolFieldCandidates, candidates.map((c) => c.name).join('、'));
  }
  return rows;
}

String? _fallbackResultText(CompanionToolEntry entry) {
  final res = entry.resultJson;
  if (res == null) {
    final raw = entry.resultText?.trim();
    return raw != null && raw.isNotEmpty ? raw : null;
  }
  Object? sanitize(Object? value, {bool topLevel = false}) {
    if (value is Map) {
      final out = <String, Object?>{};
      for (final item in value.entries) {
        final key = '${item.key}';
        if (key == 'room') continue;
        if (topLevel && key == 'ok') continue;
        if (entry.isHiveTool && topLevel && const {'title', 'seat', 'toSeat', 'note'}.contains(key)) continue;
        out[key] = sanitize(item.value);
      }
      return out;
    }
    if (value is List) {
      return [for (final item in value) sanitize(item)];
    }
    return value;
  }

  final cleaned = sanitize(res, topLevel: true);
  if (cleaned is Map && cleaned.isEmpty) return null;
  return const JsonEncoder.withIndent('  ').convert(cleaned);
}

typedef _MemberItem = ({String agent, String name, String? model, String? effort, String? cwd, String? mode});

List<_MemberItem> _extractMemberItems(Object? raw) {
  if (raw is! List) return const [];
  final out = <_MemberItem>[];
  for (final item in raw) {
    if (item is String && item.trim().isNotEmpty) {
      final clean = item.trim();
      final agent = clean.split('@').first.toLowerCase();
      out.add((agent: agent, name: clean, model: null, effort: null, cwd: null, mode: null));
    } else if (item is Map) {
      final map = item.map((k, v) => MapEntry('$k', v));
      final agent = _str(map, 'agent') ?? '';
      final name = _str(map, 'name') ?? agent;
      if (name.isEmpty) continue;
      out.add((
        agent: agent,
        name: name,
        model: _str(map, 'model'),
        effort: _str(map, 'effort'),
        cwd: _str(map, 'cwd'),
        mode: _str(map, 'mode'),
      ));
    }
  }
  return out;
}

List<({String agent, String name, String seat})> _extractCandidates(Map<String, Object?>? json) {
  final raw = json?['candidates'];
  if (raw is! List) return const [];
  return [
    for (final item in raw)
      if (item is Map)
        () {
          final map = item.map((k, v) => MapEntry('$k', v));
          return (
            agent: _str(map, 'agent') ?? '',
            name: _str(map, 'name') ?? '',
            seat: _str(map, 'seat') ?? '',
          );
        }(),
  ].where((c) => c.name.isNotEmpty).toList();
}

Map<String, Object?>? _asMap(Object? value) =>
    value is Map ? value.map((k, v) => MapEntry('$k', v)) : null;

String? _str(Map<String, Object?>? map, String key) {
  final value = map?[key];
  return value is String && value.trim().isNotEmpty ? value.trim() : null;
}

bool _isClearValue(Object? value) =>
    value == null || (value is String && (value.trim().isEmpty || value.trim().toLowerCase() == 'default'));
