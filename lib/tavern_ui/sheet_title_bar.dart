// The title row of the sheet skeleton: title on the left, a round close key
// on the right, both centred on one line, 20 in from the sheet's sides like
// the content below it.
//
// 从 dsh-go `ui/common/sheet_title_bar.dart` 搬入，只裁掉两处外部依赖：
//  - 文案原走 `context.l10n.commonBack / commonClose`，这里改成入参（默认中文）；
//  - 图标原走 `AppIcons.back / close`，这里换成 Material 的同义图标。

import 'package:flutter/material.dart';

import 'sheet_dismissal.dart';
import 'sheet_navigator.dart';
import 'theme/semantic_colors.dart';

/// Shared title row. Draggable sheets use their handle for dismissal;
/// button-only and standalone headers keep the close key. The title has
/// mirrored insets when no trailing controls remain.
class SheetTitleBar extends StatelessWidget {
  const SheetTitleBar(
    this.title, {
    super.key,
    this.onClose,
    this.actions = const [],
    this.maxLines = 1,
    this.backLabel = '返回',
    this.closeLabel = '关闭',
  });

  final String title;
  final List<Widget> actions;

  /// Defaults to popping the sheet's route.
  final VoidCallback? onClose;

  /// One line, cut with an ellipsis, by default. More (null: any number)
  /// wraps instead — a question that must be read whole — and the keys line
  /// up with the first line.
  final int? maxLines;

  /// 返回键与关闭键的无障碍文案（原 `l10n.commonBack` / `l10n.commonClose`）。
  final String backLabel;
  final String closeLabel;

  /// 弹层内容的左右内缩。
  static const inset = 20.0;

  /// 圆键看得见的直径与可点范围。
  static const keySize = 32.0;
  static const _hit = 44.0;
  static const _slack = (_hit - keySize) / 2;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final sheet = SheetNavigator.maybeOf(context);
    final canGoBack = sheet?.canPop ?? false;
    final close = SheetDismissScope.of(context) == SheetDismissal.button;
    final trailing = close || actions.isNotEmpty;
    final style = theme.textTheme.titleLarge;
    final wraps = maxLines != 1;
    // Wrapping: the first line's centre and the keys' centre on one level.
    var titleTop = 0.0;
    var keyTop = 0.0;
    if (wraps) {
      final line = _lineHeight(context, style);
      titleTop = ((_hit - line) / 2).clamp(0.0, double.infinity);
      keyTop = ((line - _hit) / 2).clamp(0.0, double.infinity);
    }
    Widget key(Widget child) => child.withTopInset(keyTop);
    return Padding(
      padding: EdgeInsets.fromLTRB(canGoBack ? inset - _slack : inset, 0, trailing ? inset - _slack : inset, 8),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: _hit),
        child: Row(
          crossAxisAlignment: wraps ? CrossAxisAlignment.start : CrossAxisAlignment.center,
          children: [
            if (canGoBack) ...[
              key(SheetIconButton(icon: Icons.arrow_back, tooltip: backLabel, onPressed: sheet!.pop)),
              const SizedBox(width: 4),
            ],
            Expanded(
              child: Semantics(
                header: true,
                child: Text(title, maxLines: maxLines, overflow: wraps ? null : TextOverflow.ellipsis, style: style),
              ).withTopInset(titleTop),
            ),
            if (trailing) const SizedBox(width: 8),
            // Keys sit box to box: the 44 hit areas touch, so the 32 circles
            // are 12 apart.
            for (final action in actions) key(action),
            if (close)
              key(
                SheetIconButton(
                  icon: Icons.close,
                  tooltip: closeLabel,
                  onPressed: onClose ?? () => Navigator.of(context).maybePop(),
                ),
              ),
          ],
        ),
      ),
    );
  }

  /// One line of [style] as [Text] lays it out here.
  static double _lineHeight(BuildContext context, TextStyle? style) {
    final base = DefaultTextStyle.of(context);
    final painter = TextPainter(
      text: TextSpan(text: '国A', style: base.style.merge(style)),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
      textHeightBehavior: base.textHeightBehavior,
      maxLines: 1,
    )..layout();
    final height = painter.height;
    painter.dispose();
    return height;
  }
}

extension on Widget {
  /// Pushed down by [top]; itself when that is zero (the one-line title bar).
  Widget withTopInset(double top) => top == 0
      ? this
      : Padding(
          padding: EdgeInsets.only(top: top),
          child: this,
        );
}

/// 弹层标题行里的圆钮:32 的淡色圆 + 18 的图标,点击区 44。
class SheetIconButton extends StatelessWidget {
  const SheetIconButton({super.key, required this.icon, required this.tooltip, required this.onPressed});

  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final dark = scheme.brightness == Brightness.dark;
    return Tooltip(
      message: tooltip,
      child: Semantics(
        button: true,
        enabled: onPressed != null,
        label: tooltip,
        onTap: onPressed,
        excludeSemantics: true,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onPressed,
          child: SizedBox.square(
            dimension: 44,
            child: Center(
              child: DecoratedBox(
                decoration: ShapeDecoration(
                  color: scheme.onSurface.withValues(alpha: dark ? 0.10 : 0.06),
                  shape: const CircleBorder(),
                ),
                child: SizedBox.square(
                  dimension: SheetTitleBar.keySize,
                  child: Icon(icon, size: 18, color: scheme.onSurfaceVariant),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 弹层里的分组小标题:**小而淡**,与页面、SheetGroup 的组标题同一种字
/// ([groupTitleStyle]),比内容边再进 8,离下面的内容 8。
///
/// ```
///   思考深度              ← inset + 8
///   ((  不思考 ) 低  高  最高 )   ← inset
/// ```
class SheetSectionLabel extends StatelessWidget {
  const SheetSectionLabel(this.text, {super.key, this.inset = SheetTitleBar.inset});

  final String text;

  /// The content's side inset the label sits 8 inside of.
  final double inset;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.fromLTRB(inset + 8, 4, inset + 8, 8),
      child: Semantics(
        header: true,
        child: Text(text, maxLines: 1, overflow: TextOverflow.ellipsis, style: groupTitleStyle(context)),
      ),
    );
  }
}

/// 分组标题的字：小一号、第三级文字色。
///
/// 原在 dsh-go `ui/common/app_sheet.dart` 里（`groupTitleStyle`），那里还带着整套
/// `showAppSheet` 弹层入口；这里只留这一个函数，逻辑不变。
TextStyle? groupTitleStyle(BuildContext context) =>
    Theme.of(context).textTheme.labelLarge?.copyWith(color: DshColors.of(context).textTertiary);
