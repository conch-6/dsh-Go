import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart' show NumberFormat;

import '../../l10n/l10n.dart';
import '../../state/usage_state.dart';
import '../common/anchor_dropdown.dart';
import '../theme/app_icons.dart';
import 'usage_sheet.dart' show formatTokens;

/// Session-wide figures, not the current turn or the size of the context window.
class SessionUsageFooter extends ConsumerWidget {
  const SessionUsageFooter({super.key, required this.sessionId});

  final String sessionId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final usage = ref.watch(sessionUsageProvider(sessionId));
    final counts = _counts(context.l10n, usage);
    if (counts == null && !usage.hasTokens) return const SizedBox.shrink();

    final speed = _speed(usage);
    final total = usage.input + usage.output;
    final tokens = total < 1000000 ? formatTokens(total) : '${_compact(total / 1000000, 100)}M';
    final hit = _hitRate(usage);
    // Fit the entire natural-width row once, so neither reading has to truncate
    // or shrink independently when the other one gets longer.
    return SizedBox(
      height: 36,
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (counts != null)
              _Reading(
                sessionId: sessionId,
                activity: true,
                text: speed == null ? counts : '$counts · $speed',
              ),
            if (usage.hasTokens)
              _Reading(
                sessionId: sessionId,
                activity: false,
                text: hit == null ? '$tokens tok' : '$tokens tok · ${context.l10n.activityCacheHit} $hit',
              ),
          ],
        ),
      ),
    );
  }
}

String? _counts(L10n l10n, SessionUsage usage) {
  final turns = usage.turns;
  final steps = usage.steps;
  if (turns == null || steps == null || steps == 0) return null;
  return l10n.activitySessionCounts(turns, steps);
}

String _compact(double value, int wholeFrom) {
  if (value >= wholeFrom) return value.round().toString();
  final tenths = (value * 10).round();
  return tenths % 10 == 0 ? '${tenths ~/ 10}' : '${tenths / 10}';
}

String? _speed(SessionUsage usage) {
  final speed = usage.tokensPerSecond;
  return speed == null ? null : '${_compact(speed, 10)} tok/s';
}

String _duration(L10n l10n, num ms) {
  if (ms < 60000) return l10n.activitySpanSecondsText(_compact(ms / 1000, 60));
  final seconds = (ms / 1000).round();
  return l10n.activitySpanMinutesSeconds(seconds ~/ 60, '${seconds % 60}');
}

String? _hitRate(SessionUsage usage) {
  final input = usage.input;
  if (input <= 0 || usage.cacheRead < 0 || usage.cacheRead > input) return null;
  if (usage.cacheRead == input) return '100%';

  // Round the hit share up on ties. Near 100%, keep the minimum number
  // of decimal places that still distinguishes a partial hit from a full hit.
  var missed = (input - usage.cacheRead) * 100;
  var scale = 1;
  while (missed > 0 && missed <= input ~/ 2) {
    missed *= 10;
    scale *= 10;
  }
  final loss = (missed + (input - 1) ~/ 2) ~/ input;
  return scale == 1 ? '${100 - loss}%' : '99.${scale - loss}%';
}

class _Reading extends StatelessWidget {
  const _Reading({required this.sessionId, required this.activity, required this.text});

  final String sessionId;
  final bool activity;
  final String text;

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.onSurfaceVariant;
    return Semantics(
      button: true,
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () => showAnchorDropdown<void>(
          context,
          width: 292,
          builder: (_) => _Details(sessionId: sessionId, activity: activity),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 7),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 36),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(activity ? AppIcons.sessionStats : AppIcons.sessionTokens, size: 15, color: color),
                const SizedBox(width: 5),
                Text(text, softWrap: false, style: TextStyle(fontSize: 13.5, color: color)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Details extends ConsumerWidget {
  const _Details({required this.sessionId, required this.activity});

  final String sessionId;
  final bool activity;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final usage = ref.watch(sessionUsageProvider(sessionId));
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final format = NumberFormat.decimalPattern('en_US');
    String exact(int tokens) => '${format.format(tokens)} tok';

    final rows = <(String, String)>[
      if (activity) ...[
        if (usage.llmMs case final ms? when ms > 0) (l10n.activitySessionModelTime, _duration(l10n, ms)),
        if (usage.toolMs case final ms? when ms > 0) (l10n.activitySessionToolTime, _duration(l10n, ms)),
        if (usage.meanFirstTokenMs case final ms?) (l10n.activitySessionFirstToken, _duration(l10n, ms)),
        if (_speed(usage) case final speed?) (l10n.activitySessionSpeed, speed),
      ] else ...[
        if (_hitRate(usage) case final hit?) (l10n.activityCacheHit, hit),
        (l10n.activitySessionUncached, exact(usage.uncachedInput)),
        (l10n.activitySessionRead, exact(usage.cacheRead)),
        if (usage.cacheWrite > 0) (l10n.activitySessionWrite, exact(usage.cacheWrite)),
        (l10n.activityOutput, exact(usage.output)),
      ],
    ];
    return SingleChildScrollView(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            children: [
              Text(activity ? l10n.activitySessionStats : l10n.activitySessionTokens, style: theme.textTheme.titleSmall),
              Text(activity ? _counts(l10n, usage) ?? '' : exact(usage.input + usage.output)),
            ],
          ),
          if (rows.isNotEmpty) const Divider(height: 18),
          for (final (label, value) in rows)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 8,
                children: [
                  Text(label, style: TextStyle(color: theme.colorScheme.onSurfaceVariant)),
                  Text(value, style: const TextStyle(fontWeight: FontWeight.w500)),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
