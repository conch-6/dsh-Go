// A brand-new chat has no session, so `@` references and `/` commands have no
// cwd to ask the Host about. First use must bind a session, then re-run the
// lookup, the way dsh web already binds one to a fresh chat.

import 'package:dsh_app/state/mention_state.dart';
import 'package:dsh_app/state/voice_state.dart';
import 'package:dsh_app/ui/chat/chat_screen.dart';
import 'package:dsh_app/ui/chat/mention/mention_picker.dart';
import 'package:dsh_app/ui/chat/voice/voice_bridge.dart';
import 'package:dsh_app/ui/chat/widgets/whale_tail.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/composer_fakes.dart';
import 'support/harness.dart';

void main() {
  setUpAll(() async {
    await loadTestFonts();
    await WhaleSprites.load();
  });

  testWidgets('new chat binds a session on @ and lists server files', (tester) async {
    final harness = ChatHarness(session: null);
    final carrier = referenceHost();
    final client = DshClient.withCarrier(carrier);
    usePhoneView(tester);
    mockClipboard(tester);
    await tester.pumpWidget(
      testApp(
        const ChatScreen(),
        overrides: [
          ...harness.overrides,
          mentionSourceProvider.overrideWithValue(ClientMentionSource(client)),
          mentionRecentsProvider.overrideWithValue(MentionRecents(persist: false)),
          voiceBridgeProvider.overrideWithValue(FakeVoiceBridge(caps: VoiceCapabilities.none)),
        ],
      ),
    );
    await pumpFrames(tester, 8);

    await tester.enterText(find.byType(TextField), '@');
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();

    // The session was created and the now-open picker re-queried against it.
    expect(harness.sessions.creates, 1);
    expect(carrier.argsOf('fileReferences/list'), isNotEmpty);
    expect(find.byType(MentionPicker), findsOneWidget);
    expect(find.text('README.md'), findsOneWidget);
  });

  testWidgets('new chat binds a session on /', (tester) async {
    final harness = ChatHarness(session: null);
    usePhoneView(tester);
    mockClipboard(tester);
    await tester.pumpWidget(testApp(const ChatScreen(), overrides: harness.overrides));
    await pumpFrames(tester, 8);

    await tester.enterText(find.byType(TextField), '/');
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();

    expect(harness.sessions.creates, 1);
  });
}
