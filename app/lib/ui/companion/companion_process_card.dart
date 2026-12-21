// Unified borderless editorial Thinking + Tool Call Process UI for 伙伴小屋:
// - [CompanionProcessCard]: zero-box, zero-nesting editorial process row with a
//   single delicate vertical hairline rail unifying thinking prose and tool steps.
// - [CompanionLiveProcessPill]: sleek, slim live stage pill for active tool runs
//   or live thinking previews when the user opts into showing process details.
// - [CompanionProcessToggleButton]: restrained circular frosted-glass top-bar toggle.

import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../companion/companion_tool_state.dart' show CompanionLiveTool;
import '../../feel/feel.dart';
import '../../l10n/l10n.dart';
import '../chat/render/markdown_body.dart';
import '../chat/run_info.dart' show formatSpan;
import '../chat/widgets/live_clock.dart';
import '../chat/widgets/thinking_pill.dart' show ThinkingTicker, thinkingPreview, thinkingTickerText;
import '../common/edge_fade.dart';
import '../common/expand_reveal.dart';
import '../common/fluid_bits.dart' show QuietArc;
import '../common/pressable.dart';
import '../common/smooth_size.dart';
import '../common/text_shimmer.dart';
import '../common/think_glyph.dart';
import '../common/tool_glyph.dart';
import '../fx/beam/border_beam.dart';
import '../fx/orbs/thinking_orb.dart';
import '../hive/hive_map.dart' show HiveTint;
import '../theme/app_icons.dart';
import '../theme/theme.dart';
import 'companion_backdrop.dart' show companionCardGlass;
import 'companion_tool_card.dart';

/// Borderless editorial process row unifying a Companion turn's thinking and
/// tool calls on a strict 3-axis grid (left 16px icon/rail axis, aligned 22px
/// content axis, flush-right tabular duration & chevron axis).
class CompanionProcessCard extends StatefulWidget {
  const CompanionProcessCard({
    super.key,
    this.thinkingText,
    this.thinkingStreaming = false,
    this.thinkingDuration,
    this.tools = const [],
    this.onOpenRoom,
    this.expandedImagesBuilder,
    this.initiallyExpanded = false,
  });

  final String? thinkingText;
  final bool thinkingStreaming;
  final Duration? thinkingDuration;
  final List<CompanionToolEntry> tools;
  final ValueChanged<String>? onOpenRoom;

  /// Optional lazy builder for tool-output image previews, forwarded to each
  /// embedded [CompanionToolCard] so collapsed process folds never leak images.
  final Widget? Function(CompanionToolEntry entry)? expandedImagesBuilder;
  final bool initiallyExpanded;

  @override
  State<CompanionProcessCard> createState() => _CompanionProcessCardState();
}

class _CompanionProcessCardState extends State<CompanionProcessCard> {
  static const _expandDuration = Duration(milliseconds: 240);

  late bool _expanded = widget.initiallyExpanded;

  void _toggle() {
    Feel.tick();
    setState(() => _expanded = !_expanded);
  }

  @override
  Widget build(BuildContext context) {
    final cleanThinking = widget.thinkingText?.trim() ?? '';
    final hasThinking = cleanThinking.isNotEmpty;
    final tools = widget.tools;
    final hasTools = tools.isNotEmpty;
    if (!hasThinking && !hasTools && !widget.thinkingStreaming) {
      return const SizedBox.shrink();
    }

    final l10n = context.l10n;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dsh = DshColors.of(context);
    final dark = theme.brightness == Brightness.dark;
    final accent = dark ? Color.lerp(scheme.primary, Colors.white, 0.24)! : scheme.primary;

    CompanionToolEntry? activeTool;
    var failedCount = 0;
    var completedCount = 0;
    var hiveCount = 0;
    var toolsMs = 0;

    for (final entry in tools) {
      if (entry.isHiveTool) hiveCount++;
      if (entry.isFailed && !entry.isNeedsApproval && !entry.isDenied) {
        failedCount++;
      }
      if (entry.isRunning) {
        activeTool = entry;
      } else {
        completedCount++;
      }
      if (entry.duration case final d?) toolsMs += d.inMilliseconds;
    }

    final anyToolRunning = activeTool != null;
    final active = widget.thinkingStreaming || anyToolRunning;
    final thinkingMs = widget.thinkingDuration?.inMilliseconds ?? 0;
    final totalMs = thinkingMs + toolsMs;
    final showInlineThinkingSpan = !active && hasThinking && hasTools && widget.thinkingDuration != null;
    final showTrailingDuration = !anyToolRunning && totalMs > 0 && !(showInlineThinkingSpan && toolsMs == 0);
    final showCollapsedTicker = widget.thinkingStreaming && !anyToolRunning && hasThinking && !_expanded;

    final semanticSummary = _semanticSummary(
      l10n: l10n,
      activeTool: activeTool,
      thinkingStreaming: widget.thinkingStreaming,
      hasThinking: hasThinking,
      cleanThinking: cleanThinking,
      thinkingDuration: widget.thinkingDuration,
      tools: tools,
    );

    return Material(
      key: const ValueKey('companion-process-card'),
      type: MaterialType.transparency,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            button: true,
            expanded: _expanded,
            label: semanticSummary,
            child: InkWell(
              key: const ValueKey('companion-process-header'),
              onTap: _toggle,
              borderRadius: AppShape.radiusSm,
              splashColor: Colors.transparent,
              focusColor: Colors.transparent,
              hoverColor: scheme.onSurface.withValues(alpha: 0.035),
              highlightColor: scheme.onSurface.withValues(alpha: 0.05),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 36),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Row(
                    children: [
                      _ProcessLeadIcon(
                        active: active,
                        activeTool: activeTool,
                        hasTools: hasTools,
                        tools: tools,
                        hiveCount: hiveCount,
                        hasFailed: failedCount > 0,
                        accent: accent,
                      ),
                      const SizedBox(width: CompanionProcessGrid.gap),
                      Expanded(
                        child: _buildCenterSummary(
                          context,
                          l10n: l10n,
                          activeTool: activeTool,
                          thinkingStreaming: widget.thinkingStreaming,
                          hasThinking: hasThinking,
                          cleanThinking: cleanThinking,
                          tools: tools,
                          failedCount: failedCount,
                        ),
                      ),
                      if (anyToolRunning && tools.length > 1) ...[
                        const SizedBox(width: CompanionProcessGrid.trailGap),
                        Text(
                          '${completedCount + 1}/${tools.length}',
                          key: const ValueKey('companion-process-progress'),
                          style: AppType.tabular(
                            theme.textTheme.labelSmall!.copyWith(
                              color: scheme.primary,
                              fontWeight: FontWeight.w600,
                              fontSize: 11.5,
                            ),
                          ),
                        ),
                      ] else if (showTrailingDuration) ...[
                        const SizedBox(width: CompanionProcessGrid.trailGap),
                        Text(
                          formatSpan(Duration(milliseconds: totalMs)),
                          key: const ValueKey('companion-process-duration'),
                          style: AppType.tabular(
                            theme.textTheme.labelSmall!.copyWith(color: dsh.textTertiary, fontSize: 11.5),
                          ),
                        ),
                      ],
                      const SizedBox(width: CompanionProcessGrid.trailGap),
                      AnimatedRotation(
                        turns: _expanded ? 0.5 : 0.0,
                        duration: AppMotion.of(context, AppMotion.quick),
                        curve: AppMotion.collapseCurve,
                        child: Icon(
                          AppIcons.expand,
                          size: CompanionProcessGrid.chevronSize,
                          color: dsh.textTertiary,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          SmoothSize(
            duration: AppMotion.of(context, AppMotion.quick),
            curve: AppMotion.glide,
            alignment: AlignmentDirectional.topStart,
            child: showCollapsedTicker
                ? CompanionProcessRail(
                    key: const ValueKey('companion-process-live-ticker'),
                    child: Padding(
                      padding: const EdgeInsets.only(top: 2, bottom: 4),
                      child: ThinkingTicker(text: widget.thinkingText!),
                    ),
                  )
                : const SizedBox.shrink(),
          ),
          ExpandReveal(
            open: _expanded,
            duration: _expandDuration,
            curve: AppMotion.collapseCurve,
            child: CompanionProcessRail(
              key: const ValueKey('companion-process-rail'),
              topInset: 4,
              bottomInset: 6,
              child: Padding(
                padding: const EdgeInsets.only(top: 4, bottom: 8),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (hasThinking)
                      Semantics(
                        key: const ValueKey('companion-process-thinking-well'),
                        label: l10n.companionProcessThinkingHeader,
                        child: Theme(
                          data: theme.copyWith(
                            textTheme: theme.textTheme.copyWith(
                              bodyLarge: theme.textTheme.bodyLarge?.copyWith(fontSize: 13.5, height: 1.56),
                            ),
                          ),
                          child: MarkdownBody(
                            text: cleanThinking,
                            streaming: widget.thinkingStreaming,
                            secondary: true,
                            selectable: false,
                          ),
                        ),
                      ),
                    if (hasThinking && hasTools) const SizedBox(height: 12),
                    if (hasTools)
                      Semantics(
                        key: const ValueKey('companion-process-tools-rail'),
                        label: l10n.companionProcessToolsHeader(tools.length),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          spacing: 8,
                          children: [
                            for (final entry in tools)
                              CompanionToolCard(
                                key: ValueKey('companion-process-tool-${entry.id}'),
                                entry: entry,
                                onOpenRoom: widget.onOpenRoom,
                                expandedImagesBuilder: widget.expandedImagesBuilder == null
                                    ? null
                                    : (_) => widget.expandedImagesBuilder!(entry),
                                embedded: true,
                              ),
                          ],
                        ),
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

  Widget _buildCenterSummary(
    BuildContext context, {
    required L10n l10n,
    required CompanionToolEntry? activeTool,
    required bool thinkingStreaming,
    required bool hasThinking,
    required String cleanThinking,
    required List<CompanionToolEntry> tools,
    required int failedCount,
  }) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dsh = DshColors.of(context);
    final dark = theme.brightness == Brightness.dark;
    final primaryStyle = theme.textTheme.bodyMedium?.copyWith(
      fontSize: 13,
      fontWeight: FontWeight.w500,
      color: scheme.onSurfaceVariant,
      height: 1.25,
    );
    final activeStyle = primaryStyle?.copyWith(fontWeight: FontWeight.w600, color: scheme.onSurface);
    final subtleStyle = theme.textTheme.bodySmall?.copyWith(
      fontSize: 12.5,
      color: dsh.textTertiary,
      height: 1.25,
    );

    // 1. Active tool running.
    if (activeTool != null) {
      final target = companionToolTargetLabel(activeTool);
      final label = target != null && target.isNotEmpty ? '${activeTool.verb} · $target' : activeTool.verb;
      return TextShimmer(
        label,
        active: true,
        exclusive: true,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: activeStyle,
      );
    }

    // 2. Active thinking (no tool running).
    if (thinkingStreaming) {
      return TextShimmer(
        l10n.companionProcessThinkingActive,
        active: true,
        exclusive: true,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: activeStyle,
      );
    }

    // 3. Settled thinking + tools.
    if (hasThinking && tools.isNotEmpty) {
      final thinkingPart = widget.thinkingDuration != null
          ? l10n.companionProcessThinkingSpan(formatSpan(widget.thinkingDuration!))
          : l10n.chatThinking;
      final toolsPart = tools.length == 1
          ? _singleToolHeadline(tools.single)
          : companionToolCategorySummary(l10n, tools);
      return Row(
        children: [
          Flexible(
            child: Text(
              '$thinkingPart · $toolsPart',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: primaryStyle,
            ),
          ),
          if (failedCount > 0) _FailedInline(label: l10n.companionToolFailedCount(failedCount)),
        ],
      );
    }

    // 4. Settled thinking only.
    if (hasThinking) {
      final preview = thinkingPreview(cleanThinking);
      return Row(
        children: [
          Text(l10n.chatThinking, style: primaryStyle),
          if (preview.isNotEmpty) ...[
            const _InlineDot(),
            Expanded(
              child: Text(
                preview,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: subtleStyle,
              ),
            ),
          ],
        ],
      );
    }

    // 5. Settled tools only.
    if (tools.length == 1) {
      final single = tools.single;
      final roomTitle = single.resolvedRoomTitle;
      final hasRoom = roomTitle != null && roomTitle.isNotEmpty;
      final target = hasRoom ? null : companionToolTargetLabel(single);
      final roomColor = dark ? Color.lerp(scheme.primary, Colors.white, 0.22)! : scheme.primary;
      return Row(
        children: [
          Flexible(
            child: Text(
              single.verb,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: primaryStyle,
            ),
          ),
          if (hasRoom) ...[
            const _InlineDot(),
            Flexible(
              child: Text(
                roomTitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: subtleStyle?.copyWith(color: roomColor, fontWeight: FontWeight.w500),
              ),
            ),
          ] else if (target != null && target.isNotEmpty) ...[
            const _InlineDot(),
            Flexible(
              child: Text(
                target,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: subtleStyle,
              ),
            ),
          ],
          if (failedCount > 0) _FailedInline(label: l10n.companionToolFailedCount(failedCount)),
        ],
      );
    }

    return Row(
      children: [
        Flexible(
          child: Text(
            companionToolCategorySummary(l10n, tools),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: primaryStyle,
          ),
        ),
        if (failedCount > 0) _FailedInline(label: l10n.companionToolFailedCount(failedCount)),
      ],
    );
  }

  static String _singleToolHeadline(CompanionToolEntry entry) {
    final room = entry.resolvedRoomTitle;
    if (room != null && room.isNotEmpty) return '${entry.verb} · $room';
    return entry.verb;
  }

  static String _semanticSummary({
    required L10n l10n,
    required CompanionToolEntry? activeTool,
    required bool thinkingStreaming,
    required bool hasThinking,
    required String cleanThinking,
    required Duration? thinkingDuration,
    required List<CompanionToolEntry> tools,
  }) {
    if (activeTool != null) {
      final target = companionToolTargetLabel(activeTool);
      return target != null && target.isNotEmpty ? '${activeTool.verb} $target' : activeTool.verb;
    }
    if (thinkingStreaming) return l10n.companionProcessThinkingActive;
    if (hasThinking && tools.isNotEmpty) {
      final thinkingPart = thinkingDuration != null
          ? l10n.companionProcessThinkingSpan(formatSpan(thinkingDuration))
          : l10n.chatThinking;
      final toolsPart = tools.length == 1
          ? _singleToolHeadline(tools.single)
          : companionToolCategorySummary(l10n, tools);
      return '$thinkingPart · $toolsPart';
    }
    if (hasThinking) {
      final preview = thinkingPreview(cleanThinking);
      return preview.isNotEmpty ? '${l10n.chatThinking} · $preview' : l10n.chatThinking;
    }
    if (tools.length == 1) return _singleToolHeadline(tools.single);
    return companionToolCategorySummary(l10n, tools);
  }
}

/// Sleek, slim live stage pill for 伙伴小屋 when the user enabled `showProcess`.
///
/// Renders [SizedBox.shrink] when neither [liveTool] nor [liveThinking] is
/// active. Uses [SmoothSize] and a reduced-motion-safe fade to transition
/// between live tool execution and live thinking preview, showing elapsed time
/// only once `>= 2s` per `flutter-motion` §5.
class CompanionLiveProcessPill extends StatelessWidget {
  const CompanionLiveProcessPill({
    super.key,
    this.liveTool,
    this.liveThinking,
    this.thinkingStartedAt,
    this.onTap,
    this.elapsed,
    this.grouped = false,
  });

  final CompanionLiveTool? liveTool;
  final String? liveThinking;
  final DateTime? thinkingStartedAt;
  final VoidCallback? onTap;

  /// Optional explicit elapsed override for deterministic tests & previews.
  final Duration? elapsed;

  /// Shares one backdrop filter sample when placed inside a `BackdropGroup`.
  final bool grouped;

  static const _showElapsedAfter = Duration(seconds: 2);

  @override
  Widget build(BuildContext context) {
    final tool = liveTool;
    final cleanThinking = liveThinking?.trim() ?? '';
    final hasThinking = cleanThinking.isNotEmpty;

    final Widget content;
    if (tool != null) {
      content = _LiveToolStagePill(
        key: ValueKey('companion-live-process-tool-${tool.name}'),
        tool: tool,
        elapsed: elapsed,
        grouped: grouped,
        onTap: onTap,
      );
    } else if (hasThinking) {
      content = _LiveThinkingStagePill(
        key: const ValueKey('companion-live-process-thinking'),
        text: liveThinking!,
        startedAt: thinkingStartedAt,
        elapsed: elapsed,
        grouped: grouped,
        onTap: onTap,
      );
    } else {
      content = const SizedBox.shrink(key: ValueKey('companion-live-process-empty'));
    }

    final duration = AppMotion.of(context, AppMotion.quick);
    if (duration == Duration.zero) {
      return content;
    }

    return SmoothSize(
      duration: duration,
      curve: AppMotion.glide,
      alignment: AlignmentDirectional.bottomStart,
      child: AnimatedSwitcher(
        duration: duration,
        switchInCurve: AppMotion.enter,
        switchOutCurve: AppMotion.exit,
        layoutBuilder: (currentChild, previousChildren) => Stack(
          alignment: AlignmentDirectional.bottomStart,
          children: [...previousChildren, ?currentChild],
        ),
        transitionBuilder: (child, animation) => FadeTransition(opacity: animation, child: child),
        child: content,
      ),
    );
  }
}

/// Restrained circular frosted-glass top-bar toggle button (`40dp` hit area)
/// for full-screen `CompanionLog` to toggle thinking & tool process visibility.
class CompanionProcessToggleButton extends StatelessWidget {
  const CompanionProcessToggleButton({
    super.key,
    required this.enabled,
    required this.onToggle,
    this.grouped = false,
  });

  final bool enabled;
  final VoidCallback onToggle;
  final bool grouped;

  static const _size = 40.0;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dsh = DshColors.of(context);
    final surfaces = DshSurfaces.of(context);
    final dark = theme.brightness == Brightness.dark;
    final tooltip = enabled ? l10n.companionProcessToggleHide : l10n.companionProcessToggleShow;

    final style = enabled
        ? surfaces.chrome.copyWith(
            fill: Color.lerp(surfaces.chrome.fill, scheme.primary, dark ? 0.26 : 0.16),
            fallbackFill: Color.lerp(surfaces.chrome.fallbackFill, scheme.primary, dark ? 0.22 : 0.13),
            hairline: scheme.primary.withValues(alpha: dark ? 0.52 : 0.36),
            rim: scheme.primary.withValues(alpha: dark ? 0.32 : 0.24),
          )
        : surfaces.chrome.copyWith(
            fill: surfaces.chrome.fill.withValues(alpha: dark ? 0.56 : 0.68),
            fallbackFill: surfaces.chrome.fallbackFill.withValues(alpha: dark ? 0.88 : 0.92),
          );

    return Tooltip(
      message: tooltip,
      excludeFromSemantics: true,
      child: Semantics(
        toggled: enabled,
        child: Pressable(
          key: const ValueKey('companion-process-toggle-button'),
          onTap: onToggle,
          semanticLabel: tooltip,
          child: GlassSurface(
            tier: GlassTier.chrome,
            style: style,
            grouped: grouped,
            circle: true,
            child: SizedBox.square(
              dimension: _size,
              child: AnimatedSwitcher(
                duration: AppMotion.of(context, AppMotion.quick),
                child: Icon(
                  AppIcons.trajectory,
                  key: ValueKey(enabled),
                  size: 18,
                  color: enabled ? scheme.primary : dsh.textTertiary,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// ── Internal visual building blocks ──────────────────────────────────────────

class _ProcessLeadIcon extends StatelessWidget {
  const _ProcessLeadIcon({
    required this.active,
    required this.activeTool,
    required this.hasTools,
    required this.tools,
    required this.hiveCount,
    required this.hasFailed,
    required this.accent,
  });

  final bool active;
  final CompanionToolEntry? activeTool;
  final bool hasTools;
  final List<CompanionToolEntry> tools;
  final int hiveCount;
  final bool hasFailed;
  final Color accent;

  @override
  Widget build(BuildContext context) {
    final dsh = DshColors.of(context);

    Widget icon;
    if (active) {
      final orbState = activeTool != null ? companionToolOrbState(activeTool!) : OrbState.weaving;
      icon = _LuminousOrb(
        state: orbState,
        size: activeTool != null ? 15.5 : 16,
        accent: accent,
        haloRadius: 8,
      );
    } else if (!hasTools) {
      icon = ThinkGlyph(size: 14.5, color: accent.withValues(alpha: 0.90));
    } else if (tools.length == 1) {
      final (_, color) = dsh.tool(ToolGlyphs.toneFor(tools.single.name));
      icon = Icon(ToolGlyphs.iconFor(tools.single.name), size: 15, color: color);
    } else if (hiveCount > 0) {
      icon = Icon(AppIcons.hive, size: 15, color: HiveTint.of(context).honey);
    } else {
      final (_, color) = dsh.tool(ToolGlyphs.toneFor(tools.first.name));
      icon = Icon(ToolGlyphs.iconFor(tools.first.name), size: 15, color: color);
    }

    final slot = SizedBox(
      width: CompanionProcessGrid.lead,
      height: 18,
      child: Center(child: icon),
    );
    if (!hasFailed || active) return slot;

    return Stack(
      clipBehavior: Clip.none,
      children: [
        slot,
        Positioned(
          top: 0,
          right: -1,
          child: Container(
            key: const ValueKey('companion-process-error-dot'),
            width: 5.5,
            height: 5.5,
            decoration: BoxDecoration(color: dsh.danger, shape: BoxShape.circle),
          ),
        ),
      ],
    );
  }
}

class _InlineDot extends StatelessWidget {
  const _InlineDot();

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 5),
    child: Text(
      '·',
      style: Theme.of(context).textTheme.bodySmall?.copyWith(
        fontSize: 12,
        color: DshColors.of(context).textTertiary.withValues(alpha: 0.55),
        height: 1.2,
      ),
    ),
  );
}

class _FailedInline extends StatelessWidget {
  const _FailedInline({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final dsh = DshColors.of(context);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        const _InlineDot(),
        Text(
          label,
          key: const ValueKey('companion-process-failed-pill'),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: Theme.of(context).textTheme.labelSmall?.copyWith(
            color: dsh.danger,
            fontWeight: FontWeight.w500,
            fontSize: 12,
          ),
        ),
      ],
    );
  }
}

class _LuminousOrb extends StatelessWidget {
  const _LuminousOrb({
    required this.state,
    required this.size,
    required this.accent,
    this.haloRadius = 10,
  });

  final OrbState state;
  final double size;
  final Color accent;
  final double haloRadius;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    final inkColor = dark
        ? Color.lerp(accent, Colors.white, 0.52)!
        : Color.lerp(scheme.primary, scheme.onSurface, 0.30)!;
    final auraSize = size + haloRadius * 1.3;

    return SizedBox.square(
      dimension: size,
      child: Stack(
        alignment: Alignment.center,
        clipBehavior: Clip.none,
        children: [
          IgnorePointer(
            child: OverflowBox(
              maxWidth: auraSize,
              maxHeight: auraSize,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: RadialGradient(
                    colors: [
                      accent.withValues(alpha: dark ? 0.34 : 0.22),
                      accent.withValues(alpha: dark ? 0.10 : 0.06),
                      accent.withValues(alpha: 0.0),
                    ],
                    stops: const [0.0, 0.52, 1.0],
                  ),
                ),
                child: SizedBox.square(dimension: auraSize),
              ),
            ),
          ),
          ThinkingOrb(
            state: state,
            size: OrbSize.px20,
            displaySize: size,
            ink: OrbInk.tint(inkColor),
          ),
        ],
      ),
    );
  }
}

GlassStyle _livePillStyle(BuildContext context) {
  final theme = Theme.of(context);
  final scheme = theme.colorScheme;
  final dark = theme.brightness == Brightness.dark;
  final base = companionCardGlass(context);
  final tint = scheme.primary.withValues(alpha: dark ? 0.08 : 0.04);
  return base.copyWith(
    fill: Color.alphaBlend(tint, base.fill.withValues(alpha: dark ? 0.62 : 0.78)),
    fallbackFill: Color.alphaBlend(tint, base.fallbackFill.withValues(alpha: dark ? 0.80 : 0.90)),
    hairline: scheme.primary.withValues(alpha: dark ? 0.24 : 0.16),
    rim: dark ? Colors.white.withValues(alpha: 0.20) : Colors.white.withValues(alpha: 0.92),
    shadows: [
      BoxShadow(
        color: (dark ? Colors.black : scheme.shadow).withValues(alpha: dark ? 0.22 : 0.06),
        blurRadius: 14,
        offset: const Offset(0, 3),
      ),
    ],
  );
}

BoxDecoration _liveSheenDecoration(Color accent, {required bool dark}) => BoxDecoration(
  gradient: LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [accent.withValues(alpha: dark ? 0.10 : 0.06), Colors.transparent],
    stops: const [0.0, 0.65],
  ),
);

class _LiveToolStagePill extends StatelessWidget {
  const _LiveToolStagePill({
    super.key,
    required this.tool,
    required this.elapsed,
    required this.grouped,
    required this.onTap,
  });

  final CompanionLiveTool tool;
  final Duration? elapsed;
  final bool grouped;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final verb = ToolGlyphs.labelFor(tool.name);
    final cleanTarget = tool.target?.trim();
    final label = cleanTarget != null && cleanTarget.isNotEmpty ? '$verb · $cleanTarget' : verb;

    Widget buildBody(Duration? currentElapsed) {
      final theme = Theme.of(context);
      final scheme = theme.colorScheme;
      final dsh = DshColors.of(context);
      final dark = theme.brightness == Brightness.dark;
      final accent = dark ? Color.lerp(scheme.primary, Colors.white, 0.24)! : scheme.primary;
      final (_, iconColor) = dsh.tool(ToolGlyphs.toneFor(tool.name));
      final showElapsed = currentElapsed != null && currentElapsed >= CompanionLiveProcessPill._showElapsedAfter;

      final pill = BorderBeam(
        size: BorderBeamSize.sm,
        borderRadius: 999,
        active: !AppMotion.reduced(context),
        strength: dark ? 0.80 : 0.82,
        glowSize: 0.88,
        saturation: dark ? 1.38 : 1.75,
        duration: 2.8,
        child: GlassSurface(
          key: const ValueKey('companion-live-process-pill'),
          tier: GlassTier.pill,
          style: _livePillStyle(context),
          grouped: grouped,
          stadium: true,
          padding: EdgeInsets.zero,
          child: DecoratedBox(
            decoration: _liveSheenDecoration(accent, dark: dark),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(11, 7, 12, 7),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                spacing: 6,
                children: [
                  Icon(ToolGlyphs.iconFor(tool.name), size: 15, color: iconColor),
                  Flexible(
                    child: TextShimmer(
                      label,
                      active: true,
                      exclusive: true,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelMedium?.copyWith(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w500,
                        color: scheme.onSurface,
                        height: 1.2,
                      ),
                    ),
                  ),
                  SmoothSize(
                    duration: AppMotion.of(context, AppMotion.quick),
                    alignment: AlignmentDirectional.centerEnd,
                    child: showElapsed
                        ? Row(
                            key: const ValueKey('companion-live-process-elapsed'),
                            mainAxisSize: MainAxisSize.min,
                            spacing: 5,
                            children: [
                              if (AppMotion.fluid(context))
                                QuietArc(size: 11.5, color: accent)
                              else
                                _LuminousOrb(state: OrbState.working, size: 14, accent: accent, haloRadius: 7),
                              Text(
                                formatSpan(Duration(seconds: currentElapsed.inSeconds)),
                                style: AppType.tabular(
                                  theme.textTheme.labelSmall!.copyWith(color: dsh.textTertiary, fontSize: 11.5),
                                ),
                              ),
                            ],
                          )
                        : const SizedBox.shrink(),
                  ),
                ],
              ),
            ),
          ),
        ),
      );

      return onTap == null ? pill : Pressable(onTap: onTap, semanticLabel: label, child: pill);
    }

    if (elapsed != null) return buildBody(elapsed);
    return LiveElapsed(since: tool.startedAt, builder: (_, liveElapsed) => buildBody(liveElapsed));
  }
}

class _LiveThinkingStagePill extends StatelessWidget {
  const _LiveThinkingStagePill({
    super.key,
    required this.text,
    required this.startedAt,
    required this.elapsed,
    required this.grouped,
    required this.onTap,
  });

  final String text;
  final DateTime? startedAt;
  final Duration? elapsed;
  final bool grouped;
  final VoidCallback? onTap;

  static const _radius = 18.0;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;

    Widget buildBody(Duration? currentElapsed) {
      final theme = Theme.of(context);
      final scheme = theme.colorScheme;
      final dsh = DshColors.of(context);
      final dark = theme.brightness == Brightness.dark;
      final accent = dark ? Color.lerp(scheme.primary, Colors.white, 0.24)! : scheme.primary;
      final headerInk = Color.lerp(scheme.onSurface, accent, dark ? 0.26 : 0.16)!;
      final showElapsed = currentElapsed != null && currentElapsed >= CompanionLiveProcessPill._showElapsedAfter;

      final pill = LayoutBuilder(
        builder: (context, constraints) {
          final fallbackWidth = math.min(280.0, math.max(180.0, MediaQuery.sizeOf(context).width - 48));
          final width = constraints.hasBoundedWidth ? math.min(constraints.maxWidth, 300.0) : fallbackWidth;

          return SizedBox(
            width: width,
            child: BorderBeam(
              size: BorderBeamSize.sm,
              borderRadius: _radius,
              active: !AppMotion.reduced(context),
              strength: dark ? 0.88 : 0.90,
              glowSize: 0.95,
              saturation: dark ? 1.42 : 1.85,
              duration: 3.2,
              child: GlassSurface(
                key: const ValueKey('companion-live-process-pill'),
                tier: GlassTier.pill,
                style: _livePillStyle(context),
                grouped: grouped,
                borderRadius: const BorderRadius.all(Radius.circular(_radius)),
                padding: EdgeInsets.zero,
                child: DecoratedBox(
                  decoration: _liveSheenDecoration(accent, dark: dark),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(12, 9, 13, 10),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            _LuminousOrb(state: OrbState.weaving, size: 18, accent: accent, haloRadius: 10),
                            const SizedBox(width: 7),
                            Expanded(
                              child: TextShimmer(
                                l10n.companionProcessThinkingActive,
                                active: true,
                                exclusive: true,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.labelMedium?.copyWith(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w500,
                                  color: headerInk,
                                  height: 1.25,
                                ),
                              ),
                            ),
                            SmoothSize(
                              duration: AppMotion.of(context, AppMotion.quick),
                              alignment: AlignmentDirectional.centerEnd,
                              child: showElapsed
                                  ? Padding(
                                      padding: const EdgeInsets.only(left: 8),
                                      child: Text(
                                        formatSpan(Duration(seconds: currentElapsed.inSeconds)),
                                        key: const ValueKey('companion-live-process-elapsed'),
                                        style: AppType.tabular(
                                          theme.textTheme.labelSmall!.copyWith(color: dsh.textTertiary, fontSize: 11.5),
                                        ),
                                      ),
                                    )
                                  : const SizedBox.shrink(),
                            ),
                          ],
                        ),
                        Padding(
                          padding: const EdgeInsets.only(top: 5, left: 25),
                          child: _MistThinkingPreview(
                            key: const ValueKey('companion-live-thinking-preview'),
                            text: text,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          );
        },
      );

      return onTap == null
          ? pill
          : Pressable(onTap: onTap, semanticLabel: l10n.companionProcessThinkingActive, child: pill);
    }

    if (elapsed != null || startedAt == null) return buildBody(elapsed);
    return LiveElapsed(since: startedAt, builder: (_, liveElapsed) => buildBody(liveElapsed));
  }
}

/// Shrink-wrapped 1–2 line live thinking preview with top scroll-out fade and
/// soft trailing mist dissolve (avoids the fixed 3-row bottom void on stage).
class _MistThinkingPreview extends StatelessWidget {
  const _MistThinkingPreview({super.key, required this.text});

  final String text;

  static const _maxRows = 2;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    final style = theme.textTheme.bodySmall?.copyWith(
      fontSize: 12.5,
      height: 1.44,
      color: scheme.onSurface.withValues(alpha: dark ? 0.74 : 0.72),
    );
    final scaler = MediaQuery.textScalerOf(context);
    final lineHeight = scaler.scale(style?.fontSize ?? 12.5) * (style?.height ?? 1.44);
    final shown = thinkingTickerText(text);

    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final painter = TextPainter(
          text: TextSpan(text: shown, style: style),
          textDirection: Directionality.of(context),
          textScaler: scaler,
        )..layout(maxWidth: width);
        final textHeight = painter.height;
        painter.dispose();

        final maxWindow = lineHeight * _maxRows;
        final height = math.min(textHeight, maxWindow);
        final shift = (textHeight - maxWindow).clamp(0.0, double.infinity);

        final clipped = SizedBox(
          width: width,
          height: height,
          child: EdgeFadeMask(
            axis: Axis.vertical,
            start: shift > 0 ? 1 : 0,
            end: 0,
            extent: lineHeight * 0.65,
            child: ClipRect(
              child: AnimatedContainer(
                duration: AppMotion.of(context, AppMotion.quick),
                curve: Curves.linear,
                transform: Matrix4.translationValues(0, -shift, 0),
                child: OverflowBox(
                  alignment: AlignmentDirectional.topStart,
                  minHeight: 0,
                  maxHeight: double.infinity,
                  child: SizedBox(
                    width: width,
                    child: Text(shown, style: style),
                  ),
                ),
              ),
            ),
          ),
        );

        return ShaderMask(
          blendMode: BlendMode.dstIn,
          shaderCallback: (rect) => const LinearGradient(
            begin: Alignment.centerLeft,
            end: Alignment.centerRight,
            colors: [Colors.white, Colors.white, Color(0xB2FFFFFF)],
            stops: [0.0, 0.82, 1.0],
          ).createShader(rect),
          child: clipped,
        );
      },
    );
  }
}
