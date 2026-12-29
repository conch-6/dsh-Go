import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../theme/theme.dart';
import 'sheet_navigator.dart';
import '../theme/app_icons.dart';

/// 贴着触发控件弹出的小下拉框卡片:高度随内容收缩(封顶 [maxHeight]),
/// 点外部或返回键收起,透明遮罩、不触发输入法、不自动聚焦输入框。
/// [context] 必须是触发按钮自身的 context(需要时外面包一层 Builder)。
Future<T?> showAnchorDropdown<T>(
  BuildContext context, {
  required WidgetBuilder builder,
  double width = 268,
  double maxHeight = 360,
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

  return navigator.push<T>(
    PageRouteBuilder<T>(
      opaque: false,
      barrierDismissible: true,
      barrierColor: Colors.transparent,
      barrierLabel: MaterialLocalizations.of(context).scrimLabel,
      transitionDuration: reduced ? Duration.zero : const Duration(milliseconds: 130),
      reverseTransitionDuration: reduced ? Duration.zero : const Duration(milliseconds: 100),
      pageBuilder: (pageContext, _, _) {
        final size = MediaQuery.sizeOf(pageContext);
        final viewPadding = MediaQuery.viewPaddingOf(pageContext);
        final bottomInset = MediaQuery.viewInsetsOf(pageContext).bottom;
        final cardWidth = math.min(width, size.width - 24);
        final left = math.max(12.0, math.min(anchorRect.left, size.width - cardWidth - 12));
        final spaceAbove = anchorRect.top - viewPadding.top - 16;
        final spaceBelow = size.height - bottomInset - anchorRect.bottom - viewPadding.bottom - 12;
        final above = spaceAbove >= 180 || spaceAbove >= spaceBelow;
        final available = math.max(120.0, above ? spaceAbove : spaceBelow);
        final cap = math.min(maxHeight, available);

        final card = themes.wrap(
          Material(
            color: Theme.of(pageContext).colorScheme.surface,
            elevation: 8,
            shadowColor: Colors.black.withValues(alpha: 0.18),
            borderRadius: BorderRadius.circular(16),
            clipBehavior: Clip.antiAlias,
            child: SizedBox(
              width: cardWidth,
              child: ConstrainedBox(
                constraints: BoxConstraints(maxHeight: cap),
                child: builder(pageContext),
              ),
            ),
          ),
        );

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

/// 下拉框顶部的小标题(比弹层的 SheetTitleBar 矮得多);内部导航有上一页时带返回键。
class DropdownTitleBar extends StatelessWidget {
  const DropdownTitleBar(this.title, {super.key});

  final String title;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final sheetNav = SheetNavigator.maybeOf(context);
    final canBack = sheetNav?.canPop ?? false;
    return Padding(
      padding: EdgeInsets.fromLTRB(canBack ? 4 : 14, 6, 12, 2),
      child: Row(
        children: [
          if (canBack) ...[
            IconButton(
              onPressed: sheetNav!.pop,
              icon: Icon(AppIcons.back, size: 16, color: colors.onSurfaceVariant),
              visualDensity: VisualDensity.compact,
              constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
              padding: EdgeInsets.zero,
            ),
            const SizedBox(width: 2),
          ],
          Expanded(
            child: Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: colors.onSurface),
            ),
          ),
        ],
      ),
    );
  }
}

/// 下拉框里的分组小标签。
class DropdownGroupLabel extends StatelessWidget {
  const DropdownGroupLabel(this.label, {super.key});

  final String label;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 7, 14, 3),
      child: Text(
        label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w500, color: colors.onSurfaceVariant),
      ),
    );
  }
}

class DropdownDivider extends StatelessWidget {
  const DropdownDivider({super.key});

  @override
  Widget build(BuildContext context) {
    return Divider(
      height: 9,
      thickness: 1,
      indent: 12,
      endIndent: 12,
      color: Theme.of(context).colorScheme.outlineVariant.withValues(alpha: 0.45),
    );
  }
}

/// 下拉框里的紧凑选项行:单行最低 38、带副标题最低 50,左右各 12。
class DropdownRow extends StatelessWidget {
  const DropdownRow({
    super.key,
    this.icon,
    this.leading,
    this.title,
    required this.onTap,
    this.subtitle,
    this.subtitleMaxLines = 1,
    this.meta,
    this.trailing,
    this.selected = false,
    this.enabled = true,
    this.chevron = false,
    this.semanticsLabel,
    this.onLongPress,
  }) : assert(title != null || semanticsLabel != null);

  final IconData? icon;
  final Widget? leading;
  final String? title;
  final String? subtitle;
  final int subtitleMaxLines;
  final String? meta;
  final Widget? trailing;
  final bool selected;
  final bool enabled;
  final bool chevron;
  final String? semanticsLabel;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final hasSubtitle = subtitle != null && subtitle!.isNotEmpty;
    final glyph = leading ??
        (icon == null ? null : Icon(icon, size: 17, color: enabled ? colors.onSurfaceVariant : colors.onSurface.withValues(alpha: 0.38)));

    final children = <Widget>[
      if (glyph != null) ...[
        SizedBox(width: 24, child: Center(child: glyph)),
        const SizedBox(width: 6),
      ],
      Expanded(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (title != null)
              Text(
                title!,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodyMedium?.copyWith(
                  fontSize: 13.5,
                  height: 1.3,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                  color: enabled ? colors.onSurface : colors.onSurface.withValues(alpha: 0.38),
                ),
              ),
            if (hasSubtitle)
              Text(
                subtitle!,
                maxLines: subtitleMaxLines,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 11.5, height: 1.35, color: colors.onSurfaceVariant),
              ),
          ],
        ),
      ),
    ];

    final tail = <Widget>[
      if (meta != null && meta!.isNotEmpty)
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 104),
          child: Text(
            meta!,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 12, color: colors.onSurfaceVariant),
          ),
        ),
      if (trailing != null) ...[
        if (meta != null && meta!.isNotEmpty) const SizedBox(width: 4),
        trailing!,
      ] else if (selected) ...[
        if (meta != null && meta!.isNotEmpty) const SizedBox(width: 6),
        Icon(AppIcons.selected, size: 16, color: colors.primary),
      ] else if (chevron) ...[
        const SizedBox(width: 2),
        Icon(AppIcons.disclosure, size: 14, color: colors.onSurfaceVariant),
      ],
    ];
    if (tail.isNotEmpty) {
      children.add(const SizedBox(width: 8));
      children.add(Row(mainAxisSize: MainAxisSize.min, children: tail));
    }

    Widget row = Material(
      type: MaterialType.transparency,
      child: InkWell(
        onTap: enabled ? onTap : null,
        onLongPress: enabled ? onLongPress : null,
        borderRadius: BorderRadius.circular(10),
        child: Container(
          constraints: BoxConstraints(minHeight: hasSubtitle ? 50 : 38),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          decoration: BoxDecoration(
            color: selected ? colors.primary.withValues(alpha: 0.09) : Colors.transparent,
            borderRadius: BorderRadius.circular(10),
          ),
          child: Row(children: children),
        ),
      ),
    );

    if (semanticsLabel != null) {
      row = Semantics(
        button: true,
        selected: selected,
        enabled: enabled,
        label: semanticsLabel,
        onTap: enabled ? onTap : null,
        excludeSemantics: true,
        child: row,
      );
    } else {
      row = Semantics(button: onTap != null, selected: selected, enabled: enabled, child: row);
    }
    return Padding(padding: const EdgeInsets.symmetric(horizontal: 6), child: row);
  }
}
