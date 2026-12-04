import 'package:flutter/material.dart';

import '../theme/whale_theme.dart';

/// 设置 / 引导 / 二级页共用的排版组件（0.1.7 规格）。
///
/// 一套规格走到底，避免「一屏内三种圆角三种字号」：
///  * 分组标题：12sp、0.55 透明度、字距 1.0、上方 24 留白
///  * 卡片：圆角 20、左右留白 20、卡片间距 12、**组内细分隔线、组间留白**
///  * 行：左 40×40 圆角 14 淡色块 + 线性图标（1.8px 观感，用 outlined 系）
///  * 右侧统一「›」或开关，两者同一列，保证纵向对齐
///  * 动效：180ms 淡入上移；开关轻微回弹
abstract final class WhaleMetrics {
  /// 卡片圆角。
  static const double cardRadius = 20;

  /// 大卡片（引导、账号卡）圆角。
  static const double heroCardRadius = 20;

  /// 页面左右留白。
  static const double gutter = 20;

  /// 卡片之间的间距。
  static const double cardGap = 12;

  /// 分组标题上方留白。
  static const double groupGap = 24;

  /// 图标色块尺寸。
  static const double iconBox = 40;

  /// 图标色块圆角（圆角方形，不用正圆）。
  static const double iconRadius = 14;

  /// 主标题字号。
  static const double titleSize = 16;

  /// 副标题字号。
  static const double subtitleSize = 13;

  /// 主按钮高度。
  static const double primaryButtonHeight = 48;

  /// 主按钮圆角（满宽按钮，接近胶囊但不到底）。
  static const double primaryButtonRadius = 24;

  /// 统一动效时长。
  static const Duration motion = Duration(milliseconds: 180);
}

/// 分组标题（小号灰字 + 上方留白 + 字距）。
class WhaleGroupTitle extends StatelessWidget {
  const WhaleGroupTitle(this.text, {super.key, this.topGap, this.trailing});

  final String text;

  /// 覆盖默认的 [WhaleMetrics.groupGap]。
  final double? topGap;

  /// 右侧可选的补充文字（例如「已装 3 个」）。
  final String? trailing;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: EdgeInsets.fromLTRB(
        WhaleMetrics.gutter + 4,
        topGap ?? WhaleMetrics.groupGap,
        WhaleMetrics.gutter,
        8,
      ),
      child: Row(
        children: <Widget>[
          Expanded(
            child: Text(
              text,
              style: theme.textTheme.labelMedium?.copyWith(
                fontSize: 12,
                letterSpacing: 1.0,
                color: theme.colorScheme.onSurface.withValues(alpha: 0.55),
              ),
            ),
          ),
          if (trailing != null)
            Text(
              trailing!,
              style: theme.textTheme.labelSmall?.copyWith(
                fontSize: 11.5,
                color: theme.colorScheme.onSurface.withValues(alpha: 0.4),
              ),
            ),
        ],
      ),
    );
  }
}

/// 一组卡片。组内行之间画细分隔线，组间靠留白分开。
class WhaleCard extends StatelessWidget {
  const WhaleCard({
    super.key,
    required this.children,
    this.radius,
    this.dividers = true,
    this.padding = EdgeInsets.zero,
  });

  final List<Widget> children;
  final double? radius;

  /// 是否在行之间插入细分隔线。自定义内容（诊断块）关掉。
  final bool dividers;

  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final rows = <Widget>[];
    for (var i = 0; i < children.length; i++) {
      rows.add(children[i]);
      if (dividers && i != children.length - 1) {
        rows.add(
          Divider(
            height: 0.6,
            thickness: 0.6,
            indent: 66,
            endIndent: 14,
            color: theme.colorScheme.onSurface.withValues(alpha: 0.07),
          ),
        );
      }
    }
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: WhaleMetrics.gutter),
      child: Container(
        width: double.infinity,
        padding: padding,
        decoration: BoxDecoration(
          color: theme.colorScheme.surface,
          borderRadius: BorderRadius.circular(radius ?? WhaleMetrics.cardRadius),
          border: Border.all(
            color: theme.colorScheme.onSurface.withValues(alpha: 0.05),
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: rows,
        ),
      ),
    );
  }
}

/// 卡片里的一行。
///
/// 图标是**线性**（outlined 系）+ 淡色圆角方块，不再用实心色块配白图标。
/// [switchValue] 非空时右侧渲染开关（与「›」同一列，保证纵向对齐）；
/// 否则按 [showArrow] 决定是否显示箭头。
class WhaleRow extends StatefulWidget {
  const WhaleRow({
    super.key,
    required this.icon,
    required this.title,
    this.subtitle,
    this.iconColor,
    this.trailingText,
    this.showArrow = true,
    this.onTap,
    this.switchValue,
    this.onSwitchChanged,
    this.switchEnabled = true,
    this.dense = false,
  });

  final IconData icon;
  final String title;
  final String? subtitle;

  /// 图标强调色；不给就用主题主色。
  final Color? iconColor;

  final String? trailingText;
  final bool showArrow;
  final VoidCallback? onTap;

  /// 非空时右侧显示开关。
  final bool? switchValue;
  final ValueChanged<bool>? onSwitchChanged;
  final bool switchEnabled;

  /// 紧凑模式（二级页里的小行）。
  final bool dense;

  @override
  State<WhaleRow> createState() => _WhaleRowState();
}

class _WhaleRowState extends State<WhaleRow> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final hasSwitch = widget.switchValue != null;
    final tint = widget.iconColor ?? WhalePalette.accent;

    final row = Padding(
      padding: EdgeInsets.fromLTRB(14, widget.dense ? 10 : 12, 10, widget.dense ? 10 : 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: <Widget>[
          Container(
            width: WhaleMetrics.iconBox,
            height: WhaleMetrics.iconBox,
            decoration: BoxDecoration(
              color: tint.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(WhaleMetrics.iconRadius),
            ),
            child: Icon(widget.icon, size: 20, color: tint),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  widget.title,
                  style: theme.textTheme.bodyLarge?.copyWith(
                    fontSize: WhaleMetrics.titleSize,
                    fontWeight: FontWeight.w500,
                    height: 1.3,
                  ),
                ),
                if (widget.subtitle != null && widget.subtitle!.isNotEmpty) ...<Widget>[
                  const SizedBox(height: 3),
                  Text(
                    widget.subtitle!,
                    style: theme.textTheme.bodySmall?.copyWith(
                      fontSize: WhaleMetrics.subtitleSize,
                      height: 1.5,
                      color: scheme.onSurface.withValues(alpha: 0.58),
                    ),
                  ),
                ],
              ],
            ),
          ),
          if (widget.trailingText != null) ...<Widget>[
            const SizedBox(width: 8),
            Text(
              widget.trailingText!,
              style: theme.textTheme.bodySmall?.copyWith(
                fontSize: 13,
                color: scheme.onSurface.withValues(alpha: 0.45),
              ),
            ),
          ],
          const SizedBox(width: 6),
          if (hasSwitch)
            _BouncySwitch(
              value: widget.switchValue!,
              enabled: widget.switchEnabled,
              onChanged: widget.onSwitchChanged,
            )
          else if (widget.showArrow)
            Icon(
              Icons.chevron_right_outlined,
              size: 21,
              color: scheme.onSurface.withValues(alpha: 0.28),
            )
          else
            const SizedBox(width: 21),
        ],
      ),
    );

    if (widget.onTap == null) return row;
    return InkWell(
      onTap: widget.onTap,
      borderRadius: BorderRadius.circular(WhaleMetrics.cardRadius),
      onHighlightChanged: (value) {
        if (_pressed == value) return;
        setState(() => _pressed = value);
      },
      child: AnimatedContainer(
        duration: WhaleMetrics.motion,
        color: _pressed
            ? scheme.onSurface.withValues(alpha: 0.03)
            : Colors.transparent,
        child: row,
      ),
    );
  }
}

/// 带轻微回弹的开关。
///
/// 直接用 Switch 时，拨动只改颜色不改尺寸，切换没有「手感」。这里在值变化
/// 的瞬间把整体放大到 1.06 再落回 1.0，180ms，够轻但看得见。
class _BouncySwitch extends StatefulWidget {
  const _BouncySwitch({
    required this.value,
    required this.enabled,
    required this.onChanged,
  });

  final bool value;
  final bool enabled;
  final ValueChanged<bool>? onChanged;

  @override
  State<_BouncySwitch> createState() => _BouncySwitchState();
}

class _BouncySwitchState extends State<_BouncySwitch> {
  double _scale = 1;

  void _bump() {
    setState(() => _scale = 1.06);
    Future<void>.delayed(WhaleMetrics.motion, () {
      if (mounted) setState(() => _scale = 1);
    });
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedScale(
      scale: _scale,
      duration: WhaleMetrics.motion,
      curve: Curves.easeOutBack,
      child: SizedBox(
        height: 32,
        child: FittedBox(
          fit: BoxFit.contain,
          child: Switch.adaptive(
            value: widget.value,
            onChanged: widget.enabled
                ? (next) {
                    _bump();
                    widget.onChanged?.call(next);
                  }
                : null,
          ),
        ),
      ),
    );
  }
}

/// 满宽主按钮（48 高、圆角 24、禁用态明显）。
class WhalePrimaryButton extends StatelessWidget {
  const WhalePrimaryButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.enabled = true,
    this.loading = false,
  });

  final String label;
  final VoidCallback onPressed;
  final bool enabled;
  final bool loading;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SizedBox(
      width: double.infinity,
      height: WhaleMetrics.primaryButtonHeight,
      child: FilledButton(
        onPressed: enabled && !loading ? onPressed : null,
        style: FilledButton.styleFrom(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(WhaleMetrics.primaryButtonRadius),
          ),
          backgroundColor: WhalePalette.accent,
          disabledBackgroundColor: scheme.onSurface.withValues(alpha: 0.12),
          disabledForegroundColor: scheme.onSurface.withValues(alpha: 0.38),
          textStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
        ),
        child: loading
            ? const SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
              )
            : Text(label),
      ),
    );
  }
}

/// 顶部进度点。
class WhaleProgressDots extends StatelessWidget {
  const WhaleProgressDots({super.key, required this.current, required this.total});

  final int current;
  final int total;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: List<Widget>.generate(total, (index) {
        final active = index == current;
        return AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          margin: const EdgeInsets.symmetric(horizontal: 4),
          width: active ? 20 : 8,
          height: 8,
          decoration: BoxDecoration(
            color: active ? WhalePalette.accent : scheme.onSurface.withValues(alpha: 0.16),
            borderRadius: BorderRadius.circular(4),
          ),
        );
      }),
    );
  }
}

/// 180ms 淡入 + 上移 8px。页面首帧与二级页推出都用它。
class WhaleFadeIn extends StatefulWidget {
  const WhaleFadeIn({
    super.key,
    required this.child,
    this.delay = Duration.zero,
  });

  final Widget child;
  final Duration delay;

  @override
  State<WhaleFadeIn> createState() => _WhaleFadeInState();
}

class _WhaleFadeInState extends State<WhaleFadeIn> {
  bool _visible = false;

  @override
  void initState() {
    super.initState();
    if (widget.delay == Duration.zero) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(() => _visible = true);
      });
    } else {
      Future<void>.delayed(widget.delay, () {
        if (mounted) setState(() => _visible = true);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedOpacity(
      opacity: _visible ? 1 : 0,
      duration: WhaleMetrics.motion,
      curve: Curves.easeOutCubic,
      child: AnimatedSlide(
        offset: _visible ? Offset.zero : const Offset(0, 0.02),
        duration: WhaleMetrics.motion,
        curve: Curves.easeOutCubic,
        child: widget.child,
      ),
    );
  }
}

/// 设置页顶部的搜索框（能搜到所有行）。
class WhaleSearchField extends StatelessWidget {
  const WhaleSearchField({
    super.key,
    required this.controller,
    required this.onChanged,
    this.hintText = '搜索设置项',
    this.focusNode,
  });

  final TextEditingController controller;
  final ValueChanged<String> onChanged;
  final String hintText;
  final FocusNode? focusNode;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(WhaleMetrics.gutter, 6, WhaleMetrics.gutter, 2),
      child: TextField(
        controller: controller,
        focusNode: focusNode,
        onChanged: onChanged,
        textInputAction: TextInputAction.search,
        // 关键：不要 autofocus。设置页每次返回都会重建，一 autofocus 就弹键盘，
        // 用户下一次「滚动」会被输入法的滑行输入当成打字（实测会往搜索框里
        // 灌进毫无意义的字母）。
        autofocus: false,
        decoration: InputDecoration(
          hintText: hintText,
          prefixIcon: Icon(
            Icons.search_outlined,
            size: 20,
            color: scheme.onSurface.withValues(alpha: 0.4),
          ),
          suffixIcon: controller.text.isEmpty
              ? null
              : IconButton(
                  icon: const Icon(Icons.close_outlined, size: 18),
                  onPressed: () {
                    controller.clear();
                    onChanged('');
                  },
                ),
          fillColor: scheme.surface,
          contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        ),
      ),
    );
  }
}

/// 页面大标题（带字距），二级页顶部用。
class WhalePageTitle extends StatelessWidget {
  const WhalePageTitle({
    super.key,
    required this.title,
    this.subtitle,
    this.trailing,
  });

  final String title;
  final String? subtitle;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        WhaleMetrics.gutter,
        8,
        WhaleMetrics.gutter,
        12,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  title,
                  style: theme.textTheme.headlineSmall?.copyWith(
                    fontSize: 26,
                    fontWeight: FontWeight.w600,
                    letterSpacing: 2.4,
                  ),
                ),
                if (subtitle != null) ...<Widget>[
                  const SizedBox(height: 6),
                  Text(
                    subtitle!,
                    style: theme.textTheme.bodySmall?.copyWith(
                      fontSize: 13,
                      height: 1.5,
                      color: theme.colorScheme.onSurface.withValues(alpha: 0.55),
                    ),
                  ),
                ],
              ],
            ),
          ),
          if (trailing != null) trailing!,
        ],
      ),
    );
  }
}

/// 空列表的样子：鲸鱼小插画 + 一句人话。
class WhaleEmptyState extends StatelessWidget {
  const WhaleEmptyState({
    super.key,
    required this.message,
    this.action,
  });

  final String message;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 28),
      child: Column(
        children: <Widget>[
          Container(
            width: 56,
            height: 56,
            decoration: BoxDecoration(
              color: WhalePalette.accent.withValues(alpha: 0.10),
              borderRadius: BorderRadius.circular(18),
            ),
            child: const Icon(
              Icons.water_drop_outlined,
              size: 26,
              color: WhalePalette.accent,
            ),
          ),
          const SizedBox(height: 12),
          Text(
            message,
            textAlign: TextAlign.center,
            style: theme.textTheme.bodySmall?.copyWith(
              fontSize: 13,
              height: 1.6,
              color: theme.colorScheme.onSurface.withValues(alpha: 0.55),
            ),
          ),
          if (action != null) ...<Widget>[
            const SizedBox(height: 12),
            action!,
          ],
        ],
      ),
    );
  }
}
