import 'dart:convert';

import 'package:dsh_client/dsh_client.dart';

/// Finds the launch token of a `dsh web` running inside a tmux session on the
/// server, for 「只连接」 hosts: after a server-side restart the saved token
/// is stale, but the new one is in the pane's scrollback on the
/// `dsh web: http://…?token=…` line.
///
/// Scans every pane of every session; tmux may live off the non-login SSH PATH.
/// `-J` joins lines the pane wrapped (detached panes default to 80 columns).
/// Prints one URL line per pane that has one, newest last.
String tmuxTokenScanScript() => '''
if ! command -v tmux >/dev/null 2>&1; then
  for c in /opt/homebrew/bin /usr/local/bin; do
    if [ -x "\$c/tmux" ]; then PATH="\$c:\$PATH"; export PATH; break; fi
  done
fi
if command -v tmux >/dev/null 2>&1; then
  tmux list-sessions -F '#{session_name}' 2>/dev/null | while IFS= read -r S; do
    tmux list-panes -s -t "\$S" -F '#{pane_id}' 2>/dev/null | while IFS= read -r P; do
      L=\$(tmux capture-pane -t "\$P" -p -J -S - 2>/dev/null | grep -E 'https?://[^ ]*[?&]token=' | tail -n 1)
      [ -n "\$L" ] && printf '%s\\n' "\$L"
    done
  done
fi
true
''';

/// The token [tmuxTokenScanScript] found for the DSH listening on [port]:
/// the last matching line of [output], `null` when none is for that port.
/// Only an exact port match counts — a token from another instance on the
/// same server would be saved over the right one.
String? tmuxTokenForPort(String output, int port) {
  for (final line in const LineSplitter().convert(output).reversed) {
    final url = DshLaunchUrl.tryParse(line);
    if (url != null && url.baseUri.port == port) return url.token;
  }
  return null;
}
