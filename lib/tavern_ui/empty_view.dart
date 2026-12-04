// 空态 / 加载失败 / 「还没有」的唯一形状（照 dsh-go `ui/common/empty_view.dart` 整份搬入）。
//
// 一个柔和的圆形图形、一行标题、可选的一句短说明、最多一个按钮；整体居中，
// 不用转圈把整屏占满。
//
// 与源码的差异只有一处：文案参数本来就从外面传，这里没有 l10n，直接收字符串。

import 'package:flutter/material.dart';

import 'theme/glass.dart';
import 'theme/semantic_colors.dart';
import 'theme/surfaces.dart';

/// 空态。
///
/// ```dart
/// EmptyView(
///   icon: AppIcons.reply,
///   title: '还没有快捷回复',
///   message: '一句话经常要用，就存成一条',
///   actionLabel: '加一条',
///   onAction: add,
/// )
/// ```
///
/// - [icon] 画标准的圆形玻璃徽章；[art] 换成任意 widget（品牌标、插画）。
/// - [actionLabel] + [onAction] 生成标准按钮；[action] 直接给一个现成 widget
///   （两者只能给一个）。
/// - [compact] 是窄处（抽屉、卡片里）用的更紧尺寸。
class EmptyView extends StatelessWidget {
  const EmptyView({
    super.key,
    this.icon,
    this.art,
    required this.title,
    this.message,
    this.action,
    this.actionLabel,
    this.onAction,
    this.compact = false,
    this.padding,
  }) : assert(action == null || actionLabel == null, 'action 与 actionLabel 只能给一个');

  final IconData? icon;
  final Widget? art;
  final String title;
  final String? message;
  final Widget? action;
  final String? actionLabel;
  final VoidCallback? onAction;
  final bool compact;

  /// 外边距。缺省左右 32（[compact] 时 24）。
  final EdgeInsetsGeometry? padding;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = DshColors.of(context);
    final badge = compact ? 48.0 : 64.0;
    Widget? graphic = art;
    if (graphic == null && icon != null) {
      graphic = SizedBox.square(
        dimension: badge,
        child: GlassSurface(
          tier: GlassTier.card,
          circle: true,
          child: Center(
            child: Icon(icon, size: compact ? 22 : 28, color: theme.colorScheme.onSurfaceVariant),
          ),
        ),
      );
    }
    final button =
        action ??
        (actionLabel == null
            ? null
            : OutlinedButton(
                onPressed: onAction,
                style: OutlinedButton.styleFrom(
                  minimumSize: Size(0, compact ? 38 : 44),
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                ),
                child: Text(actionLabel!),
              ));
    return Padding(
      padding: padding ?? EdgeInsets.symmetric(horizontal: compact ? 24 : 32),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (graphic != null) ...[graphic, SizedBox(height: compact ? 14 : 18)],
          Text(
            title,
            textAlign: TextAlign.center,
            style: compact ? theme.textTheme.titleSmall : theme.textTheme.titleMedium,
          ),
          if (message case final message?) ...[
            const SizedBox(height: 4),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 300),
              child: Text(
                message,
                textAlign: TextAlign.center,
                style: (compact ? theme.textTheme.bodySmall : theme.textTheme.bodyMedium)?.copyWith(
                  color: colors.textTertiary,
                ),
              ),
            ),
          ],
          if (button != null) ...[SizedBox(height: compact ? 14 : 20), button],
        ],
      ),
    );
  }
}
