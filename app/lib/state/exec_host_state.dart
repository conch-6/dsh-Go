// Where a session's tools run (DSH 0.3 `dsh-exec-host`): this Host, or a
// registered execution host over SSH and a folder on it.

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'connection_state.dart' show activeConnectionProvider;

/// The execution hosts on offer and the session's choice; null when the Host
/// has no such option (an older Host, the option not loaded, a tunnel).
final execHostStateProvider = FutureProvider.autoDispose.family<ExecHostState?, String>((ref, sessionId) async {
  final client = ref.watch(activeConnectionProvider.select((c) => c.value?.client));
  if (client == null) return null;
  return client.execHostState(sessionId);
});
