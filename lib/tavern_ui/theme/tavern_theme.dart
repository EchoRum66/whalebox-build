// 酒馆子树的主题入口。
//
// dsh-go 的 ThemeData 装配在 `ui/theme/app_theme.dart`（buildLightTheme /
// buildDarkTheme / _build），本包已整份搬入。这里只做两件事：
//  1. 给它一个按 Brightness 二选一的便捷函数 [tavernThemeData]；
//  2. 给一个 [TavernTheme] 包装，子树里 `DshColors.of(context)`、`AppType.tabular(...)`、
//     `AppShape.radiusLg`、`GlassSurface` 都能正常工作。
//
// 注意：`_build` 里 `extensions: [colors, surfaces, themeStyle]` 就是 DshColors /
// DshSurfaces / DshThemeStyle 的注册点；AppType 通过 textTheme 注册，AppShape 与
// GlassSurface 是自绘静态件，不依赖 Theme 注册。

import 'package:flutter/material.dart';

import 'accent.dart';
import 'app_theme.dart';

/// 给酒馆子树包一层用的 ThemeData：明暗二选一，其余用 dsh-go 的默认值。
ThemeData tavernThemeData({
  required Brightness brightness,
  AppAccent? accent,
  bool glassBlur = true,
  Locale? glyphLocale,
  bool instantPages = false,
  bool fluid = false,
}) {
  final a = accent ?? AppAccent.mist;
  return brightness == Brightness.dark
      ? buildDarkTheme(
          accent: a,
          glassBlur: glassBlur,
          glyphLocale: glyphLocale,
          instantPages: instantPages,
          fluid: fluid,
        )
      : buildLightTheme(
          accent: a,
          glassBlur: glassBlur,
          glyphLocale: glyphLocale,
          instantPages: instantPages,
          fluid: fluid,
        );
}

/// 酒馆子树的主题作用域。
///
/// ```dart
/// TavernTheme(
///   brightness: Brightness.dark,     // 省略则跟随系统
///   child: TavernPage(),
/// )
/// ```
class TavernTheme extends StatelessWidget {
  const TavernTheme({super.key, required this.child, this.brightness, this.accent});

  final Widget child;

  /// 省略时跟随系统（[MediaQuery.platformBrightnessOf]）。
  final Brightness? brightness;

  /// 省略时用 dsh-go 的默认强调色 `AppAccent.mist`。
  final AppAccent? accent;

  @override
  Widget build(BuildContext context) => Builder(
    builder: (context) {
      final b = brightness ?? MediaQuery.platformBrightnessOf(context);
      return Theme(data: tavernThemeData(brightness: b, accent: accent), child: child);
    },
  );
}
