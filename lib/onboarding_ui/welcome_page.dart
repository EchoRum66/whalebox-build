/// 首启第一屏：品牌标记 + 一句话 + 一个按钮（照 dsh-go `welcome_page.dart`）。
///
/// 结构照抄 dsh-go：Spacer(5) → 品牌标记（60，带一圈淡光晕，进场淡入+轻微放大）
/// → 字标 → 标语 → Spacer(6) → 按钮上方那一行说明 → 「开始」→ 底部一句 slogan。
///
/// 一处**如实的差异**：dsh-go 在按钮上方放的是「发送匿名使用统计」开关
/// （`usage_notice_row.dart`）。鲸盒没有统计上报这条链路，做一个只在本地记
/// 偏好、什么都不发的开关就是假开关，所以这里放一句真话：数据不出这台设备。
library;

import 'package:flutter/material.dart';

import '../theme/whale_theme.dart';
import '../widgets/settings_widgets.dart';
import 'onboarding_scaffold.dart';

class WelcomePage extends StatelessWidget {
  const WelcomePage({super.key, required this.onStart});

  final VoidCallback onStart;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return OnboardingScaffold(
      children: <Widget>[
        const Spacer(flex: 5),
        const Center(child: _BrandArrival()),
        const SizedBox(height: 36),
        WhaleFadeIn(
          delay: const Duration(milliseconds: 180),
          child: Padding(
            // 字距也会落在最后一个字后面：左侧补同样的量，字才落在中线。
            padding: const EdgeInsets.only(left: 3),
            child: Text(
              '鲸盒',
              textAlign: TextAlign.center,
              style: theme.textTheme.labelLarge?.copyWith(
                fontSize: 15,
                letterSpacing: 3,
                color: scheme.onSurface.withValues(alpha: 0.45),
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
        ),
        const SizedBox(height: 10),
        WhaleFadeIn(
          delay: const Duration(milliseconds: 220),
          child: Text(
            '把 DeepSeek Harness 装进口袋',
            textAlign: TextAlign.center,
            style: theme.textTheme.headlineMedium?.copyWith(
              fontSize: 30,
              fontWeight: FontWeight.w600,
              height: 1.35,
            ),
          ),
        ),
        const Spacer(flex: 6),
        // dsh-go 这个位置是匿名统计开关；鲸盒没有这条链路，只放一句真话。
        const WhaleFadeIn(
          delay: Duration(milliseconds: 280),
          child: _PrivacyLine(),
        ),
        const SizedBox(height: 20),
        WhaleFadeIn(
          delay: const Duration(milliseconds: 320),
          child: WhalePrimaryButton(label: '开始', onPressed: onStart),
        ),
        const SizedBox(height: 16),
        Text(
          '本机 WebView + 原生外壳 · 对话留在你自己的引擎里',
          textAlign: TextAlign.center,
          style: theme.textTheme.labelSmall?.copyWith(
            fontSize: 11.5,
            color: scheme.onSurface.withValues(alpha: 0.38),
          ),
        ),
      ],
    );
  }
}

/// 按钮上方那一行：与设置行同样的左 16 / 右 16 对齐。
class _PrivacyLine extends StatelessWidget {
  const _PrivacyLine();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: Icon(Icons.lock_outline, size: 16, color: scheme.onSurface.withValues(alpha: 0.42)),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Text(
                  '不发送使用统计',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontSize: 14,
                    color: scheme.onSurface.withValues(alpha: 0.72),
                  ),
                ),
                const SizedBox(height: 1),
                Text(
                  '对话、角色卡与会话历史都留在这台设备；只有你主动配置的引擎地址会收到请求',
                  style: theme.textTheme.bodySmall?.copyWith(
                    fontSize: 12,
                    height: 1.45,
                    color: scheme.onSurface.withValues(alpha: 0.42),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// 品牌标记：鲸盒的水滴轮廓，底下一圈从主色到透明的光晕，进场淡入 + 0.92→1 放大。
class _BrandArrival extends StatefulWidget {
  const _BrandArrival();

  @override
  State<_BrandArrival> createState() => _BrandArrivalState();
}

class _BrandArrivalState extends State<_BrandArrival> {
  static const double _mark = 60;
  static const double _glow = 220;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final dark = scheme.brightness == Brightness.dark;
    return SizedBox(
      width: _mark,
      height: _mark,
      child: TweenAnimationBuilder<double>(
        tween: Tween<double>(begin: 0, end: 1),
        duration: const Duration(milliseconds: 520),
        curve: Curves.easeOutCubic,
        builder: (context, t, child) => Opacity(
          opacity: t,
          child: Transform.scale(scale: 0.92 + 0.08 * t, child: child),
        ),
        child: Stack(
          clipBehavior: Clip.none,
          alignment: Alignment.center,
          children: <Widget>[
            Positioned.fill(
              child: OverflowBox(
                maxWidth: _glow,
                maxHeight: _glow,
                child: IgnorePointer(
                  child: SizedBox.square(
                    dimension: _glow,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        gradient: RadialGradient(
                          colors: <Color>[
                            WhalePalette.accent.withValues(alpha: dark ? 0.22 : 0.16),
                            WhalePalette.accent.withValues(alpha: 0),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            Container(
              width: _mark,
              height: _mark,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(18),
                gradient: const LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: <Color>[WhalePalette.brand, WhalePalette.accent],
                ),
              ),
              child: const Icon(Icons.water_drop_outlined, color: Colors.white, size: 32),
            ),
          ],
        ),
      ),
    );
  }
}
