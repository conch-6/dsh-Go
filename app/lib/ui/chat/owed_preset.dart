import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';

import '../../l10n/l10n.dart';
import '../common/app_dialog.dart';
import '../features/feature_format.dart' show agentPresetName;

/// A cached follow snapshot can predate a first message sent on another device.
/// Older hosts without projections still have to confirm each write normally.
Future<SessionProjections?> readChatSetup(DshClient client, String sessionId) async {
  const endpoint = 'session/projections';
  if (!client.supportsEndpoint(endpoint)) return null;
  try {
    return await client.projections(sessionId);
  } catch (error) {
    if (client.isOptionalEndpointAbsent(error, endpoint)) return null;
    rethrow;
  }
}

/// A started session rejects even a no-op selection. Only an exact host match
/// or explicit consent to the locked preset can retire a saved choice.
Future<bool> ensureOwedPreset(
  BuildContext context,
  DshClient client,
  String sessionId,
  String preset,
  SessionProjections? live,
  bool Function() isCurrent,
) async {
  if (live?.agentPreset == preset) return true;
  if (live?.values['agentPresetSelectable'] != false) {
    try {
      final selected = await client.selectAgentPreset(sessionId, preset);
      if (selected != preset) throw const DshProtocolException('Unexpected preset selection');
      return true;
    } on DshRemoteException catch (error) {
      if (error.code != 'agent-preset/locked') rethrow;
      if (!isCurrent()) return false;
      // The error names the *requested* preset, not the one that won the race.
      live = await readChatSetup(client, sessionId);
    }
  }
  if (!context.mounted || !isCurrent()) return false;
  final actual = live?.agentPreset;
  if (actual == null || actual.isEmpty) {
    throw const DshRemoteException('agent-preset/locked', 'Cannot verify the active preset');
  }
  if (actual == preset) return true;
  final l10n = context.l10n;
  final accept = await showAppDialog<bool>(
    context: context,
    builder: (dialog) => AlertDialog(
      title: Text(l10n.viewNewChatPresetTitle),
      content: Text(l10n.viewLockedChatPreset(
        agentPresetName(AgentPresetInfo(id: actual)),
        agentPresetName(AgentPresetInfo(id: preset)),
      )),
      actions: [
        TextButton(onPressed: () => Navigator.pop(dialog, false), child: Text(l10n.commonCancel)),
        FilledButton(onPressed: () => Navigator.pop(dialog, true), child: Text(l10n.commonContinue)),
      ],
    ),
  );
  return accept == true && isCurrent();
}
