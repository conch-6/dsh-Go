// One-tap glass confirmation banner for high-privilege Companion Hive admin
// operations (kick member, delete room, elevate to bypass mode, or unsolicited
// mutations). Rendered over both the live Companion stage and the open log.

import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../companion/companion_agent.dart'
    show CompanionHiveApprovalDecision, CompanionHiveApprovalReason, CompanionHiveApprovalRequest;
import '../../feel/feel.dart';
import '../../l10n/l10n.dart';
import '../../state/agent_settings_state.dart' show agentModeIsBypass;
import '../common/pressable.dart';
import '../common/tool_glyph.dart';
import '../hive/hive_mode_badge.dart' show HiveModeBadge;
import '../theme/app_icons.dart';
import '../theme/theme.dart';
import 'companion_backdrop.dart' show companionCardGlass;

/// Sleek glass confirmation card surfaced when `agent.pendingHiveApproval`
/// awaits the user's explicit 1-tap decision.
class CompanionHiveApprovalCard extends StatelessWidget {
  const CompanionHiveApprovalCard({
    super.key,
    required this.request,
    required this.onDecide,
    this.grouped = false,
  });

  final CompanionHiveApprovalRequest? request;
  final void Function(String requestId, CompanionHiveApprovalDecision decision) onDecide;

  /// True when placed inside the stage's shared `GlassOverNativeView` backdrop group.
  final bool grouped;

  @override
  Widget build(BuildContext context) {
    final req = request;
    final duration = AppMotion.of(context, AppMotion.standard);
    return AnimatedSwitcher(
      duration: duration,
      switchInCurve: AppMotion.enter,
      switchOutCurve: AppMotion.exit,
      transitionBuilder: (child, animation) => FadeTransition(
        opacity: animation,
        child: SizeTransition(sizeFactor: animation, alignment: Alignment.bottomCenter, child: child),
      ),
      child: req == null
          ? const SizedBox(key: ValueKey('companion-hive-approval-none'), width: double.infinity)
          : Padding(
              key: ValueKey('companion-hive-approval-${req.id}'),
              padding: const EdgeInsets.only(bottom: 8),
              child: ConstrainedBox(
                constraints: BoxConstraints(maxHeight: math.max(180.0, MediaQuery.sizeOf(context).height * 0.44)),
                child: SingleChildScrollView(
                  child: _ApprovalBannerBody(request: req, onDecide: onDecide, grouped: grouped),
                ),
              ),
            ),
    );
  }
}

class _ApprovalBannerBody extends StatelessWidget {
  const _ApprovalBannerBody({
    required this.request,
    required this.onDecide,
    required this.grouped,
  });

  final CompanionHiveApprovalRequest request;
  final void Function(String requestId, CompanionHiveApprovalDecision decision) onDecide;
  final bool grouped;

  bool get _destructive =>
      request.reason == CompanionHiveApprovalReason.deleteRoom ||
      request.reason == CompanionHiveApprovalReason.kickMember;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dsh = DshColors.of(context);
    final dark = theme.brightness == Brightness.dark;

    final accent = _destructive ? dsh.danger : dsh.warning;
    final accentBg = _destructive ? dsh.dangerContainer : dsh.warningContainer;
    final accentFg = _destructive ? dsh.onDangerContainer : dsh.onWarningContainer;

    final baseGlass = companionCardGlass(context);
    final style = baseGlass.copyWith(
      fill: Color.alphaBlend(accent.withValues(alpha: dark ? 0.11 : 0.055), baseGlass.fill),
      fallbackFill: Color.alphaBlend(accent.withValues(alpha: dark ? 0.13 : 0.065), baseGlass.fallbackFill),
      hairline: accent.withValues(alpha: dark ? 0.48 : 0.36),
      rim: accent.withValues(alpha: dark ? 0.28 : 0.20),
    );

    final (IconData reasonIcon, String reasonLabel) = switch (request.reason) {
      CompanionHiveApprovalReason.kickMember ||
      CompanionHiveApprovalReason.deleteRoom ||
      CompanionHiveApprovalReason.unsolicitedTurn => (AppIcons.approval, l10n.companionToolNeedsApproval),
      CompanionHiveApprovalReason.elevateBypass => (AppIcons.autoApprove, l10n.hiveModeBypass),
    };

    final enableAutoApproveLabel = l10n.localeName.startsWith('zh')
        ? '开启${l10n.companionHiveAutoApprove}'
        : '${l10n.commonEnable} ${l10n.companionHiveAutoApprove}';

    final roomLabel = request.roomTitle?.trim();
    final memberLabel = request.memberName?.trim().isNotEmpty == true
        ? request.memberName!.trim()
        : request.memberSeat?.trim();
    final modeLabel = request.targetMode?.trim();
    final hasMeta = (roomLabel != null && roomLabel.isNotEmpty) ||
        (memberLabel != null && memberLabel.isNotEmpty) ||
        (modeLabel != null && modeLabel.isNotEmpty);

    void decide(CompanionHiveApprovalDecision decision) {
      Feel.press();
      onDecide(request.id, decision);
    }

    return Semantics(
      container: true,
      explicitChildNodes: true,
      child: GlassSurface(
        key: const ValueKey('companion-hive-approval-card'),
        tier: GlassTier.card,
        style: style,
        grouped: grouped,
        borderRadius: BorderRadius.circular(22),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(15, 13, 15, 11),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // ── Header: tool glyph + action title + reason badge ──
              Row(
                spacing: 8,
                children: [
                  ToolGlyph(name: request.toolName, size: 22),
                  Expanded(
                    child: Text(
                      ToolGlyphs.labelFor(request.toolName),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600),
                    ),
                  ),
                  DecoratedBox(
                    key: const ValueKey('companion-hive-approval-reason'),
                    decoration: ShapeDecoration(color: accentBg, shape: const StadiumBorder()),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        spacing: 4,
                        children: [
                          Icon(reasonIcon, size: 11.5, color: accentFg),
                          Text(
                            reasonLabel,
                            maxLines: 1,
                            softWrap: false,
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: accentFg,
                              fontWeight: FontWeight.w600,
                              height: 1.15,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),

              // ── Action summary ──
              if (request.summary.trim().isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    request.summary.trim(),
                    maxLines: 4,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: scheme.onSurface,
                      height: 1.44,
                    ),
                  ),
                ),

              // ── Structured context pills: room / member / target mode ──
              if (hasMeta)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Wrap(
                    spacing: 6,
                    runSpacing: 5,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      if (roomLabel != null && roomLabel.isNotEmpty)
                        _MetaPill(icon: AppIcons.hive, label: roomLabel),
                      if (memberLabel != null && memberLabel.isNotEmpty)
                        _MetaPill(icon: AppIcons.team, label: memberLabel),
                      if (modeLabel != null && modeLabel.isNotEmpty)
                        HiveModeBadge(
                          mode: request.reason == CompanionHiveApprovalReason.elevateBypass &&
                                  !agentModeIsBypass(modeLabel)
                              ? 'bypassPermissions'
                              : modeLabel,
                          compact: true,
                        ),
                    ],
                  ),
                ),

              const SizedBox(height: 12),

              // ── Primary pair: 拒绝 / 允许本次 ──
              Row(
                spacing: 8,
                children: [
                  Expanded(
                    child: Pressable(
                      child: OutlinedButton(
                        key: const ValueKey('companion-hive-approval-deny'),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: scheme.onSurface,
                          backgroundColor: scheme.onSurface.withValues(alpha: dark ? 0.08 : 0.05),
                          side: BorderSide(color: scheme.onSurface.withValues(alpha: dark ? 0.18 : 0.14), width: 0.7),
                          shape: const StadiumBorder(),
                          minimumSize: const Size(0, 40),
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        onPressed: () => decide(CompanionHiveApprovalDecision.deny),
                        child: Text(l10n.chatDecline, maxLines: 1, overflow: TextOverflow.ellipsis),
                      ),
                    ),
                  ),
                  Expanded(
                    child: Pressable(
                      child: FilledButton(
                        key: const ValueKey('companion-hive-approval-allow-once'),
                        style: FilledButton.styleFrom(
                          shape: const StadiumBorder(),
                          minimumSize: const Size(0, 40),
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        onPressed: () => decide(CompanionHiveApprovalDecision.allowOnce),
                        child: Text(l10n.chatAllowOnce, maxLines: 1, overflow: TextOverflow.ellipsis),
                      ),
                    ),
                  ),
                ],
              ),

              // ── Secondary wider-scope action: 开启免审批模式 (separated to avoid mis-tap) ──
              const SizedBox(height: 6),
              Center(
                child: Pressable(
                  child: TextButton.icon(
                    key: const ValueKey('companion-hive-approval-auto-approve'),
                    style: TextButton.styleFrom(
                      foregroundColor: dsh.warning,
                      shape: const StadiumBorder(),
                      minimumSize: const Size(0, 34),
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      textStyle: theme.textTheme.labelMedium?.copyWith(fontWeight: FontWeight.w600),
                    ),
                    onPressed: () => decide(CompanionHiveApprovalDecision.enableAutoApprove),
                    icon: const Icon(AppIcons.autoApprove, size: 14),
                    label: Text(enableAutoApproveLabel, maxLines: 1, overflow: TextOverflow.ellipsis),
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

class _MetaPill extends StatelessWidget {
  const _MetaPill({required this.icon, required this.label});

  final IconData icon;
  final String label;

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
        padding: const EdgeInsets.symmetric(horizontal: 7.5, vertical: 3),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          spacing: 4,
          children: [
            Icon(icon, size: 11.5, color: scheme.onSurfaceVariant),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 160),
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelSmall?.copyWith(
                  color: scheme.onSurface,
                  fontWeight: FontWeight.w500,
                  height: 1.15,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
