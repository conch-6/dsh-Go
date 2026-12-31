import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/ui/chat/chat_screen.dart';
import 'package:dsh_app/ui/chat/fullscreen_draft.dart';
import 'package:dsh_app/ui/chat/widgets/attachments.dart';
import 'package:dsh_app/ui/chat/widgets/user_bubble.dart';
import 'package:dsh_app/ui/theme/app_icons.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/harness.dart';

Future<TextField> _chat(WidgetTester tester) async {
  usePhoneView(tester);
  final harness = ChatHarness(session: 's1');
  await tester.pumpWidget(testApp(const ChatScreen(), overrides: harness.overrides));
  await pumpFrames(tester);
  await tester.enterText(find.byType(TextField), '草稿');
  await pumpFrames(tester);
  return tester.widget<TextField>(find.byType(TextField));
}

void main() {
  setUpAll(loadTestFonts);

  testWidgets('outside touch unfocuses without swallowing the tap', (tester) async {
    final field = await _chat(tester);
    expect(field.focusNode!.hasFocus, isTrue);
    await tester.tapAt(tester.getCenter(find.byType(ChatScreen)));
    await pumpFrames(tester);
    expect(field.focusNode!.hasFocus, isFalse);
    await tester.tap(find.byType(TextField));
    await pumpFrames(tester);
    await tester.tap(find.byType(AttachButton));
    await pumpFrames(tester);
    expect(field.focusNode!.hasFocus, isFalse);
    expect(find.text(appL10n.chatGallery), findsOneWidget);
    expect(field.controller!.text, '草稿');
  });

  testWidgets('resizing the IME keeps focus; dismissing it releases focus', (tester) async {
    final field = await _chat(tester);
    for (final inset in [480.0, 240.0, 0.0]) {
      tester.view.viewInsets = FakeViewPadding(bottom: inset);
      await pumpFrames(tester);
      expect(field.focusNode!.hasFocus, inset > 0);
    }
    expect(field.controller!.text, '草稿');
  });

  testWidgets('fourth visual line exposes the same editor and shrinking hides the key', (tester) async {
    final field = await _chat(tester);
    final input = field.controller!;
    final expand = find.byIcon(AppIcons.fullscreen);
    input.text = '一\n二\n三';
    await pumpFrames(tester);
    expect(expand, findsNothing);
    input.value = const TextEditingValue(text: '一\n二\n三\n四', selection: TextSelection.collapsed(offset: 3));
    await pumpFrames(tester);
    expect(expand, findsOneWidget);
    await tester.tap(expand);
    await pumpFrames(tester);
    expect(find.byType(FullscreenDraft), findsOneWidget);
    expect(tester.widget<TextField>(find.byType(TextField)).controller, same(input));
    expect(input.selection.extentOffset, 3);
    await tester.tap(find.descendant(of: find.byType(FullscreenDraft), matching: find.text(appL10n.commonEdit)));
    await pumpFrames(tester);
    expect(field.focusNode!.hasFocus, isFalse);
    expect(find.byType(FullscreenDraft), findsOneWidget);
    await tester.enterText(find.byType(TextField), '改好了');
    await tester.tap(find.text(appL10n.commonDone));
    await pumpFrames(tester);
    expect(input.text, '改好了');
    expect(expand, findsNothing);
    input.text = List.filled(120, '自动换行').join();
    await pumpFrames(tester);
    expect(expand, findsOneWidget);
    input.clear();
    await pumpFrames(tester);
    expect(expand, findsNothing);
  });

  for (final nearTop in [true, false]) {
    testWidgets('floating prompt actions sit ${nearTop ? 'below' : 'above'} the text bubble', (tester) async {
      usePhoneView(tester);
      final quotes = <String>[];
      await tester.pumpWidget(
        testApp(
          Scaffold(
            body: Stack(
              children: [
                Positioned(
                  top: nearTop ? 32 : 420,
                  right: 24,
                  width: 300,
                  child: UserBubble(
                    text: '正文',
                    attachments: nearTop ? null : const SizedBox(height: 100),
                    onQuote: quotes.add,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      final bubble = tester.getRect(find.ancestor(of: find.text('正文'), matching: find.byType(DecoratedBox)).first);
      await tester.longPress(find.text('正文'));
      await pumpFrames(tester);
      final copy = tester.getRect(find.widgetWithText(TextButton, '复制'));
      final select = tester.getRect(find.widgetWithText(TextButton, '选择文字'));
      expect(nearTop ? copy.top - bubble.bottom : bubble.top - copy.bottom, inInclusiveRange(4, 16));
      expect(select.right, closeTo(bubble.right, 8));
      expect(copy.top, select.top);
      await tester.tapAt(const Offset(12, 300));
      await pumpFrames(tester);
      expect(find.text('复制'), findsNothing);
      expect(quotes, isEmpty);
    });
  }

  testWidgets('floating prompt actions stay near the press on a screen-high prompt with the keyboard up', (tester) async {
    usePhoneView(tester);
    tester.view.viewInsets = const FakeViewPadding(bottom: 600);
    final text = List.filled(80, '长消息正文').join('\n');
    await tester.pumpWidget(testApp(Scaffold(body: SingleChildScrollView(child: UserBubble(text: text)))));
    final press = Offset(tester.getCenter(find.text(text)).dx, 460);
    await tester.longPressAt(press);
    await pumpFrames(tester);
    final copy = tester.getRect(find.widgetWithText(TextButton, '复制').hitTestable());
    expect(press.dy - copy.bottom, inInclusiveRange(4, 24));
    expect(copy.left, greaterThanOrEqualTo(8));
    expect(find.text('选择文字').hitTestable(), findsOneWidget);
    expect(find.text('引用'), findsNothing);
    await tester.binding.handlePopRoute();
    await pumpFrames(tester);
    expect(find.text('复制'), findsNothing);
  });

  testWidgets('a prompt opens only three app actions and quotes its own body', (tester) async {
    usePhoneView(tester);
    final quotes = <String>[];
    await tester.pumpWidget(testApp(Scaffold(body: Center(
      child: UserBubble(text: '> 上一段\n\n正文', onQuote: quotes.add, onEdit: () {}),
    ))));
    await tester.longPress(find.text('正文'));
    await pumpFrames(tester);
    expect(find.byType(TextSelectionToolbarTextButton), findsNothing);
    for (final label in ['复制', '引用', '选择文字']) {
      expect(find.text(label), findsOneWidget);
    }
    for (final label in ['编辑后重发', '分享', '更多']) {
      expect(find.text(label), findsNothing);
    }
    await tester.tap(find.text('引用'));
    await pumpFrames(tester);
    expect(quotes, ['正文']);
  });
}
