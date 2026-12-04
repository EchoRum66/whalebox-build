import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../tavern_ui/theme/app_theme.dart' show dshSystemOverlay;

/// 引导页的全屏背景：竖向渐变 + 两团极淡的光。
///
/// dsh-go 的同名件（`ui/theme/backdrop.dart`，1489 行）除了这两层，还带壁纸烘焙、
/// 图片纹理、riverpod 帧时钟与 theme pack 联动。引导页只用得到「渐变 + 光晕」，
/// 所以这里按同一套视觉参数写了一个零依赖版本：竖渐变用 surface 两档，光晕取
/// 主色与暮紫、透明度 0.25–0.42（dsh-go 的取值），观感一致但不拖 wallpaper 运行时。
class AppBackdrop extends StatelessWidget {
  const AppBackdrop({super.key, required this.child, this.glow = true});

  final Widget child;

  /// 关掉光晕（低端机或截图对齐时）。
  final bool glow;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: dshSystemOverlay(theme.brightness),
      child: DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: <Color>[scheme.surface, scheme.surfaceContainerLow],
          ),
        ),
        child: Stack(
          fit: StackFit.expand,
          children: <Widget>[
            if (glow) ...<Widget>[
              // 右上主色、左下暮紫：两团都很淡，只让玻璃有颜色可透。
              Positioned(
                right: -160,
                top: -180,
                child: _Glow(color: scheme.primary.withValues(alpha: 0.34), size: 560),
              ),
              Positioned(
                left: -180,
                bottom: -200,
                child: _Glow(
                  color: const Color(0xFF8A6FD0).withValues(alpha: 0.26),
                  size: 620,
                ),
              ),
            ],
            child,
          ],
        ),
      ),
    );
  }
}

class _Glow extends StatelessWidget {
  const _Glow({required this.color, required this.size});

  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) => IgnorePointer(
        child: Container(
          width: size,
          height: size,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            gradient: RadialGradient(
              colors: <Color>[color, color.withValues(alpha: 0)],
            ),
          ),
        ),
      );
}
