/// 引导第二步「怎么用鲸盒」：本机 / 远程主机 / 和角色聊天（照 dsh-go
/// `runtime_choice.dart` 的两卡 + 酒馆模式，布局数值全部一样）。
///
/// dsh-go 这一页叫「DSH 在哪里运行？」，因为它在手机上装 PRoot 运行时，
/// 「本机」意味着约 750 MB 的解包。鲸盒不内置运行时（本机 = 127.0.0.1 上已经
/// 在跑的 `dsh web`），所以卡片标题与副文按鲸盒实情写，**位置、选中环、单选
/// 标记、按钮措辞与 dsh-go 一致**。
library;

import 'package:flutter/material.dart';

import '../theme/whale_theme.dart';
import '../widgets/settings_widgets.dart' show WhaleMetrics;
import 'onboarding_scaffold.dart';

/// 三种用法；值会存进 `WhalePrefs.setupMode`。
enum OnboardingMode {
  /// 本机（手机上已经在跑的 dsh web，或 adb reverse 过来的开发机）。
  local,

  /// 远程主机（局域网 / SSH / DSH Remote）。
  remote,

  /// 和角色聊天：冷启动直接进酒馆。
  tavern,
}

class RuntimeChoiceView extends StatefulWidget {
  const RuntimeChoiceView({
    super.key,
    required this.mode,
    required this.onSelect,
    required this.onContinue,
  });

  final OnboardingMode? mode;
  final ValueChanged<OnboardingMode> onSelect;
  final VoidCallback onContinue;

  @override
  State<RuntimeChoiceView> createState() => _RuntimeChoiceViewState();
}

class _RuntimeChoiceViewState extends State<RuntimeChoiceView> {
  static const Map<OnboardingMode, (IconData, String, String)> _specs =
      <OnboardingMode, (IconData, String, String)>{
    OnboardingMode.local: (
      Icons.phone_android_outlined,
      '本机',
      '这台手机上已经在跑的 dsh web · 不占额外空间',
    ),
    OnboardingMode.remote: (
      Icons.dns_outlined,
      '远程主机',
      '连接电脑或服务器上跑着的 DSH',
    ),
    OnboardingMode.tavern: (
      Icons.local_bar_outlined,
      '和角色聊天',
      '不进网页也能用：角色卡与对话都存在这台手机上',
    ),
  };

  @override
  Widget build(BuildContext context) {
    final mode = widget.mode;
    return OnboardingScaffold(
      children: <Widget>[
        const Spacer(),
        const OnboardingHeader(
          icon: Icons.devices_outlined,
          title: '怎么用鲸盒',
          message: '之后可以在设置里更改',
        ),
        const SizedBox(height: 28),
        for (final entry in _specs.entries) ...<Widget>[
          RuntimeOptionCard(
            key: ValueKey<String>('onboarding-mode-${entry.key.name}'),
            icon: entry.value.$1,
            title: entry.value.$2,
            detail: entry.value.$3,
            selected: mode == entry.key,
            onTap: () => widget.onSelect(entry.key),
          ),
          const SizedBox(height: RuntimeOptionCard.gap),
        ],
        const Spacer(flex: 2),
        const SizedBox(height: 12),
        WhaleFilled(
          label: '继续',
          onPressed: mode == null ? null : widget.onContinue,
        ),
      ],
    );
  }
}

/// 一张选项卡：40 的图标块 + 标题（可带「推荐」小标签）+ 一行说明 + 右侧单选标记。
///
/// 数值照 dsh-go `RuntimeOptionCard`：pad 16 / glyph 40 / mark 22 / gap 12 /
/// 选中环 2px 画在边框内侧。
class RuntimeOptionCard extends StatelessWidget {
  const RuntimeOptionCard({
    super.key,
    required this.icon,
    required this.title,
    required this.detail,
    required this.selected,
    required this.onTap,
    this.recommended = false,
  });

  final IconData icon;
  final String title;
  final String detail;
  final bool selected;
  final VoidCallback? onTap;
  final bool recommended;

  static const double pad = 16;
  static const double glyph = 40;
  static const double mark = 22;
  static const double gap = 12;
  static const double ring = 2;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    final fill = dark ? Colors.white.withValues(alpha: 0.05) : scheme.onSurface.withValues(alpha: 0.04);
    return Semantics(
      button: true,
      enabled: onTap != null,
      selected: selected,
      inMutuallyExclusiveGroup: true,
      label: <String>[title, if (recommended) '推荐', detail].join(', '),
      excludeSemantics: true,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(WhaleMetrics.cardRadius),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 160),
            curve: Curves.easeOutCubic,
            padding: const EdgeInsets.all(pad),
            decoration: BoxDecoration(
              color: fill,
              borderRadius: BorderRadius.circular(WhaleMetrics.cardRadius),
              border: Border.all(
                color: selected
                    ? scheme.primary
                    : scheme.onSurface.withValues(alpha: dark ? 0.18 : 0.12),
                width: selected ? ring : 1,
              ),
            ),
            child: Opacity(
              opacity: onTap == null ? 0.45 : 1,
              child: Row(
                children: <Widget>[
                  Container(
                    width: glyph,
                    height: glyph,
                    decoration: BoxDecoration(
                      color: dark ? Colors.white.withValues(alpha: 0.07) : scheme.onSurface.withValues(alpha: 0.06),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Icon(icon, size: 22, color: scheme.onSurfaceVariant),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Row(
                          children: <Widget>[
                            Flexible(
                              child: Text(
                                title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.titleMedium?.copyWith(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                            if (recommended) ...<Widget>[
                              const SizedBox(width: 8),
                              const _Tag('推荐'),
                            ],
                          ],
                        ),
                        const SizedBox(height: 2),
                        Text(
                          detail,
                          style: theme.textTheme.bodySmall?.copyWith(
                            fontSize: 12.5,
                            height: 1.45,
                            color: scheme.onSurface.withValues(alpha: 0.55),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  AnimatedSwitcher(
                    duration: const Duration(milliseconds: 160),
                    child: Icon(
                      selected ? Icons.radio_button_checked : Icons.radio_button_unchecked,
                      key: ValueKey<bool>(selected),
                      size: mark,
                      color: selected ? scheme.primary : scheme.onSurface.withValues(alpha: 0.35),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 标题旁边的小标签（圆角 8，主色底）。
class _Tag extends StatelessWidget {
  const _Tag(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: scheme.primaryContainer,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        text,
        style: theme.textTheme.labelSmall?.copyWith(
          fontSize: 10.5,
          color: scheme.onPrimaryContainer,
          fontWeight: FontWeight.w600,
          height: 1.3,
        ),
      ),
    );
  }
}

/// 引导里那个满宽主按钮（48 高）。禁用时保持位置，只是点不动。
class WhaleFilled extends StatelessWidget {
  const WhaleFilled({super.key, required this.label, required this.onPressed, this.loading = false});

  final String label;
  final VoidCallback? onPressed;
  final bool loading;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SizedBox(
      width: double.infinity,
      height: 48,
      child: FilledButton(
        onPressed: loading ? null : onPressed,
        style: FilledButton.styleFrom(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
          backgroundColor: WhalePalette.accent,
          textStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
        ),
        child: loading
            ? const SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
              )
            : Text(label, style: TextStyle(color: onPressed == null ? scheme.onSurface.withValues(alpha: 0.38) : Colors.white)),
      ),
    );
  }
}
