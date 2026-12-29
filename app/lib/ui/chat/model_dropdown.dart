// SPDX-FileCopyrightText: 2026 CikeSeven
// SPDX-License-Identifier: MIT
// See THIRD_PARTY_NOTICES.md.

import 'dart:math' as math;

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../state/models_state.dart';
import '../common/segmented_pill.dart';
import '../providers/providers_page.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';
import 'model_sheet.dart' show effortLabel, shortModelName;

/// 模型胶囊的小下拉框:贴在胶囊上方(顶部胶囊上方放不下时放下方),
/// 点模型或思考深度立即生效并收起;点外部或返回键收起。
Future<void> showModelDropdown(
  BuildContext context, {
  required ModelSelection? current,
  required ValueChanged<ModelSelection> onSelected,
}) {
  final anchorBox = context.findRenderObject();
  if (anchorBox is! RenderBox || !anchorBox.hasSize) return Future.value();
  final navigator = Navigator.of(context, rootNavigator: true);
  final overlayBox = navigator.overlay?.context.findRenderObject();
  if (overlayBox is! RenderBox) return Future.value();
  final origin = anchorBox.localToGlobal(Offset.zero, ancestor: overlayBox);
  final anchorRect = origin & anchorBox.size;
  final themes = InheritedTheme.capture(from: context, to: navigator.context);
  final reduced = AppMotion.reduced(context);

  return navigator.push<void>(
    PageRouteBuilder<void>(
      opaque: false,
      barrierDismissible: true,
      barrierColor: Colors.transparent,
      barrierLabel: MaterialLocalizations.of(context).scrimLabel,
      transitionDuration: reduced ? Duration.zero : const Duration(milliseconds: 150),
      reverseTransitionDuration: reduced ? Duration.zero : const Duration(milliseconds: 110),
      pageBuilder: (pageContext, _, _) {
        final size = MediaQuery.sizeOf(pageContext);
        final viewPadding = MediaQuery.viewPaddingOf(pageContext);
        final bottomInset = MediaQuery.viewInsetsOf(pageContext).bottom;
        final width = math.min(320.0, size.width - 24);
        final left = math.max(12.0, math.min(anchorRect.left, size.width - width - 12));
        final spaceAbove = anchorRect.top - viewPadding.top - 16;
        final spaceBelow = size.height - bottomInset - anchorRect.bottom - viewPadding.bottom - 12;
        final above = spaceAbove >= 240 || spaceAbove >= spaceBelow;
        final maxHeight = math.max(150.0, math.min(380.0, above ? spaceAbove : spaceBelow));

        Widget card = SizedBox(
          width: width,
          height: maxHeight,
          child: _ModelDropdownCard(current: current, onSelected: onSelected),
        );
        card = themes.wrap(card);

        return Stack(
          children: [
            Positioned(
              left: left,
              top: above ? null : anchorRect.bottom + 6,
              bottom: above ? size.height - anchorRect.top + 6 : null,
              child: card,
            ),
          ],
        );
      },
      transitionsBuilder: (context, animation, _, child) => FadeTransition(
        opacity: CurvedAnimation(parent: animation, curve: Curves.easeOut),
        child: child,
      ),
    ),
  );
}

class _ModelDropdownCard extends ConsumerStatefulWidget {
  const _ModelDropdownCard({required this.current, required this.onSelected});

  final ModelSelection? current;
  final ValueChanged<ModelSelection> onSelected;

  @override
  ConsumerState<_ModelDropdownCard> createState() => _ModelDropdownCardState();
}

class _ModelDropdownCardState extends ConsumerState<_ModelDropdownCard> {
  static const _rowExtent = 42.0;

  late ModelSelection? _selection = widget.current;
  late final TextEditingController _search = TextEditingController();
  final ScrollController _listController = ScrollController();
  final Map<String, GlobalKey> _chipKeys = {};
  bool _didRevealSelected = false;
  String? _lastRevealedChannel;

  /// The channel being browsed; null follows the selected model's.
  String? _channel;

  @override
  void initState() {
    super.initState();
    _channel = _selection?.provider;
  }

  @override
  void dispose() {
    _listController.dispose();
    _search.dispose();
    super.dispose();
  }

  void _revealSelectedLater(List<ModelInfo> models) {
    if (_didRevealSelected) return;
    _didRevealSelected = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_listController.hasClients) return;
      final index = models.indexWhere((m) => m.provider == _selection?.provider && m.id == _selection?.model);
      if (index < 0) return;
      final pos = _listController.position;
      final target = math.max(0.0, math.min(pos.maxScrollExtent, index * _rowExtent - pos.viewportDimension / 2 + _rowExtent / 2));
      _listController.jumpTo(target);
    });
  }

  void _revealChannelLater(String channelId) {
    if (_lastRevealedChannel == channelId) return;
    _lastRevealedChannel = channelId;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final targetContext = (_chipKeys[channelId] ??= GlobalKey()).currentContext;
      if (targetContext != null) Scrollable.ensureVisible(targetContext, alignment: 0.5);
    });
  }

  void _pickModel(ModelInfo model) {
    final view = ref.read(modelListViewProvider);
    if (view.readOnly) return;
    final available = findModel(view.value, ModelSelection(provider: model.provider, model: model.id));
    if (available == null) return;
    final keep = _selection?.reasoningEffort;
    final next = ModelSelection(
      provider: model.provider,
      model: model.id,
      reasoningEffort: available.efforts.any((e) => e.id == keep) ? keep : startingEffort(available),
    );
    widget.onSelected(next);
    Navigator.of(context, rootNavigator: true).pop();
  }

  void _pickEffort(ModelInfo model, String effort) {
    final view = ref.read(modelListViewProvider);
    if (view.readOnly || !model.efforts.any((e) => e.id == effort)) return;
    final current = _selection;
    final next = ModelSelection(
      provider: model.provider,
      model: model.id,
      reasoningEffort: effort,
    );
    if (current?.model != next.model || current?.provider != next.provider || current?.reasoningEffort != effort) {
      widget.onSelected(next);
    }
    Navigator.of(context, rootNavigator: true).pop();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final catalogAsync = ref.watch(modelCatalogProvider);
    final view = ref.watch(modelListViewProvider);
    final catalog = view.value;
    final readOnly = view.readOnly;

    Widget body;
    if (catalog == null) {
      body = Center(
        child: catalogAsync.hasError
            ? Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(l10n.viewModelLoadFailed, style: theme.textTheme.bodySmall),
                  TextButton(
                    onPressed: () => ref.invalidate(modelCatalogProvider),
                    child: Text(l10n.commonRetry),
                  ),
                ],
              )
            : const SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2)),
      );
    } else {
      final groups = [for (final group in catalog.groups) if (group.models.isNotEmpty) group];
      if (groups.isEmpty) {
        body = Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(l10n.viewModelNone, style: theme.textTheme.bodySmall),
              TextButton(
                onPressed: () {
                  final navigator = Navigator.of(context, rootNavigator: true);
                  navigator.pop();
                  navigator.push(MaterialPageRoute<void>(builder: (_) => const ProvidersPage()));
                },
                child: Text(l10n.viewModelManageProviders),
              ),
            ],
          ),
        );
      } else {
        final selectedModel = findModel(catalog, _selection);
        final shown = groups.firstWhere(
          (g) => g.id == _channel,
          orElse: () => groups.firstWhere((g) => g.id == selectedModel?.provider, orElse: () => groups.first),
        );
        final query = _search.text.trim().toLowerCase();
        final models = [
          for (final m in shown.models)
            if (query.isEmpty || m.name.toLowerCase().contains(query) || m.id.toLowerCase().contains(query)) m,
        ];
        final efforts = selectedModel?.efforts ?? const <ReasoningEffort>[];
        final currentEffort = _selection?.reasoningEffort ?? selectedModel?.defaultEffort ?? (efforts.isEmpty ? null : efforts.first.id);

        _revealSelectedLater(models);
        _revealChannelLater(shown.id);
        body = Column(
          mainAxisSize: MainAxisSize.max,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
              child: SizedBox(
                height: 36,
                child: TextField(
                  controller: _search,
                  onChanged: (_) => setState(() {}),
                  style: theme.textTheme.bodyMedium?.copyWith(fontSize: 13.5),
                  decoration: InputDecoration(
                    isDense: true,
                    hintText: MaterialLocalizations.of(context).searchFieldLabel,
                    hintStyle: TextStyle(fontSize: 13, color: colors.onSurfaceVariant),
                    prefixIcon: Icon(AppIcons.search, size: 17, color: colors.onSurfaceVariant),
                    prefixIconConstraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                    filled: true,
                    fillColor: colors.onSurface.withValues(alpha: 0.05),
                    contentPadding: const EdgeInsets.symmetric(horizontal: 10),
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
                    enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
                    focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
                  ),
                ),
              ),
            ),
            if (groups.length > 1)
              SizedBox(
                height: 30,
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: Row(
                    children: [
                      for (final (i, g) in groups.indexed) ...[
                        if (i > 0) const SizedBox(width: 6),
                        Semantics(
                          key: _chipKeys.putIfAbsent(g.id, GlobalKey.new),
                          button: true,
                          selected: g.id == shown.id,
                          label: g.name,
                          excludeSemantics: true,
                          child: InkWell(
                            onTap: () => setState(() => _channel = g.id),
                            borderRadius: BorderRadius.circular(999),
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 11),
                              alignment: Alignment.center,
                              decoration: ShapeDecoration(
                                color: g.id == shown.id ? colors.primary.withValues(alpha: 0.13) : colors.onSurface.withValues(alpha: 0.05),
                                shape: const StadiumBorder(),
                              ),
                              child: Text(
                                g.name,
                                style: TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: g.id == shown.id ? FontWeight.w600 : FontWeight.w400,
                                  color: g.id == shown.id ? colors.primary : colors.onSurfaceVariant,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            const SizedBox(height: 6),
            Flexible(
              child: models.isEmpty
                  ? Center(
                      child: Text(l10n.viewModelNone, textAlign: TextAlign.center, style: theme.textTheme.bodySmall),
                    )
                  : ListView.builder(
                      controller: _listController,
                      itemExtent: _rowExtent,
                      padding: const EdgeInsets.fromLTRB(6, 0, 6, 6),
                      itemCount: models.length,
                      itemBuilder: (context, i) {
                        final model = models[i];
                        final isSelected = model.provider == _selection?.provider && model.id == _selection?.model;
                        return Padding(
                          padding: const EdgeInsets.symmetric(vertical: 1),
                          child: InkWell(
                            key: ValueKey('model-option-${model.provider}-${model.id}'),
                            onTap: readOnly ? null : () => _pickModel(model),
                            borderRadius: BorderRadius.circular(11),
                            child: Container(
                              height: 40,
                              padding: const EdgeInsets.symmetric(horizontal: 10),
                              decoration: BoxDecoration(
                                color: isSelected ? colors.primary.withValues(alpha: 0.09) : Colors.transparent,
                                borderRadius: BorderRadius.circular(11),
                              ),
                              child: Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      shortModelName(model.name),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: theme.textTheme.bodyMedium?.copyWith(
                                        fontSize: 14,
                                        fontWeight: isSelected ? FontWeight.w600 : FontWeight.w400,
                                        color: colors.onSurface,
                                      ),
                                    ),
                                  ),
                                  if (isSelected) ...[
                                    const SizedBox(width: 8),
                                    Icon(AppIcons.selected, size: 17, color: colors.primary),
                                  ],
                                ],
                              ),
                            ),
                          ),
                        );
                      },
                    ),
            ),
            if (selectedModel != null && efforts.length >= 2 && currentEffort != null) ...[
              Divider(height: 1, thickness: 1, color: colors.outlineVariant.withValues(alpha: 0.4)),
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(left: 2, bottom: 6),
                      child: Text(l10n.viewModelEffort, style: theme.textTheme.labelSmall?.copyWith(color: colors.onSurfaceVariant)),
                    ),
                    SegmentedPill<String>(
                      height: 32,
                      segments: [for (final e in efforts) PillSegment(e.id, effortLabel(e.id, e.name))],
                      selected: currentEffort,
                      onChanged: readOnly ? null : (effort) => _pickEffort(selectedModel, effort),
                    ),
                  ],
                ),
              ),
            ],
          ],
        );
      }
    }

    return Material(
      key: const ValueKey('model-dropdown-card'),
      color: colors.surface,
      elevation: 8,
      shadowColor: Colors.black.withValues(alpha: 0.18),
      borderRadius: BorderRadius.circular(18),
      clipBehavior: Clip.antiAlias,
      child: body,
    );
  }
}
