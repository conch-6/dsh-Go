// The attach-only token refresh: the tmux scan script and the port match.

import 'package:dsh_app/remote/ssh/tmux_token.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('the script scans every pane of every session and joins wrapped lines', () {
    final script = tmuxTokenScanScript();
    expect(script, contains("tmux list-sessions -F '#{session_name}'"));
    expect(script, contains("tmux list-panes -s -t \"\$S\" -F '#{pane_id}'"));
    expect(script, contains(r'tmux capture-pane -t "$P" -p -J -S -'));
    expect(script, contains(r'https?://[^ ]*[?&]token='));
    expect(script, isNot(contains('kill')), reason: 'read-only');
  });

  test('the token is the one of the instance on the configured port, newest last', () {
    const out = 'dsh web: http://127.0.0.1:3080/?token=old\n'
        'dsh web: http://127.0.0.1:3081/?token=stale\n'
        'dsh web: http://127.0.0.1:3080/?token=new\n'
        '\n';
    expect(tmuxTokenForPort(out, 3080), 'new');
    expect(tmuxTokenForPort(out, 3081), 'stale');
    expect(tmuxTokenForPort(out, 3082), isNull, reason: 'never another instance\'s token');
  });

  test('a bare URL or a wrapped line is still read; garbage is ignored', () {
    expect(tmuxTokenForPort('http://10.0.0.2:3081?token=abc123\n', 3081), 'abc123');
    expect(tmuxTokenForPort('tokenless line\n', 3081), isNull);
    expect(tmuxTokenForPort('', 3081), isNull);
  });
}
