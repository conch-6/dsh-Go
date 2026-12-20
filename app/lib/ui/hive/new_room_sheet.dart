// 「拉一个群」: what should come of it, how they go about it, who joins (including multiple
// instances of the same backend, from any device), per-member config, and where.

import 'dart:async';

import 'package:dsh_client/dsh_client.dart' show RoomMemberSpec;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../feel/feel.dart';
import '../../l10n/l10n.dart';
import '../../state/agent_backend_state.dart' show agentNewChatCwdProvider;
import '../../state/hive_state.dart';
import '../../state/hosts_state.dart' show activeHostProvider;
import '../../state/settings_state.dart';
import '../chat/model_sheet.dart' show effortLabel;
import '../common/app_sheet.dart';
import '../common/expand_reveal.dart';
import '../common/sheet_title_bar.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';
import '../workspace/workspace_switcher.dart' show showWorkspaceSheet;
import '../workspace/workspaces_page.dart' show WorkspacesPage;
import 'hive_bits.dart';
import 'hive_how.dart';
import 'hive_member_config_sheet.dart';
import 'hive_mode_badge.dart';

/// The room opened, once it is there; null when the person left it.
Future<String?> showNewRoomSheet(BuildContext context) =>
    showAppSheet<String>(context, isScrollControlled: true, builder: (_) => const _NewRoomSheet());

class _NewRoomSheet extends ConsumerStatefulWidget {
  const _NewRoomSheet();

  @override
  ConsumerState<_NewRoomSheet> createState() => _NewRoomSheetState();
}

class _NewRoomSheetState extends ConsumerState<_NewRoomSheet> {
  final _text = TextEditingController();
  int _nextId = 1;

  /// Draft members in the order they were added; null before the first user edit
  /// (defaults to up to 3 agents on the preferred device).
  List<_DraftMember>? _drafts;

  /// Draft member ids that start on the opening prompt at once.
  Set<int> _firstIds = const {};

  bool _each = false, _opening = false;

  String _modeOf(_DraftMember member) {
    if (member.mode case final chosen? when chosen.isNotEmpty) return chosen;
    final saved = member.device.defaultModes[member.agent.id];
    if (saved != null && saved.isNotEmpty) return saved;
    return hiveDefaultModeFor(member.agent.id);
  }

  String _displayName(List<_DraftMember> picked, _DraftMember member) {
    if (member.name case final custom? when custom.trim().isNotEmpty) return custom.trim();
    final base = hiveAgentName(member.agent.id, member.agent.label);
    final sameGroup = [
      for (final each in picked)
        if (_sameBackend(each, member)) each,
    ];
    if (sameGroup.length <= 1) return base;
    final ordinal = sameGroup.indexWhere((each) => each.id == member.id) + 1;
    return '$base #$ordinal';
  }

  String _configSummary(_DraftMember member) {
    final parts = <String>[
      if (member.name != null && member.name!.trim().isNotEmpty) hiveAgentName(member.agent.id, member.agent.label),
      if (member.model != null && member.model!.trim().isNotEmpty) hiveShortModelLabel(member.model),
      if (member.effort != null && member.effort!.trim().isNotEmpty) effortLabel(member.effort!),
      if (member.cwd != null && member.cwd!.trim().isNotEmpty) hiveFolderTail(member.cwd!),
    ];
    return parts.join(' · ');
  }

  bool _sameBackend(_DraftMember a, _DraftMember b) =>
      a.device.host == b.device.host && a.agent.id == b.agent.id;

  List<_DraftMember> _materialize(List<_DraftMember> current) {
    if (_drafts != null) return List.of(current);
    final seeded = <_DraftMember>[];
    final remappedFirst = <int>{};
    for (final member in current) {
      final id = _nextId++;
      if (_firstIds.contains(member.id)) remappedFirst.add(id);
      seeded.add(member.copyWith(id: id));
    }
    _firstIds = remappedFirst;
    return seeded;
  }

  Future<void> _pickMode(List<_DraftMember> current, _DraftMember member) async {
    final chosen = await showHiveSeatModeSheet(
      context,
      agentId: member.agent.id,
      name: _displayName(current, member),
      currentMode: _modeOf(member),
    );
    if (chosen == null || !mounted) return;
    setState(() {
      final list = _materialize(current);
      final idx = list.indexWhere((each) => each.id == member.id || (member.id < 0 && _sameBackend(each, member)));
      if (idx >= 0) list[idx] = list[idx].copyWith(mode: chosen);
      _drafts = list;
    });
  }

  Future<void> _editMember(List<_DraftMember> current, List<HiveSource> devices, bool across, _DraftMember member) async {
    final result = await showDraftHiveMemberSheet(
      context,
      devices: devices,
      across: across,
      initial: HiveMemberDraft(
        device: member.device,
        agentId: member.agent.id,
        agentLabel: hiveAgentName(member.agent.id, member.agent.label),
        name: member.name,
        model: member.model,
        effort: member.effort,
        cwd: member.cwd,
        mode: _modeOf(member),
      ),
      defaultCwd: ref.read(agentNewChatCwdProvider),
      canRemove: current.length > 1,
    );
    if (result == null || !mounted) return;
    setState(() {
      final updated = _materialize(current);
      final pos = updated.indexWhere((each) => each.id == member.id || (member.id < 0 && _sameBackend(each, member)));
      if (pos < 0) return;
      final targetId = updated[pos].id;
      switch (result) {
        case HiveDraftMemberSaved(:final draft):
          updated[pos] = updated[pos].copyWith(
            name: draft.name,
            clearName: draft.name == null,
            model: draft.model,
            clearModel: draft.model == null,
            effort: draft.effort,
            clearEffort: draft.effort == null,
            cwd: draft.cwd,
            clearCwd: draft.cwd == null,
            mode: draft.mode,
          );
        case HiveDraftMemberRemoved():
          updated.removeAt(pos);
          _firstIds = {for (final id in _firstIds) if (id != targetId) id};
      }
      _drafts = updated;
    });
  }

  Future<void> _addMemberViaSheet(List<_DraftMember> current, List<HiveSource> devices, bool across) async {
    if (current.length >= hiveMaxRoomSeats) return;
    final counts = <String, int>{};
    for (final member in current) {
      final key = '${member.device.view.id}/${member.agent.id}';
      counts[key] = (counts[key] ?? 0) + 1;
    }
    final result = await showDraftHiveMemberSheet(
      context,
      devices: devices,
      across: across,
      lockedDevice: !across && current.isNotEmpty ? current.first.device : null,
      defaultCwd: ref.read(agentNewChatCwdProvider),
      existingCounts: counts,
    );
    if (result is! HiveDraftMemberSaved || !mounted) return;
    final draft = result.draft;
    final agent = draft.device.view.agents.where((a) => a.id == draft.agentId).firstOrNull ??
        (id: draft.agentId, label: draft.agentLabel);
    setState(() {
      final list = _materialize(current);
      if (!across) {
        list.removeWhere((each) => each.device.host != draft.device.host);
      }
      list.add(
        _DraftMember(
          id: _nextId++,
          device: draft.device,
          agent: agent,
          name: draft.name,
          model: draft.model,
          effort: draft.effort,
          cwd: draft.cwd,
          mode: draft.mode,
        ),
      );
      _drafts = list;
    });
  }

  void _duplicateMember(List<_DraftMember> current, _DraftMember member) {
    if (current.length >= hiveMaxRoomSeats) return;
    Feel.tick();
    setState(() {
      final list = _materialize(current);
      list.add(
        _DraftMember(
          id: _nextId++,
          device: member.device,
          agent: member.agent,
          model: member.model,
          effort: member.effort,
          cwd: member.cwd,
          mode: member.mode,
        ),
      );
      _drafts = list;
    });
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  /// The room lives on the device of the first member; others on different devices are named with theirs.
  Future<void> _start(List<_DraftMember> picked, List<_DraftMember> starters) async {
    if (_opening) return;
    Feel.press();
    setState(() => _opening = true);
    final navigator = Navigator.of(context), cwd = ref.read(agentNewChatCwdProvider);
    final home = picked.first.device, active = ref.read(activeHostProvider);
    final hostId = home.direct ? home.view.id : home.watch!.view.id;
    final far = [for (final member in picked) member.device].where((device) => device != home && device.host == active);
    final starterIds = {for (final member in starters) member.id};
    String specOf(_DraftMember member) => (hostId.isEmpty ? member.device == home : member.device.view.id == hostId)
        ? member.agent.id
        : '${member.agent.id}@${member.device.view.id}';
    final memberSpecs = [
      for (final member in picked)
        RoomMemberSpec(
          agent: specOf(member),
          name: member.name,
          cwd: member.cwd,
          mode: _modeOf(member),
          model: member.model,
          effort: member.effort,
          first: !_each && starterIds.contains(member.id),
        ),
    ];
    String? room;
    await hiveTry(context, () async {
      room = await openHiveRoom(
        home,
        text: _text.text.trim(),
        members: memberSpecs,
        cwd: cwd,
        folders: {if (cwd != null && cwd.isNotEmpty && far.isNotEmpty) far.first.view.id: cwd},
        each: _each,
      );
    });
    if (!mounted) return;
    if (room == null) return setState(() => _opening = false);
    navigator.pop(room);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n, theme = Theme.of(context), scheme = theme.colorScheme;
    final dsh = DshColors.of(context);
    final devices = [
      for (final device in ref.watch(hiveSourcesProvider))
        if (device.watch != null && device.view.agents.isNotEmpty) device,
    ];
    final across = ref.watch(settingsProvider.select((settings) => settings.hiveAcross));
    final all = [
      for (final device in devices)
        for (final agent in device.view.agents) (device: device, agent: agent),
    ];
    bool samePick(_Pick a, _Pick b) => a.device.host == b.device.host && a.agent.id == b.agent.id;
    // Where most can join, unless the person says otherwise.
    final preferred = devices.isEmpty
        ? null
        : devices.reduce((a, b) => b.view.agents.length >= a.view.agents.length ? b : a);
    final rawPicked = _drafts ??
        [
          if (preferred != null)
            for (final (i, pick) in all.where((p) => p.device == preferred).take(3).indexed)
              _DraftMember(id: -(i + 1), device: pick.device, agent: pick.agent),
        ];
    final picked = <_DraftMember>[
      for (final member in rawPicked)
        if (all.where((each) => samePick(each, (device: member.device, agent: member.agent))).firstOrNull
            case final live?)
          member.copyWith(device: live.device, agent: live.agent),
    ];

    int countOf(_Pick pick) =>
        picked.where((each) => each.device.host == pick.device.host && each.agent.id == pick.agent.id).length;

    void toggle(_Pick pick) => setState(() {
      final list = _materialize(picked);
      final on = list.any((each) => each.device.host == pick.device.host && each.agent.id == pick.agent.id);
      if (on) {
        final removedIds = {
          for (final each in list)
            if (each.device.host == pick.device.host && each.agent.id == pick.agent.id) each.id,
        };
        list.removeWhere((each) => removedIds.contains(each.id));
        _firstIds = {for (final id in _firstIds) if (!removedIds.contains(id)) id};
      } else {
        if (!across) {
          final kept = list.where((each) => each.device.host == pick.device.host).toList();
          list
            ..clear()
            ..addAll(kept);
          final keptIds = {for (final each in list) each.id};
          _firstIds = {for (final id in _firstIds) if (keptIds.contains(id)) id};
        }
        if (list.length < hiveMaxRoomSeats) {
          list.add(_DraftMember(id: _nextId++, device: pick.device, agent: pick.agent));
        }
      }
      _drafts = list;
    });

    final cwd = ref.watch(agentNewChatCwdProvider), spread = {for (final member in picked) member.device.host}.length > 1;
    final head = theme.textTheme.labelLarge?.copyWith(color: scheme.onSurfaceVariant);
    final quiet = theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant);
    Widget part(String title, Widget child, {Widget? trailing}) => Padding(
      padding: const EdgeInsets.fromLTRB(SheetTitleBar.inset + 4, 16, SheetTitleBar.inset + 4, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 8,
        children: [
          Row(
            children: [
              Expanded(child: Text(title, style: head)),
              ?trailing,
            ],
          ),
          child,
        ],
      ),
    );

    final chosen = [
      for (final member in picked)
        if (_firstIds.contains(member.id)) member,
    ];
    final starters = chosen.isEmpty ? picked.take(1).toList() : chosen;
    final first = picked.isEmpty ? '' : _displayName(picked, _each ? picked.first : starters.first);
    final along = starters
        .skip(1)
        .map((member) => _displayName(picked, member))
        .join(l10n.localeName.startsWith('zh') ? '、' : ', ');

    // Keep first-instance mode badge keys stable for single-instance lookups while uniquely keying duplicates.
    final seenModeKeys = <String>{};

    return SafeArea(
      top: false,
      child: Padding(
        padding: EdgeInsets.only(bottom: 14 + MediaQuery.viewInsetsOf(context).bottom),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SheetTitleBar(l10n.hiveNewRoom),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: SheetTitleBar.inset),
                child: HivePane(
                  child: TextField(
                    controller: _text,
                    autofocus: true,
                    minLines: 3,
                    maxLines: 8,
                    onChanged: (_) => setState(() {}),
                    style: theme.textTheme.bodyLarge,
                    decoration: InputDecoration(
                      hintText: l10n.hiveNewRoomHint,
                      hintStyle: theme.textTheme.bodyLarge?.copyWith(color: dsh.textTertiary),
                      contentPadding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
                      filled: false,
                      border: InputBorder.none,
                      enabledBorder: InputBorder.none,
                      focusedBorder: InputBorder.none,
                    ),
                  ),
                ),
              ),
              part(
                l10n.hiveHow,
                Row(
                  spacing: 10,
                  children: [
                    for (final each in [false, true])
                      Expanded(
                        child: HiveHow(each: each, on: _each == each, onTap: () => setState(() => _each = each)),
                      ),
                  ],
                ),
              ),
              part(
                l10n.hiveNewRoomWho,
                Column(
                  key: const ValueKey('new-room-who'),
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 8,
                  children: [
                    for (final device in devices) ...[
                      if (devices.length > 1)
                        Row(
                          spacing: 6,
                          children: [
                            Icon(device.mobile ? AppIcons.thisPhone : AppIcons.computer, size: 14, color: quiet?.color),
                            Flexible(
                              child: Text(device.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: quiet),
                            ),
                          ],
                        ),
                      Padding(
                        padding: EdgeInsets.only(bottom: device == devices.last ? 0 : 4),
                        child: Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            for (final pick in all.where((each) => each.device == device))
                              () {
                                final count = countOf(pick);
                                final baseName = hiveAgentName(pick.agent.id, pick.agent.label);
                                return HiveKey(
                                  label: count > 1 ? '$baseName ×$count' : baseName,
                                  leading: HiveMark(pick.agent.id, name: pick.agent.label),
                                  on: count > 0,
                                  height: 36,
                                  onTap: () => toggle(pick),
                                );
                              }(),
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              // Per-member setup: each instance has independent name, model, effort, cwd, and permission mode.
              if (picked.isNotEmpty)
                part(
                  l10n.hiveNewRoomMembers,
                  HivePane(
                    key: const ValueKey('new-room-modes'),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          for (final (index, member) in picked.indexed) ...[
                            if (index > 0)
                              Divider(
                                height: 1,
                                thickness: 0.5,
                                indent: 12,
                                endIndent: 12,
                                color: dsh.textTertiary.withValues(alpha: 0.2),
                              ),
                            () {
                              final label = _displayName(picked, member);
                              final summary = _configSummary(member);
                              final baseKey = '${member.device.view.id}/${member.agent.id}';
                              final badgeKey = seenModeKeys.add(baseKey)
                                  ? 'new-room-mode-$baseKey'
                                  : 'new-room-mode-$baseKey#${member.id}';
                              final baseAgent = hiveAgentName(member.agent.id, member.agent.label);
                              return InkWell(
                                key: ValueKey('new-room-member-${member.id}'),
                                onTap: () => unawaited(_editMember(picked, devices, across, member)),
                                child: Padding(
                                  padding: const EdgeInsets.fromLTRB(12, 8, 6, 8),
                                  child: Row(
                                    spacing: 8,
                                    children: [
                                      HiveMark(member.agent.id, name: member.agent.label, size: 22),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment: CrossAxisAlignment.start,
                                          spacing: 2,
                                          children: [
                                            Text.rich(
                                              TextSpan(
                                                children: [
                                                  TextSpan(
                                                    text: label,
                                                    style: theme.textTheme.bodyMedium?.copyWith(
                                                      fontWeight: FontWeight.w500,
                                                    ),
                                                  ),
                                                  if (spread)
                                                    TextSpan(
                                                      text: ' · ${member.device.name}',
                                                      style: quiet,
                                                    ),
                                                ],
                                              ),
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                            ),
                                            Text(
                                              summary.isNotEmpty ? summary : l10n.hiveNewRoomTapToConfigure,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: theme.textTheme.labelSmall?.copyWith(
                                                color: summary.isNotEmpty ? scheme.onSurfaceVariant : dsh.textTertiary,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                      HiveModeBadge(
                                        key: ValueKey(badgeKey),
                                        mode: _modeOf(member),
                                        memberName: label,
                                        onTap: () => unawaited(_pickMode(picked, member)),
                                      ),
                                      if (picked.length < hiveMaxRoomSeats)
                                        IconButton(
                                          key: ValueKey('new-room-add-another-${member.id}'),
                                          tooltip: l10n.hiveNewRoomAddAnother(baseAgent),
                                          iconSize: 15,
                                          visualDensity: VisualDensity.compact,
                                          constraints: const BoxConstraints.tightFor(width: 28, height: 28),
                                          padding: EdgeInsets.zero,
                                          color: scheme.onSurfaceVariant,
                                          onPressed: () => _duplicateMember(picked, member),
                                          icon: const Icon(AppIcons.add),
                                        ),
                                    ],
                                  ),
                                ),
                              );
                            }(),
                          ],
                        ],
                      ),
                    ),
                  ),
                  trailing: devices.isNotEmpty
                      ? picked.length < hiveMaxRoomSeats
                            ? TextButton.icon(
                                key: const ValueKey('new-room-add-member'),
                                style: TextButton.styleFrom(
                                  visualDensity: VisualDensity.compact,
                                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                                  minimumSize: const Size(0, 28),
                                  textStyle: theme.textTheme.labelMedium?.copyWith(fontWeight: FontWeight.w600),
                                ),
                                onPressed: () => unawaited(_addMemberViaSheet(picked, devices, across)),
                                icon: const Icon(AppIcons.addMember, size: 14),
                                label: Text(l10n.roomAddMember),
                              )
                            : Text(
                                l10n.hiveRoomSeatLimitReached(hiveMaxRoomSeats),
                                key: const ValueKey('new-room-seat-limit'),
                                style: theme.textTheme.labelSmall?.copyWith(color: dsh.textTertiary),
                              )
                      : null,
                ),
              // Who starts on it, when there is somebody to leave out.
              ExpandReveal(
                open: !_each && picked.length > 1,
                child: part(
                  l10n.hiveNewRoomFirst,
                  Wrap(
                    key: const ValueKey('new-room-first'),
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final member in picked)
                        HiveKey(
                          label: _displayName(picked, member),
                          leading: HiveMark(member.agent.id, name: member.agent.label),
                          on: starters.any((each) => each.id == member.id),
                          height: 36,
                          onTap: () => setState(() {
                            final currentIds = {for (final each in starters) each.id};
                            final on = currentIds.contains(member.id);
                            // Somebody has to start.
                            if (on && currentIds.length == 1) return;
                            if (on) {
                              currentIds.remove(member.id);
                            } else {
                              currentIds.add(member.id);
                            }
                            _firstIds = currentIds;
                          }),
                        ),
                    ],
                  ),
                ),
              ),
              part(
                l10n.hiveNewRoomWhere,
                Wrap(
                  spacing: 10,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    HiveKey(
                      label: cwd == null || cwd.isEmpty ? l10n.hiveNewRoomHome : hiveFolderTail(cwd),
                      leading: const Icon(AppIcons.folder, size: 17),
                      height: 36,
                      onTap: () => showWorkspaceSheet(
                        context,
                        onManage: () =>
                            Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const WorkspacesPage())),
                      ),
                    ),
                    if (spread) Text(l10n.hiveNewRoomElsewhere, style: quiet),
                  ],
                ),
              ),
              const SizedBox(height: 18),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: SheetTitleBar.inset),
                child: FilledButton(
                  onPressed: _text.text.trim().isEmpty || picked.isEmpty || _opening
                      ? null
                      : () => unawaited(_start(picked, starters)),
                  child: Text(l10n.hiveNewRoomStart),
                ),
              ),
              if (picked.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(24, 10, 24, 0),
                  child: AnimatedSwitcher(
                    duration: AppMotion.of(context, AppMotion.quick),
                    child: Text(
                      _each
                          ? l10n.hiveNewRoomEach(first)
                          : along.isEmpty
                          ? l10n.hiveNewRoomSplit(first)
                          : l10n.hiveNewRoomSplitWith(first, along),
                      key: ValueKey((_each, first, along)),
                      textAlign: TextAlign.center,
                      style: quiet,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// An agent and the device it is on.
typedef _Pick = ({HiveSource device, ({String id, String label}) agent});

@immutable
class _DraftMember {
  const _DraftMember({
    required this.id,
    required this.device,
    required this.agent,
    this.name,
    this.model,
    this.effort,
    this.cwd,
    this.mode,
  });

  final int id;
  final HiveSource device;
  final ({String id, String label}) agent;
  final String? name;
  final String? model;
  final String? effort;
  final String? cwd;
  final String? mode;

  _DraftMember copyWith({
    int? id,
    HiveSource? device,
    ({String id, String label})? agent,
    String? name,
    bool clearName = false,
    String? model,
    bool clearModel = false,
    String? effort,
    bool clearEffort = false,
    String? cwd,
    bool clearCwd = false,
    String? mode,
  }) => _DraftMember(
    id: id ?? this.id,
    device: device ?? this.device,
    agent: agent ?? this.agent,
    name: clearName ? null : (name ?? this.name),
    model: clearModel ? null : (model ?? this.model),
    effort: clearEffort ? null : (effort ?? this.effort),
    cwd: clearCwd ? null : (cwd ?? this.cwd),
    mode: mode ?? this.mode,
  );
}
