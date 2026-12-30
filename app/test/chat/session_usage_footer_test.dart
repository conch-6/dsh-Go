import 'package:dsh_app/state/sessions_state.dart';
import 'package:dsh_app/state/usage_state.dart';
import 'package:dsh_app/ui/chat/chat_screen.dart';
import 'package:dsh_app/ui/chat/composer.dart';
import 'package:dsh_app/ui/chat/session_usage_footer.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/harness.dart';

final _sample = SessionUsage.fromProjections(const {
  'sessionStats': {
    'turns': 12,
    'steps': 37,
    'decodeTokens': 152,
    'decodeMs': 2000,
    'llmMs': 62000,
    'toolMs': 3200,
    'ttftMs': 1200,
    'ttftSteps': 3,
  },
  'tokenUsage': {
    'uncachedInputTokens': 3000,
    'cacheReadTokens': 95000,
    'cacheWriteTokens': 2000,
    'outputTokens': 57000,
  },
});

Widget _app(SessionUsage usage, {double width = 366}) => testApp(
  Scaffold(
    body: Align(
      alignment: Alignment.bottomCenter,
      child: SizedBox(width: width, child: const SessionUsageFooter(sessionId: 's')),
    ),
  ),
  overrides: [sessionUsageProvider.overrideWith2((id) => FakeUsage(id, usage))],
);

void main() {
  setUpAll(loadTestFonts);

  test('uses only sampled steps and decoded tokens for the averages', () {
    expect(_sample.steps, 37);
    expect(_sample.tokensPerSecond, 76);
    expect(_sample.meanFirstTokenMs, 400);
    expect(_sample.input + _sample.output, 157000);
    final empty = SessionUsage.fromProjections(const {
      'sessionStats': {'ttftSteps': 0, 'ttftMs': 0, 'decodeMs': 0, 'decodeTokens': 0},
    });
    expect(empty.tokensPerSecond, isNull);
    expect(empty.meanFirstTokenMs, isNull);
  });

  testWidgets('the footer sits outside the composer and follows session switches', (tester) async {
    usePhoneView(tester);
    mockClipboard(tester);
    final harness = ChatHarness(session: 'a', usage: {
      'a': _sample,
      'b': const SessionUsage(turns: 1, steps: 2),
    });
    await tester.pumpWidget(testApp(const ChatScreen(), overrides: harness.overrides));
    await pumpFrames(tester);
    final footer = find.byType(SessionUsageFooter);
    final editor = find.byType(Composer);
    expect(find.descendant(of: editor, matching: footer), findsNothing);
    expect(tester.getTopLeft(footer).dy, greaterThanOrEqualTo(tester.getBottomLeft(editor).dy));
    expect(find.text('12 轮 37 步 · 76 tok/s'), findsOneWidget);
    final container = ProviderScope.containerOf(tester.element(find.byType(ChatScreen)), listen: false);
    container.read(currentSessionProvider.notifier).select('b');
    await pumpFrames(tester);
    expect(find.text('1 轮 2 步'), findsOneWidget);
    expect(find.textContaining('157K tok'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('each reading opens its own whole-session details above the footer', (tester) async {
    usePhoneView(tester);
    await tester.pumpWidget(_app(_sample));
    final activity = find.text('12 轮 37 步 · 76 tok/s');
    final usage = find.text('157K tok · 缓存命中 95%');
    expect(tester.getCenter(activity).dy, closeTo(tester.getCenter(usage).dy, 1));
    await tester.tap(activity);
    await pumpFrames(tester);
    expect(find.text('会话统计'), findsOneWidget);
    expect(find.text('1 分 2 秒'), findsOneWidget);
    expect(find.text('3.2 秒'), findsOneWidget);
    expect(find.text('0.4 秒'), findsOneWidget);
    expect(find.text('76 tok/s'), findsOneWidget);
    expect(find.text('Token 用量'), findsNothing);
    expect(tester.getBottomLeft(find.text('会话统计')).dy, lessThan(tester.getTopLeft(activity).dy));

    await tester.tapAt(const Offset(20, 80));
    await pumpFrames(tester);
    expect(find.text('会话统计'), findsNothing);
    await tester.tap(usage);
    await pumpFrames(tester);
    expect(find.text('Token 用量'), findsOneWidget);
    for (final value in ['157,000 tok', '95%', '3,000 tok', '95,000 tok', '2,000 tok', '57,000 tok']) {
      expect(find.text(value), findsOneWidget);
    }
    await tester.binding.handlePopRoute();
    await pumpFrames(tester);
    expect(find.text('Token 用量'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('narrow screens scale both readings together with no clipping or ellipsis', (tester) async {
    usePhoneView(tester);
    await tester.pumpWidget(
      _app(
        const SessionUsage(turns: 1234, steps: 56789, tokensPerSecond: 1234, cacheRead: 999999, uncachedInput: 1),
        width: 255,
      ),
    );
    final left = find.text('1234 轮 56789 步 · 1234 tok/s');
    final right = find.text('1M tok · 缓存命中 99.9999%');
    final bounds = tester.getRect(find.byType(SessionUsageFooter));
    for (final reading in [left, right]) {
      final text = tester.widget<Text>(reading);
      expect(text.overflow, isNot(TextOverflow.ellipsis));
      expect(bounds.contains(tester.getTopLeft(reading)), isTrue);
      expect(bounds.contains(tester.getBottomRight(reading)), isTrue);
    }
    expect(tester.getCenter(left).dy, closeTo(tester.getCenter(right).dy, 1));
    await tester.tap(right);
    await pumpFrames(tester);
    expect(find.text('1,000,000 tok'), findsOneWidget);
    expect(find.text('缓存写入'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('no samples reserve no space', (tester) async {
    await tester.pumpWidget(_app(SessionUsage.empty));
    expect(tester.getSize(find.byType(SessionUsageFooter)).height, 0);
  });

  testWidgets('output alone shows no invented input hit rate or steps', (tester) async {
    await tester.pumpWidget(_app(const SessionUsage(output: 12)));
    expect(find.text('12 tok'), findsOneWidget);
    expect(find.textContaining('缓存命中'), findsNothing);
    expect(find.textContaining('步'), findsNothing);
  });

  testWidgets('inconsistent negative input from a remote host cannot produce a hit rate', (tester) async {
    await tester.pumpWidget(_app(const SessionUsage(uncachedInput: -1, cacheRead: 20)));
    expect(find.textContaining('缓存命中'), findsNothing);
  });
}
