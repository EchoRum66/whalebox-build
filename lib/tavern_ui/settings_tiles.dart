// 设置式行与分组：从 dsh-go `ui/settings/settings_widgets.dart` 摘出的视觉与行为。
//
// 摘出的部分：
//  - [kSettingsGroupMargin] / [SettingsMetrics] / [settingsTitleStyle]：几何与字体常量；
//  - [SettingsIcon] / [SettingsLineIcon]：行首的着色圆盘与 20dp 线图标；
//  - [SettingsTile]：一行（图标 · 标题(+副标题) · 值 · trailing/chevron）；
//  - [SettingsSection]：小标题 + 玻璃卡分组 + 卡下一句脚注；
//  - [SettingsGroup]：只有一个玻璃卡、组内行间 2px 的容器（源码是 app_sheet 的 SheetGroup）。
//
// 没摘的部分（酒馆用不到，或绑着鲸盒没有的设施）：
//  - `spot` / `SpotAnchor`：设置索引的搜索落点；
//  - `SettingsSwitchTile` / `InfoRow` / `SettingsSliderTile` / `SegmentedPill` 等其它行型。
//
// 为什么另起一份而不是用鲸盒 `lib/widgets/settings_widgets.dart`：酒馆这一层要跟 dsh-go
// 的视觉一致，而那套（着色圆盘、52/64 行高、12 的 trailing 余量、玻璃卡）在 dsh-go 里
// 就是这一份；鲸盒自己的设置页是另一套设计语言，不能混。

import 'package:flutter/material.dart';

import 'theme/app_icons.dart';
import 'theme/glass.dart';
import 'theme/ink_glow.dart';
import 'theme/semantic_colors.dart';
import 'theme/shapes.dart';
import 'theme/surfaces.dart';

/// 页面级分组间距：组与组之间 24，与页面左右 16 对齐。
const kSettingsGroupMargin = EdgeInsets.fromLTRB(16, 0, 16, 24);

/// 设置式行的共用几何。
///
/// ```
/// |16| (32) |12| 标题 / 副标题 …… 值 |4| ›   |16 到字形|
/// |16| (32) |12| 标题 …………………………  [ 开关轨道 ] |16|
/// |16| 标签 ………………………………………………………… 值 |16|
/// ```
abstract final class SettingsMetrics {
  /// 卡片边 → 行首图标盘 / 无图标的文字，以及 → 开关轨道、chevron、裸值。
  static const inset = 16.0;

  /// 以开关或 chevron 收尾的行的右侧留白。
  static const trailingPad = 12.0;

  static const icon = 32.0;
  static const iconGlyph = 18.0;

  /// 二级页的行首线图标（不画着色圆盘），在 [icon] 槽里居中。
  static const lineGlyph = 20.0;
  static const iconGap = 12.0;

  /// 有图标时标题的起点。
  static const textStart = inset + icon + iconGap;

  static const rowHeight = 52.0;
  static const rowHeightTwoLine = 64.0;
}

/// 每一行标题的字：15 / 1.4。
TextStyle? settingsTitleStyle(BuildContext context) =>
    Theme.of(context).textTheme.bodyLarge?.copyWith(fontSize: 15, height: 1.4);

/// 行首的着色圆盘图标。[tint] 取 [DshColors.identity] 里的一对（浅容器 + 深字形）。
class SettingsIcon extends StatelessWidget {
  const SettingsIcon(this.icon, {super.key, this.tint = 0, this.danger = false});

  final IconData icon;
  final int tint;
  final bool danger;

  @override
  Widget build(BuildContext context) {
    final colors = DshColors.of(context);
    final bg = danger ? colors.dangerContainer : colors.identity[tint % colors.identity.length];
    final fg = danger ? colors.onDangerContainer : colors.onIdentity[tint % colors.onIdentity.length];
    return DecoratedBox(
      decoration: ShapeDecoration(color: bg, shape: const CircleBorder()),
      child: SizedBox.square(
        dimension: SettingsMetrics.icon,
        child: Icon(icon, size: SettingsMetrics.iconGlyph, color: fg),
      ),
    );
  }
}

/// 20dp 线图标，放在 32dp 的图标槽里：二级页的行首就用这个。
class SettingsLineIcon extends StatelessWidget {
  const SettingsLineIcon(this.icon, {super.key, this.danger = false});

  final IconData icon;
  final bool danger;

  @override
  Widget build(BuildContext context) {
    final colors = DshColors.of(context);
    return SizedBox.square(
      dimension: SettingsMetrics.icon,
      child: Icon(
        icon,
        size: SettingsMetrics.lineGlyph,
        color: danger ? colors.danger : Theme.of(context).colorScheme.onSurfaceVariant,
      ),
    );
  }
}

/// 行尾的「进入」chevron。
///
/// 20dp 的盒子在右侧，向右挪 [nudge]，让绘制出来的墨迹和开关轨道在同一列结束
/// （都离卡片边 [SettingsMetrics.inset]）。
class OverviewChevron extends StatelessWidget {
  const OverviewChevron({super.key});

  /// 绘制的 chevron 向右挪多少。
  static const nudge = 3.0;

  @override
  Widget build(BuildContext context) {
    return Transform.translate(
      offset: const Offset(nudge, 0),
      child: ExcludeSemantics(
        child: Icon(AppIcons.disclosure, size: 20, color: DshColors.of(context).textTertiary),
      ),
    );
  }
}

/// 一行：图标 · 标题（+副标题） · 值 · chevron / trailing。
///
/// 单行 52 高，带副标题 64；整行都是可点区域（柔和高亮，不是水波）。
/// 作为 [trailing] 传入的开关按去掉额外点按余量的规格画，行高与其它行一致。
class SettingsTile extends StatelessWidget {
  const SettingsTile({
    super.key,
    this.icon,
    this.title,
    this.subtitle,
    this.value,
    this.trailing,
    this.onTap,
    this.tint = 0,
    this.danger = false,
    this.chevron,
    this.tinted = true,
    this.titleMaxLines,
  }) : assert(title != null, 'SettingsTile 需要 title');

  /// 行首图标；null 表示这是一行与 [InfoRow] 对齐的纯文字行。
  final IconData? icon;

  final String? title;
  final String? subtitle;

  /// 当前值，右对齐、次级文字色。
  final Widget? value;

  /// 取代 chevron（开关、步进器）。
  final Widget? trailing;
  final VoidCallback? onTap;
  final int tint;
  final bool danger;

  /// 缺省：有 [onTap] 且没有 [trailing] 时画。
  final bool? chevron;

  /// false 时把 [icon] 画成 20dp 线图标（[SettingsLineIcon]），二级页的默认。
  final bool tinted;

  /// 标题最多几行，超出省略；null：不限。
  final int? titleMaxLines;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final colors = DshColors.of(context);
    final showChevron = chevron ?? (onTap != null && trailing == null);
    final endsInGlyph = showChevron || trailing != null;
    final icon = this.icon;
    final title = this.title!;
    return InkWell(
      onTap: onTap,
      splashFactory: rowSplash(context),
      highlightColor: scheme.onSurface.withValues(alpha: 0.05),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          minHeight: subtitle == null ? SettingsMetrics.rowHeight : SettingsMetrics.rowHeightTwoLine,
        ),
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            SettingsMetrics.inset,
            6,
            endsInGlyph ? SettingsMetrics.trailingPad : SettingsMetrics.inset,
            6,
          ),
          child: Row(
            children: [
              if (icon != null) ...[
                tinted ? SettingsIcon(icon, tint: tint, danger: danger) : SettingsLineIcon(icon, danger: danger),
                const SizedBox(width: SettingsMetrics.iconGap),
              ],
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      title,
                      maxLines: titleMaxLines,
                      overflow: titleMaxLines == null ? null : TextOverflow.ellipsis,
                      style: settingsTitleStyle(context)?.copyWith(color: danger ? colors.danger : scheme.onSurface),
                    ),
                    if (subtitle case final sub?) ...[
                      const SizedBox(height: 1),
                      Text(sub, style: theme.textTheme.bodySmall?.copyWith(color: colors.textTertiary)),
                    ],
                  ],
                ),
              ),
              if (value case final value?) ...[
                const SizedBox(width: 12),
                DefaultTextStyle.merge(
                  style: theme.textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
                  child: value,
                ),
              ],
              if (trailing case final trailing?) ...[
                const SizedBox(width: 8),
                SwitchTheme(
                  data: SwitchTheme.of(context).copyWith(materialTapTargetSize: MaterialTapTargetSize.shrinkWrap),
                  child: trailing,
                ),
              ],
              if (showChevron) ...[const SizedBox(width: 4), const OverviewChevron()],
            ],
          ),
        ),
      ),
    );
  }
}

/// 一块玻璃卡里的若干行：组内行间 2px，靠留白与材质分组，不画分隔线。
class SettingsGroup extends StatelessWidget {
  const SettingsGroup({super.key, required this.children, this.margin});

  final List<Widget> children;

  /// 缺省左右 16、上下 6。
  final EdgeInsets? margin;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: margin ?? const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      child: GlassSurface(
        tier: GlassTier.card,
        borderRadius: AppShape.radiusLg,
        child: Material(
          // 水波画在玻璃之上，而不是被半透明填充盖住。
          type: MaterialType.transparency,
          clipBehavior: Clip.antiAlias,
          shape: AppShape.bubble,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final (index, child) in children.indexed) ...[if (index > 0) const SizedBox(height: 2), child],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 一组行：卡上方一个小而淡的标题，卡下方一句脚注
/// （标题 → 卡 8，卡 → 脚注 8，组与组 24）。
class SettingsSection extends StatelessWidget {
  const SettingsSection({
    super.key,
    this.title,
    required this.children,
    this.footer,
    this.margin = kSettingsGroupMargin,
  });

  final String? title;
  final List<Widget> children;

  /// 卡下面的一句说明（次级色）。控制在一句话内。
  final Widget? footer;
  final EdgeInsetsGeometry margin;

  /// 卡与 [footer] 之间。
  static const footerGap = 8.0;

  /// 分组标题的字，给不画卡的场景用。
  static TextStyle? titleStyle(BuildContext context) =>
      Theme.of(context).textTheme.labelLarge?.copyWith(color: DshColors.of(context).textTertiary);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: margin,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (title case final title?)
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
              child: Semantics(header: true, child: Text(title, style: titleStyle(context))),
            ),
          SettingsGroup(margin: EdgeInsets.zero, children: children),
          if (footer case final footer?)
            Padding(
              padding: const EdgeInsets.fromLTRB(8, footerGap, 8, 0),
              child: DefaultTextStyle.merge(
                style: theme.textTheme.bodySmall?.copyWith(color: DshColors.of(context).textTertiary, height: 1.55),
                child: footer,
              ),
            ),
        ],
      ),
    );
  }
}
