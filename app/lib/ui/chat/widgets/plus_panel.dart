// The composer's ＋ dropdown: anchored above the ＋ key, compact rows for the
// attachment sources (相册 · 拍照 · 文件, and 生成 where the host can generate),
// then what applies to this conversation (本对话: permissions and plan mode)
// and, while phone control is on, how it confirms.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../desktop/platform.dart';
import '../../../feel/feel.dart';
import '../../../l10n/l10n.dart';
import '../../../plugins/native/native_model.dart';
import '../../../plugins/native/native_state.dart';
import '../../../runtime/runtime_state.dart';
import '../../../state/agents_state.dart' show setTeamMode, subagentParentProvider, teamProvider;
import '../../../state/android_features.dart';
import '../../../state/chat_state.dart';
import '../../../state/connection_state.dart';
import '../../../state/engine_settings_state.dart' show FieldRef, engineSettingsProvider;
import '../../../state/features_state.dart';
import '../../../state/hosts_state.dart';
import '../../../state/new_chat_modes.dart';
import '../../../state/phone_state.dart';
import '../../../state/session_detail_state.dart' show sessionPanelsProvider;
import '../../../state/session_modes.dart';
import '../../../state/settings_state.dart';
import '../../../state/system_actions_state.dart';
import '../../common/anchor_dropdown.dart';
import '../../common/app_sheet.dart';
import '../../common/brief_notice.dart';
import '../../common/list_page_row.dart';
import '../../common/risk_notice.dart';
import '../../common/sheet_navigator.dart';
import '../../common/sheet_title_bar.dart';
import '../../features/feature_format.dart';
import '../../features/permission_page.dart' show confirmPermission, writePermissionDefault;
import '../../phone/phone_control_screen.dart' show PhoneConfirmModeText;
import '../../phone/system_actions_page.dart';
import '../../theme/app_icons.dart';
import '../../theme/theme.dart';
import '../new_chat_options.dart' show effectiveNewChatPermission;
import '../usage_sheet.dart' show formatPercent;

/// Where a picked attachment comes from.
enum AttachSource { gallery, camera, files }

/// What the ＋ panel was closed with.
sealed class PlusChoice {
  const PlusChoice();
}

/// A tile that picks an attachment.
final class AttachChoice extends PlusChoice {
  const AttachChoice(this.source);
  final AttachSource source;
}

/// 「生成」: into generation mode.
final class GenerateChoice extends PlusChoice {
  const GenerateChoice();
}

/// 「语音通话」: a call with this conversation (speech/call/).
final class CallChoice extends PlusChoice {
  const CallChoice();
}

/// 「上下文」: what fills this conversation's context.
final class ContextChoice extends PlusChoice {
  const ContextChoice();
}

/// A plugin's tool: the caller runs it, in front of the composer.
final class NativeToolChoice extends PlusChoice {
  const NativeToolChoice(this.action);
  final NativeAction action;
}

/// How much of the conversation's context window is used.
typedef ContextUse = ({double? fraction, int? used, int? window});

/// The ＋ dropdown. [anchorContext] is the ＋ key's own context (defaults to
/// [context]). [files] false (DSH Remote stages no files) leaves 文件 out;
/// [generate] adds 生成; [call] adds 语音通话; [sessionId] adds 本对话 (a new
/// chat uses [newChat] to stage the switches without creating a session), and
/// [contextUse] how full its context is. [dsh] false leaves out DSH-only phone control
/// and system actions while still surfacing plugin `composer.tools` matching
/// [backend] when a host bridge is available.
Future<PlusChoice?> showPlusPanel(
  BuildContext context, {
  BuildContext? anchorContext,
  bool files = true,
  bool generate = false,
  bool call = false,
  String? sessionId,
  bool newChat = false,
  ContextUse contextUse = (fraction: null, used: null, window: null),
  bool dsh = true,
  String backend = 'dsh',
}) {
  return showAnchorDropdown<PlusChoice>(
    anchorContext ?? context,
    width: 264,
    maxHeight: 430,
    builder: (_) => SingleChildScrollView(
      child: SheetNavigator(
        root: (_) => _PlusRoot(
          files: files,
          generate: generate,
          call: call,
          sessionId: sessionId,
          newChat: newChat,
          contextUse: contextUse,
          dsh: dsh,
          backend: backend,
        ),
      ),
    ),
  );
}

/// 本对话的权限 on its own (the permission pill above the composer).
Future<void> showPermissionSheet(BuildContext context, String sessionId) {
  return showAppSheet<void>(
    context,
    isScrollControlled: true,
    builder: (sheet) => SafeArea(
      top: false,
      child: SingleChildScrollView(
        child: SheetNavigator(root: (_) => SessionPermissionPage(sessionId: sessionId)),
      ),
    ),
  );
}

class _PlusRoot extends ConsumerWidget {
  const _PlusRoot({
    required this.files,
    required this.generate,
    required this.call,
    required this.sessionId,
    required this.newChat,
    required this.contextUse,
    this.dsh = true,
    this.backend = 'dsh',
  });

  final bool files;
  final bool generate;
  final bool call;
  final String? sessionId;
  final bool newChat;
  final ContextUse contextUse;
  final bool dsh;
  final String backend;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final sessionId = this.sessionId;
    final phoneOn = dsh && ref.watch(phoneProvider.select((s) => s.status.enabled));
    final tiles = [
      (AttachChoice(AttachSource.gallery), AppIcons.gallery, l10n.chatGallery, 0),
      if (!isDesktop) (AttachChoice(AttachSource.camera), AppIcons.camera, l10n.chatTakePhoto, 2),
      if (files) (AttachChoice(AttachSource.files), AppIcons.files, l10n.chatFile, 4),
      if (generate) (const GenerateChoice(), AppIcons.generateMedia, l10n.mediaGenerateTile, 6),
      if (call) (const CallChoice(), AppIcons.call, l10n.speechCallTile, 1),
    ];
    final hasThisChat = sessionId != null || contextUse.fraction != null;
    final showSystemActions =
        dsh && ref.watch(operatingSystemProvider) == 'ohos' && ref.watch(systemActionsProvider.select((s) => s.enabled));
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (choice, icon, label, tint) in tiles)
            PlusTile(
              icon: icon,
              label: label,
              tint: tint,
              onTap: () => Navigator.of(context, rootNavigator: true).pop(choice),
            ),
          _PluginTools(dsh: dsh, backend: backend),
          if (hasThisChat) ...[
            const DropdownDivider(),
            _ThisChatCard(sessionId: sessionId, contextUse: contextUse),
          ] else if (dsh && newChat) ...[
            const DropdownDivider(),
            DropdownGroupLabel(l10n.nearbyThisChat),
            const _NewChatSwitches(),
          ],
          if (phoneOn) ...[
            const DropdownDivider(),
            const _PhoneCard(),
          ],
          if (showSystemActions) ...[
            const DropdownDivider(),
            const _SystemActionsCard(),
          ],
        ],
      ),
    );
  }
}

/// Plugins' tools as extra dropdown rows; nothing without any.
class _PluginTools extends ConsumerWidget {
  const _PluginTools({required this.dsh, required this.backend});

  final bool dsh;
  final String backend;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Pure agent-host without a host bridge degrades silently without cold-booting DSH.
    if (!dsh && ref.watch(nativeBridgeProvider) == null) return const SizedBox.shrink();
    final tools = ref.watch(nativeComposerToolsForBackendProvider(backend));
    if (tools.isEmpty) return const SizedBox.shrink();
    return Padding(
      key: const ValueKey('plus-plugin-tools'),
      padding: const EdgeInsets.only(top: 4),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final tool in tools)
            PlusTile(
              key: ValueKey('plus-tool|${tool.package}|${tool.id}'),
              icon: tool.icon ?? AppIcons.plugin,
              label: tool.label,
              tint: 1,
              onTap: () => Navigator.of(context, rootNavigator: true).pop(NativeToolChoice(tool)),
            ),
        ],
      ),
    );
  }
}

/// One compact attachment row: icon and name, the whole row the tap target.
class PlusTile extends StatelessWidget {
  const PlusTile({super.key, required this.icon, required this.label, required this.tint, required this.onTap});

  final IconData icon;
  final String label;
  final int tint;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: label,
      onTap: onTap,
      excludeSemantics: true,
      child: DropdownRow(
        icon: icon,
        title: label,
        onTap: onTap,
      ),
    );
  }
}

/// 本对话: how full the context is, and for a DSH session permissions and plan
/// mode, as compact rows without a nested card.
class _ThisChatCard extends ConsumerWidget {
  const _ThisChatCard({required this.sessionId, required this.contextUse});

  final String? sessionId;
  final ContextUse contextUse;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final sessionId = this.sessionId;
    final preset = sessionId == null ? null : ref.watch(sessionModesProvider(sessionId).select((m) => m.preset));
    final host = ref.watch(activeHostProvider);
    final owed = sessionId == null ? null : ref.watch(owedSetupsProvider.select((s) => s[OwedSetups.key(host, sessionId)]));
    // A rejected first-send pick can be withdrawn here even when an old
    // Host has no corresponding switch. Never present it as confirmed.
    final pending = '${l10n.shellPending} · ${l10n.plugslotsTapToCancel}';
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DropdownGroupLabel(l10n.nearbyThisChat),
        if (contextUse.fraction case final fraction?)
          DropdownRow(
            key: const ValueKey('plus-context'),
            icon: AppIcons.chart,
            title: l10n.hubTabContext,
            meta: formatPercent(fraction),
            chevron: true,
            onTap: () => Navigator.of(context, rootNavigator: true).pop(const ContextChoice()),
          ),
        if (sessionId != null) ...[
          DropdownRow(
            icon: AppIcons.permissions,
            title: l10n.featuresPermissions,
            meta: switch (preset) {
              final preset? => permissionName(preset),
              null => null,
            },
            chevron: true,
            onTap: () => SheetNavigator.of(context).push((_) => SessionPermissionPage(sessionId: sessionId)),
          ),
          if (owed?.plan == true)
            _modeSwitch(
              key: const ValueKey('plus-plan'),
              title: l10n.hubSessionPlanMode,
              subtitle: pending,
              value: true,
              onChanged: (_) => ref.read(owedSetupsProvider.notifier).settled(host, sessionId, plan: true),
            )
          else
            PlanModeRow(key: ValueKey('plan:$sessionId'), sessionId: sessionId, compact: true),
          if (owed?.team case final team?)
            _modeSwitch(
              key: const ValueKey('plus-team'),
              title: l10n.botsTeamwork,
              subtitle: pending,
              value: team,
              onChanged: (_) => ref.read(owedSetupsProvider.notifier).settled(host, sessionId, team: team),
            )
          else if (ref.watch(subagentParentProvider(sessionId)) == null)
            _TeamModeRow(key: ValueKey(sessionId), sessionId: sessionId),
        ],
      ],
    );
  }
}

Widget _modeSwitch({
  required Key key,
  required String title,
  String? subtitle,
  required bool value,
  required ValueChanged<bool>? onChanged,
  IconData? icon,
}) => MergeSemantics(
  child: DropdownRow(
    key: key,
    icon: icon,
    title: title,
    subtitle: subtitle,
    onTap: onChanged == null ? null : () => onChanged(!value),
    trailing: SizedBox(
      width: 44,
      height: 26,
      child: FittedBox(child: Switch.adaptive(value: value, onChanged: onChanged)),
    ),
  ),
);

class _NewChatSwitches extends ConsumerWidget {
  const _NewChatSwitches();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final modes = ref.watch(pendingNewChatModesProvider);
    final teamDefault = ref.watch(engineSettingsProvider.select(
      (s) => s.value?.valueOf(const FieldRef('agent-team', ['defaultEnabled'])) == true,
    ));
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _modeSwitch(
          key: const ValueKey('plus-plan'),
          title: context.l10n.hubSessionPlanMode,
          value: modes.plan,
          onChanged: (next) {
            Feel.toggle(next);
            ref.read(pendingNewChatModesProvider.notifier).selectPlan(next);
          },
        ),
        _modeSwitch(
          key: const ValueKey('plus-team'),
          title: context.l10n.botsTeamwork,
          value: modes.team ?? teamDefault,
          onChanged: (next) {
            Feel.toggle(next);
            ref.read(pendingNewChatModesProvider.notifier).selectTeam(next);
          },
        ),
      ],
    );
  }
}

/// 计划模式 as a switch row: [sessionId]'s, switched with `/plan`. The ＋ panel and
/// the side panel's 信息 both show it.
class PlanModeRow extends ConsumerStatefulWidget {
  const PlanModeRow({super.key, required this.sessionId, this.icon, this.compact = false});

  final String sessionId;
  final IconData? icon;
  final bool compact;

  @override
  ConsumerState<PlanModeRow> createState() => _PlanModeRowState();
}

class _PlanModeRowState extends ConsumerState<PlanModeRow> {
  /// Asked for and not yet in the log (a switch mid-turn lands at the next
  /// step); null follows the log.
  bool? _plan;
  bool _busy = false;

  Future<void> _togglePlan(bool next) async {
    if (_busy) return;
    Feel.toggle(next);
    setState(() {
      _busy = true;
      _plan = next;
    });
    final ok = await ref.read(chatProvider(widget.sessionId).notifier).runCommand(next ? '/plan' : '/plan off');
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (!ok) _plan = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final logged = ref.watch(sessionPanelsProvider(widget.sessionId).select((s) => s.selectedPlan)) ??
        ref.watch<bool>(sessionModesProvider(widget.sessionId).select((m) => m.plan));
    if (_plan == logged) _plan = null;
    final plan = _plan ?? logged;
    if (widget.compact) {
      return _modeSwitch(
        key: const ValueKey('plus-plan'),
        icon: widget.icon,
        title: context.l10n.hubSessionPlanMode,
        value: plan,
        onChanged: _busy ? null : _togglePlan,
      );
    }
    return MergeSemantics(
      child: ListPageRow(
        icon: widget.icon,
        title: context.l10n.hubSessionPlanMode,
        onTap: _busy ? null : () => unawaited(_togglePlan(!plan)),
        trailing: Switch.adaptive(value: plan, onChanged: _busy ? null : (v) => unawaited(_togglePlan(v))),
      ),
    );
  }
}

/// Only a root with an explicit Team mode projection supports this switch.
class _TeamModeRow extends ConsumerStatefulWidget {
  const _TeamModeRow({super.key, required this.sessionId});
  final String sessionId;

  @override
  ConsumerState<_TeamModeRow> createState() => _TeamModeRowState();
}

class _TeamModeRowState extends ConsumerState<_TeamModeRow> {
  bool _busy = false;

  Future<void> _toggle(bool next) async {
    final id = widget.sessionId;
    final client = ref.read(activeConnectionProvider).value?.client;
    if (_busy || client == null) return;
    final l10n = context.l10n;
    final messenger = ScaffoldMessenger.maybeOf(context);
    bool current() => mounted && identical(client, ref.read(activeConnectionProvider).value?.client);
    Feel.toggle(next);
    setState(() => _busy = true);
    try {
      final ok = await setTeamMode(client, id, enabled: next);
      if (!current()) return;
      if (!ok) {
        messenger?.showBriefNotice(l10n.botsTeamModeUnsupported);
        return;
      }
      await ref.read(teamProvider(id).notifier).refresh();
    } catch (_) {
      if (current()) messenger?.showBriefNotice(l10n.botsTeamModeFailed);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final enabled = ref.watch(teamProvider(widget.sessionId)).value?.enabled;
    if (enabled == null) return const SizedBox.shrink();
    return _modeSwitch(
      key: const ValueKey('plus-team'),
      title: context.l10n.botsTeamwork,
      value: enabled,
      onChanged: _busy ? null : _toggle,
    );
  }
}

/// 手机操控: how phone actions are confirmed.
class _PhoneCard extends ConsumerWidget {
  const _PhoneCard();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final mode = ref.watch(phoneProvider.select((s) => s.policies?.confirmMode));
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DropdownGroupLabel(l10n.phoneControlTitle),
        DropdownRow(
          title: l10n.phoneConfirmTitle,
          meta: mode?.label,
          chevron: true,
          onTap: mode == null ? null : () => SheetNavigator.of(context).push((_) => const _ConfirmModePage()),
        ),
      ],
    );
  }
}

/// 系统操作: confirmed the way the chat's permissions say, so there is no mode to
/// pick here; the row opens its page.
class _SystemActionsCard extends StatelessWidget {
  const _SystemActionsCard();

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DropdownGroupLabel(l10n.systemActionsTitle),
        DropdownRow(
          title: l10n.systemActionsConfirmTitle,
          meta: l10n.systemActionsConfirmValue,
          chevron: true,
          onTap: () {
            final navigator = Navigator.of(context, rootNavigator: true);
            navigator.pop();
            navigator.push(MaterialPageRoute<void>(builder: (_) => const SystemActionsPage()));
          },
        ),
      ],
    );
  }
}

/// 本对话的权限: the four presets, then what new conversations start with.
class SessionPermissionPage extends ConsumerStatefulWidget {
  const SessionPermissionPage({super.key, required this.sessionId});

  final String sessionId;

  @override
  ConsumerState<SessionPermissionPage> createState() => _SessionPermissionPageState();
}

class _SessionPermissionPageState extends ConsumerState<SessionPermissionPage> {
  /// Picked here and not yet in the log.
  String? _picked;
  bool _busy = false;

  void _toast(String text) => ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(text)));

  Future<void> _pick(String value, String? current) async {
    final host = ref.read(activeHostProvider);
    final id = widget.sessionId;
    final setups = ref.read(owedSetupsProvider.notifier);
    if (_busy || (value == current && setups.of(host, id)?.permission == null)) return;
    if (!await confirmPermission(context, value) || !mounted || ref.read(activeHostProvider) != host) return;
    setState(() {
      _busy = true;
      _picked = value;
    });
    final ok = await ref.read(chatProvider(id).notifier).runCommand('/permission $value');
    if (ok) await setups.permissionChanged(host, id, value);
    if (!mounted) return;
    ref.invalidate(permissionStateProvider(id));
    setState(() {
      _busy = false;
      if (!ok) _picked = null;
    });
    if (!ok) _toast(context.l10n.featuresSwitchFailed);
  }

  Future<void> _makeDefault(String value, int revision) async {
    final owner = ref.read(activeHostProvider);
    final client = ref.read(activeConnectionProvider).value?.client;
    if (client == null || _busy) return;
    if (!await confirmPermission(context, value) || !mounted || ref.read(activeHostProvider) != owner) return;
    setState(() => _busy = true);
    final problem = await writePermissionDefault(ref, client, value, revision);
    if (!mounted) return;
    ref.invalidate(permissionStateProvider(widget.sessionId));
    setState(() => _busy = false);
    if (problem != null) _toast(problem);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final dsh = DshColors.of(context);
    final async = ref.watch(permissionStateProvider(widget.sessionId));
    final logged = ref.watch(sessionModesProvider(widget.sessionId)).preset;
    final state = async.value;
    if (_picked != null && _picked == (logged ?? state?.current)) _picked = null;
    final current = _picked ?? logged ?? state?.current;

    final Widget body;
    if (state == null) {
      body = SizedBox(
        height: 160,
        child: Center(
          child: async.hasError
              ? Text(
                  l10n.featuresPermissionsReadFailed,
                  style: theme.textTheme.bodyMedium?.copyWith(color: dsh.textTertiary),
                )
              : const SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2)),
        ),
      );
    } else {
      final effectiveDefault = effectiveNewChatPermission(
        state,
        local: ref.watch(activeConnectionProvider.select((c) => c.value?.isLocal ?? false)),
        autoApprove: ref.watch(settingsProvider.select((s) => s.autoApproveCommands)),
        safeMode: ref.watch(localRuntimeProvider.select((s) => s.status.inSafeMode)),
      );
      final defaults = state.defaultOptions ?? state.options.where((o) => o.value != 'auto').toList();
      final revision = state.defaultRevision;
      final canDefault =
          current != null && current != effectiveDefault && revision != null && defaults.any((o) => o.value == current);
      body = Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SheetGroup(
            children: [
              for (final o in state.options)
                Semantics(
                  selected: o.value == current,
                  inMutuallyExclusiveGroup: true,
                  child: ListPageRow(
                    title: permissionName(o.value, o.name),
                    subtitle: permissionHint(o.value, o.description),
                    onTap: _busy ? null : () => unawaited(_pick(o.value, current)),
                    trailing: o.value == current
                        ? Icon(AppIcons.selected, size: 22, color: theme.colorScheme.primary)
                        : o.value == 'danger-full-access'
                        ? Icon(AppIcons.permissionRisky, size: 18, color: dsh.warning)
                        : const SizedBox.square(dimension: 22),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            l10n.nearbyNewChatDefault(permissionName(effectiveDefault)),
            textAlign: TextAlign.center,
            style: theme.textTheme.bodySmall?.copyWith(color: dsh.textTertiary),
          ),
          if (canDefault)
            Center(
              child: TextButton(
                onPressed: _busy ? null : () => unawaited(_makeDefault(current, revision)),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(l10n.nearbySetAsDefault),
                    const SizedBox(width: 2),
                    const Icon(AppIcons.disclosure, size: 14),
                  ],
                ),
              ),
            ),
        ],
      );
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [SheetTitleBar(l10n.nearbyPermissionTitle), body, const SizedBox(height: 16)],
    );
  }
}

/// 确认方式 inside the panel: the three modes; 始终免确认 asks first.
class _ConfirmModePage extends ConsumerWidget {
  const _ConfirmModePage();

  Future<void> _pick(BuildContext context, WidgetRef ref, PhoneConfirmMode next, PhoneConfirmMode? current) async {
    if (next == current) return;
    final sheet = SheetNavigator.of(context);
    final messenger = ScaffoldMessenger.maybeOf(context);
    final failed = context.l10n.phoneConfirmSaveFailed;
    if (next == PhoneConfirmMode.always) {
      final ok = await confirmRisk(context, RiskNotices.phoneConfirmAlways);
      if (!ok || !context.mounted) return;
    }
    final done = await ref.read(phoneProvider.notifier).setConfirmMode(next);
    if (!done) {
      messenger?.showSnackBar(SnackBar(content: Text(failed)));
      return;
    }
    if (sheet.mounted && sheet.canPop) sheet.pop();
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final current = ref.watch(phoneProvider.select((s) => s.policies?.confirmMode));
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SheetTitleBar(l10n.phoneConfirmTitle),
        SheetGroup(
          children: [
            for (final mode in PhoneConfirmMode.values)
              Semantics(
                selected: mode == current,
                inMutuallyExclusiveGroup: true,
                child: ListPageRow(
                  icon: mode.icon,
                  title: mode.label,
                  subtitle: mode.detail,
                  chevron: false,
                  trailing: mode == current
                      ? Icon(AppIcons.selected, size: 22, color: Theme.of(context).colorScheme.primary)
                      : const SizedBox.square(dimension: 22),
                  onTap: () => unawaited(_pick(context, ref, mode, current)),
                ),
              ),
          ],
        ),
        const SizedBox(height: 16),
      ],
    );
  }
}
