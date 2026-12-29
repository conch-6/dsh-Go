// Compact model dropdown anchored to the composer pill and the header chip
// (chat screen + new-chat welcome), replacing the full bottom sheet for them.

import 'package:dsh_app/state/models_state.dart';
import 'package:dsh_app/state/read_list_cache.dart';
import 'package:dsh_app/ui/chat/composer.dart';
import 'package:dsh_app/ui/chat/model_sheet.dart';
import 'package:dsh_app/ui/common/sheet_title_bar.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';

import 'support/harness.dart';

const _low = ReasoningEffort('low', 'Low', null);
const _high = ReasoningEffort('high', 'High', null);

const _catalog = ModelCatalog(
  defaultSelection: ModelSelection(provider: 'p1', model: 'm1', reasoningEffort: 'high'),
  routableProviders: ['p1', 'p2'],
  groups: [
    ProviderGroup('p1', 'ChannelOne', [
      ModelInfo(provider: 'p1', id: 'm1', name: 'Alpha-One', efforts: [_low, _high], defaultEffort: 'high'),
      ModelInfo(provider: 'p1', id: 'm2', name: 'Beta-Two', efforts: [_low, _high], defaultEffort: 'high'),
      ModelInfo(provider: 'p1', id: 'm3', name: 'Gamma-Three', efforts: [_low, _high]),
    ]),
    ProviderGroup('p2', 'ChannelTwo', [
      ModelInfo(provider: 'p2', id: 'n1', name: 'Delta-Four'),
    ]),
  ],
  failures: [],
);

const _cardKey = ValueKey('model-dropdown-card');

List<Override> _overrides() => [
  modelCatalogProvider.overrideWith((ref) async => _catalog),
  currentModelCatalogProvider.overrideWith((ref) => _catalog),
  modelListViewProvider.overrideWith((ref) => const ReadListView<ModelCatalog>(value: _catalog)),
];

void main() {
  setUpAll(loadTestFonts);

  testWidgets('composer model pill opens a compact anchored dropdown and picks a model', (tester) async {
    usePhoneView(tester);
    ModelSelection? picked;
    await tester.pumpWidget(
      testApp(
        Scaffold(
          body: Align(
            alignment: Alignment.bottomLeft,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: ComposerModelPill(
                selection: _catalog.defaultSelection,
                onSelected: (m) => picked = m,
              ),
            ),
          ),
        ),
        overrides: _overrides(),
      ),
    );
    await pumpFrames(tester, 4);
    await tester.tap(find.byKey(const ValueKey('composer-model')));
    await pumpFrames(tester, 6);

    expect(find.byKey(_cardKey), findsOneWidget);
    expect(find.byType(SheetTitleBar), findsNothing, reason: 'no bottom sheet title bar');

    final cardRect = tester.getRect(find.byKey(_cardKey));
    final pillRect = tester.getRect(find.byKey(const ValueKey('composer-model')));
    expect(cardRect.width, lessThanOrEqualTo(320));
    expect(cardRect.height, lessThanOrEqualTo(380));
    expect(cardRect.bottom, lessThanOrEqualTo(pillRect.top), reason: 'dropdown sits above the composer pill');

    await tester.tap(find.byKey(const ValueKey('model-option-p1-m2')));
    await pumpFrames(tester, 6);

    expect(picked, isNotNull);
    expect(picked!.provider, 'p1');
    expect(picked!.model, 'm2');
    expect(picked!.reasoningEffort, 'high', reason: 'keeps current effort when supported');
    expect(find.byKey(_cardKey), findsNothing);
  });

  testWidgets('header model chip drops down below itself; search, channel switch and effort pick work', (tester) async {
    usePhoneView(tester);
    ModelSelection? picked;
    await tester.pumpWidget(
      testApp(
        Scaffold(
          body: Align(
            alignment: Alignment.topRight,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: ModelChip(
                selection: _catalog.defaultSelection,
                onSelected: (m) => picked = m,
              ),
            ),
          ),
        ),
        overrides: _overrides(),
      ),
    );
    await pumpFrames(tester, 4);
    await tester.tap(find.byType(ModelChip));
    await pumpFrames(tester, 6);

    expect(find.byKey(_cardKey), findsOneWidget);
    final cardRect = tester.getRect(find.byKey(_cardKey));
    final chipRect = tester.getRect(find.byType(ModelChip));
    expect(cardRect.top, greaterThanOrEqualTo(chipRect.bottom), reason: 'no room above the top bar, so drop below');

    await tester.enterText(find.descendant(of: find.byKey(_cardKey), matching: find.byType(TextField)), 'Beta');
    await pumpFrames(tester, 4);
    expect(find.byKey(const ValueKey('model-option-p1-m2')), findsOneWidget);
    expect(find.byKey(const ValueKey('model-option-p1-m1')), findsNothing);

    await tester.enterText(find.descendant(of: find.byKey(_cardKey), matching: find.byType(TextField)), '');
    await pumpFrames(tester, 4);
    await tester.tap(find.text('ChannelTwo'));
    await pumpFrames(tester, 4);
    expect(find.byKey(const ValueKey('model-option-p2-n1')), findsOneWidget);

    await tester.tap(find.text('低'));
    await pumpFrames(tester, 6);
    expect(picked!.reasoningEffort, 'low');
    expect(find.byKey(_cardKey), findsNothing);
  });

  testWidgets('alwaysOpenFooter shows model pill in a bottom row when empty and unfocused, tap skips keyboard', (tester) async {
    usePhoneView(tester);
    final controller = TextEditingController();
    final focusNode = FocusNode();
    addTearDown(controller.dispose);
    addTearDown(focusNode.dispose);

    await tester.pumpWidget(
      testApp(
        Scaffold(
          body: Align(
            alignment: Alignment.bottomCenter,
            child: Composer(
              controller: controller,
              focusNode: focusNode,
              connected: true,
              running: false,
              onSend: () {},
              onStop: () {},
              alwaysOpenFooter: true,
              footer: ComposerModelPill(selection: _catalog.defaultSelection, onSelected: (_) {}),
            ),
          ),
        ),
        overrides: _overrides(),
      ),
    );
    await pumpFrames(tester, 8);

    final pill = find.byKey(const ValueKey('composer-model'));
    expect(pill, findsOneWidget);
    expect(focusNode.hasFocus, isFalse);
    final fieldRect = tester.getRect(find.byType(TextField));
    final pillRect = tester.getRect(pill);
    expect(fieldRect.bottom, lessThanOrEqualTo(pillRect.top + 1), reason: 'hint on top row, pill on the bottom row');

    await tester.tap(pill);
    await pumpFrames(tester, 6);
    expect(find.byKey(_cardKey), findsOneWidget);
    expect(focusNode.hasFocus, isFalse, reason: 'opening the dropdown must not summon the keyboard');
  });

  testWidgets('dropdown keeps fixed height across channels and reveals the selected model', (tester) async {
    usePhoneView(tester);
    const tallCatalog = ModelCatalog(
      defaultSelection: ModelSelection(provider: 'many', model: 'm15'),
      routableProviders: ['many', 'tiny'],
      groups: [
        ProviderGroup('many', 'Many', [
          for (var i = 0; i < 20; i++) ModelInfo(provider: 'many', id: 'm$i', name: 'Model Number $i'),
        ]),
        ProviderGroup('tiny', 'Tiny', [ModelInfo(provider: 'tiny', id: 't1', name: 'Only One')]),
      ],
      failures: [],
    );
    await tester.pumpWidget(
      testApp(
        Scaffold(
          body: Align(
            alignment: Alignment.bottomLeft,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: ComposerModelPill(
                selection: const ModelSelection(provider: 'many', model: 'm15'),
                onSelected: (_) {},
              ),
            ),
          ),
        ),
        overrides: [
          modelCatalogProvider.overrideWith((ref) async => tallCatalog),
          currentModelCatalogProvider.overrideWith((ref) => tallCatalog),
          modelListViewProvider.overrideWith((ref) => const ReadListView<ModelCatalog>(value: tallCatalog)),
        ],
      ),
    );
    await pumpFrames(tester, 4);
    await tester.tap(find.byKey(const ValueKey('composer-model')));
    await pumpFrames(tester, 8);

    final firstRect = tester.getRect(find.byKey(_cardKey));
    final selectedRow = find.byKey(const ValueKey('model-option-many-m15'));
    expect(selectedRow, findsOneWidget, reason: 'selected model far down the list is scrolled into view');
    final rowRect = tester.getRect(selectedRow);
    expect(rowRect.top, greaterThanOrEqualTo(firstRect.top));
    expect(rowRect.bottom, lessThanOrEqualTo(firstRect.bottom));

    await tester.tap(find.text('Tiny'));
    await pumpFrames(tester, 4);
    final tinyRect = tester.getRect(find.byKey(_cardKey));
    expect(tinyRect.height, firstRect.height, reason: 'card height does not change with channel model count');
  });

  testWidgets('channel chip row auto-scrolls to the selected provider', (tester) async {
    usePhoneView(tester);
    final groups = [
      for (var i = 0; i < 18; i++)
        ProviderGroup('c$i', 'Provider Channel $i', [ModelInfo(provider: 'c$i', id: 'm$i', name: 'Model $i')]),
    ];
    final catalog = ModelCatalog(
      defaultSelection: const ModelSelection(provider: 'c15', model: 'm15'),
      routableProviders: [for (final g in groups) g.id],
      groups: groups,
      failures: const [],
    );
    await tester.pumpWidget(
      testApp(
        Scaffold(
          body: Align(
            alignment: Alignment.bottomLeft,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: ModelChip(
                selection: const ModelSelection(provider: 'c15', model: 'm15'),
                onSelected: (_) {},
              ),
            ),
          ),
        ),
        overrides: [
          modelCatalogProvider.overrideWith((ref) async => catalog),
          currentModelCatalogProvider.overrideWith((ref) => catalog),
          modelListViewProvider.overrideWith((ref) => ReadListView<ModelCatalog>(value: catalog)),
        ],
      ),
    );
    await pumpFrames(tester, 4);
    await tester.tap(find.byType(ModelChip));
    await pumpFrames(tester, 8);

    final cardRect = tester.getRect(find.byKey(_cardKey));
    final chipRect = tester.getRect(find.text('Provider Channel 15'));
    expect(chipRect.left, greaterThanOrEqualTo(cardRect.left));
    expect(chipRect.right, lessThanOrEqualTo(cardRect.right), reason: 'selected channel chip is scrolled into view');
  });

  testWidgets('composer keeps footer row open after input unfocuses', (tester) async {
    usePhoneView(tester);
    final controller = TextEditingController();
    final focusNode = FocusNode();
    await tester.pumpWidget(
      testApp(
        Scaffold(
          body: Align(
            alignment: Alignment.bottomCenter,
            child: Composer(
              controller: controller,
              focusNode: focusNode,
              connected: true,
              running: false,
              onSend: () {},
              onStop: () {},
              alwaysOpenFooter: true,
              footer: const SizedBox(width: 120, height: 30, child: Text('model-pill')),
            ),
          ),
        ),
      ),
    );
    await pumpFrames(tester, 4);
    focusNode.requestFocus();
    await pumpFrames(tester, 6);
    final focusedHeight = tester.getRect(find.byType(Composer)).height;
    focusNode.unfocus();
    await pumpFrames(tester, 8);
    expect(focusNode.hasFocus, isFalse);
    expect(tester.getRect(find.byType(Composer)).height, closeTo(focusedHeight, 0.5));
  });
}
