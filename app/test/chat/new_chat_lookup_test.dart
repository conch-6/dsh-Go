// A brand-new chat has no session, so `@` references and `/` commands have no
// cwd to ask the Host about. First use makes a session behind the welcome page:
// lookups reach the Host, but the page (and its mode/permission picker) stays
// until the first prompt, which reuses that session instead of making another.

import 'package:dsh_app/state/mention_state.dart';
import 'package:dsh_app/state/sessions_state.dart';
import 'package:dsh_app/state/voice_state.dart';
import 'package:dsh_app/ui/chat/chat_screen.dart';
import 'package:dsh_app/ui/chat/mention/mention_picker.dart';
import 'package:dsh_app/ui/chat/voice/voice_bridge.dart';
import 'package:dsh_app/ui/chat/widgets/whale_tail.dart';
import 'package:dsh_app/ui/theme/app_icons.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/composer_fakes.dart';
import 'support/harness.dart';

ProviderContainer containerOf(WidgetTester tester) =>
    ProviderScope.containerOf(tester.element(find.byType(ChatScreen)));

void main() {
  setUpAll(() async {
    await loadTestFonts();
    await WhaleSprites.load();
  });

  testWidgets('new chat @ lists server files while staying on the welcome page', (tester) async {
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

    // A session was made for the lookup, but it is not the open conversation:
    // the welcome page (and its mode/permission picker) is still up.
    expect(harness.sessions.creates, 1);
    expect(containerOf(tester).read(currentSessionProvider), isNull);
    expect(carrier.argsOf('fileReferences/list'), isNotEmpty);
    expect(find.byType(MentionPicker), findsOneWidget);
    expect(find.text('README.md'), findsOneWidget);
  });

  testWidgets('new chat binds a session on / without switching conversations', (tester) async {
    final harness = ChatHarness(session: null);
    usePhoneView(tester);
    mockClipboard(tester);
    await tester.pumpWidget(testApp(const ChatScreen(), overrides: harness.overrides));
    await pumpFrames(tester, 8);

    await tester.enterText(find.byType(TextField), '/');
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();

    expect(harness.sessions.creates, 1);
    expect(containerOf(tester).read(currentSessionProvider), isNull);
  });

  testWidgets('first send reuses the lookup session instead of creating another', (tester) async {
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
          voiceBridgeProvider.overrideWithValue(FakeVoiceBridge(caps: VoiceCapabilities.none)),
        ],
      ),
    );
    await pumpFrames(tester, 8);

    await tester.enterText(find.byType(TextField), '@');
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();
    expect(harness.sessions.creates, 1);

    await tester.enterText(find.byType(TextField), '你好世界');
    await tester.pump();
    await tester.tap(find.byIcon(AppIcons.send));
    await pumpFrames(tester, 8);

    // Only the lookup session exists; it is now the open conversation.
    expect(harness.sessions.creates, 1);
    expect(containerOf(tester).read(currentSessionProvider), 'new-session');
  });
}
