import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// 鲸盒的视觉基调：深海蓝底 + 单一鲸蓝强调。
///
/// 0.1.7 起换掉了原来的「品牌蓝 + 极光青」双强调：一屏里只准出现一种蓝，
/// 底色压到深海（#0B1B29 系），让鲸盒和 dsh-go 的配色一眼能分开。
/// 改色只动这里的常量，页面里禁止再写死颜色（除图标强调色的调色板）。
abstract final class WhalePalette {
  /// 深海蓝（品牌底 / 浅色模式的主色）。
  static const Color brand = Color(0xFF0B1B29);

  /// 鲸蓝（唯一强调色：按钮、选中态、线性图标）。
  static const Color accent = Color(0xFF2F7CF6);

  /// 警告色（未认证、需要用户处理的状态）。
  static const Color warning = Color(0xFFE0A32E);

  /// 危险色（删除、断连）。
  static const Color danger = Color(0xFFE4574C);

  // 浅色
  static const Color lightBg = Color(0xFFF2F5FA);
  static const Color lightSurface = Color(0xFFFFFFFF);
  static const Color lightSurfaceAlt = Color(0xFFE9EEF6);
  static const Color lightText = Color(0xFF0B1B29);
  static const Color lightTextMuted = Color(0xFF5A6B80);
  static const Color lightBorder = Color(0xFFDCE4EF);

  // 深色（更深、卡片浮起感更强）
  static const Color darkBg = Color(0xFF0B1B29);
  static const Color darkSurface = Color(0xFF13263A);
  static const Color darkSurfaceAlt = Color(0xFF1B324B);
  static const Color darkText = Color(0xFFE8EFF8);
  static const Color darkTextMuted = Color(0xFF93A6BC);
  static const Color darkBorder = Color(0xFF243D58);

  /// 线性图标的强调色调色板。鲸盒只用这一组，不再随机撒彩色。
  static const List<Color> iconTints = <Color>[
    accent,
    Color(0xFF2E8FB0),
    Color(0xFF4A7BD0),
    Color(0xFF3C9A82),
    Color(0xFF8A6FD0),
    Color(0xFFC08A3E),
  ];
}

/// 内置简体中文字体族名（对应 `assets/fonts/WhaleBoxSC.ttf`）。
///
/// 为什么要内置：Android 上 Flutter 的文字走 Skia 字体回退，部分 ROM 把
/// 简体字形回退到日文 Noto Sans CJK JP，于是「的」被画成「の」。打包一份
/// 简体子集并把它放在 fallback 链第一位，就与 ROM 无关了。
const String kWhaleFontFamily = 'WhaleBoxSC';

/// 中文字体回退链。顺序有意义：内置简体 → 系统 Noto/思源 → 通用无衬线。
const List<String> kWhaleFontFallback = <String>[
  kWhaleFontFamily,
  'Noto Sans SC',
  'Noto Sans CJK SC',
  'Source Han Sans SC',
  'PingFang SC',
  'Microsoft YaHei',
  'sans-serif',
];

/// 字体链覆盖到整棵文字主题上（含 primary/其它变体）。
TextTheme _applyFont(TextTheme base) {
  return base.apply(
    fontFamily: kWhaleFontFamily,
    fontFamilyFallback: kWhaleFontFallback,
  );
}

/// 缓存后的浅色主题。
///
/// `MaterialApp` 在 `themeMode` 变化或任何 rebuild 时都会重新读 `theme:`，
/// 如果那里直接写 `buildLightTheme()`，每次重建都要重新构造一整套 ThemeData
/// （十几次 TextTheme.apply + 一堆 WidgetStateProperty）——首帧上白花几十毫秒。
ThemeData get cachedLightTheme => _cachedLight ??= buildLightTheme();
ThemeData? _cachedLight;

/// 缓存后的深色主题。
ThemeData get cachedDarkTheme => _cachedDark ??= buildDarkTheme();
ThemeData? _cachedDark;

/// 构建浅色主题。
ThemeData buildLightTheme() {
  final scheme = ColorScheme.fromSeed(
    seedColor: WhalePalette.brand,
    brightness: Brightness.light,
  ).copyWith(
    primary: WhalePalette.brand,
    secondary: WhalePalette.accent,
    tertiary: WhalePalette.accent,
    surface: WhalePalette.lightSurface,
    onSurface: WhalePalette.lightText,
    outlineVariant: WhalePalette.lightBorder,
  );
  final base = ThemeData(colorScheme: scheme, useMaterial3: true);
  return base.copyWith(
    scaffoldBackgroundColor: WhalePalette.lightBg,
    canvasColor: WhalePalette.lightBg,
    textTheme: _applyFont(base.textTheme),
    primaryTextTheme: _applyFont(base.primaryTextTheme),
    appBarTheme: AppBarTheme(
      backgroundColor: WhalePalette.lightBg,
      surfaceTintColor: Colors.transparent,
      foregroundColor: WhalePalette.lightText,
      elevation: 0,
      centerTitle: false,
      systemOverlayStyle: SystemUiOverlayStyle.dark,
      titleTextStyle: _applyFont(base.textTheme).titleLarge?.copyWith(
        fontSize: 20,
        fontWeight: FontWeight.w600,
        color: WhalePalette.lightText,
      ),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: WhalePalette.lightSurface,
      surfaceTintColor: Colors.transparent,
      indicatorColor: WhalePalette.brand.withValues(alpha: 0.12),
      height: 60,
      labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
      labelTextStyle: WidgetStateProperty.resolveWith((states) {
        final selected = states.contains(WidgetState.selected);
        return TextStyle(
          fontSize: 12,
          fontFamily: kWhaleFontFamily,
          fontFamilyFallback: kWhaleFontFallback,
          fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
          color: selected ? WhalePalette.brand : WhalePalette.lightTextMuted,
        );
      }),
      iconTheme: WidgetStateProperty.resolveWith((states) {
        final selected = states.contains(WidgetState.selected);
        return IconThemeData(
          size: 24,
          color: selected ? WhalePalette.brand : WhalePalette.lightTextMuted,
        );
      }),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: WhalePalette.lightSurfaceAlt,
      isDense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      hintStyle: TextStyle(
        color: WhalePalette.lightTextMuted,
        fontFamily: kWhaleFontFamily,
        fontFamilyFallback: kWhaleFontFallback,
      ),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: BorderSide.none,
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: BorderSide.none,
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(color: WhalePalette.brand, width: 1.4),
      ),
    ),
    dividerTheme: const DividerThemeData(
      color: WhalePalette.lightBorder,
      thickness: 0.6,
      space: 0.6,
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: WhalePalette.lightText,
      contentTextStyle: _applyFont(base.textTheme)
          .bodyMedium
          ?.copyWith(color: Colors.white),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
    ),
  );
}

/// 构建深色主题。
ThemeData buildDarkTheme() {
  final scheme = ColorScheme.fromSeed(
    seedColor: WhalePalette.brand,
    brightness: Brightness.dark,
  ).copyWith(
    primary: const Color(0xFF7FB0FF),
    secondary: WhalePalette.accent,
    tertiary: WhalePalette.accent,
    surface: WhalePalette.darkSurface,
    onSurface: WhalePalette.darkText,
    outlineVariant: WhalePalette.darkBorder,
  );
  final base = ThemeData(colorScheme: scheme, useMaterial3: true);
  return base.copyWith(
    scaffoldBackgroundColor: WhalePalette.darkBg,
    canvasColor: WhalePalette.darkBg,
    textTheme: _applyFont(base.textTheme),
    primaryTextTheme: _applyFont(base.primaryTextTheme),
    appBarTheme: AppBarTheme(
      backgroundColor: WhalePalette.darkBg,
      surfaceTintColor: Colors.transparent,
      foregroundColor: WhalePalette.darkText,
      elevation: 0,
      centerTitle: false,
      systemOverlayStyle: SystemUiOverlayStyle.light,
      titleTextStyle: _applyFont(base.textTheme).titleLarge?.copyWith(
        fontSize: 20,
        fontWeight: FontWeight.w600,
        color: WhalePalette.darkText,
      ),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: WhalePalette.darkSurface,
      surfaceTintColor: Colors.transparent,
      indicatorColor: const Color(0xFF6E9BFF).withValues(alpha: 0.18),
      height: 60,
      labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
      labelTextStyle: WidgetStateProperty.resolveWith((states) {
        final selected = states.contains(WidgetState.selected);
        return TextStyle(
          fontSize: 12,
          fontFamily: kWhaleFontFamily,
          fontFamilyFallback: kWhaleFontFallback,
          fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
          color: selected ? const Color(0xFF9DBBFF) : WhalePalette.darkTextMuted,
        );
      }),
      iconTheme: WidgetStateProperty.resolveWith((states) {
        final selected = states.contains(WidgetState.selected);
        return IconThemeData(
          size: 24,
          color: selected ? const Color(0xFF9DBBFF) : WhalePalette.darkTextMuted,
        );
      }),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: WhalePalette.darkSurfaceAlt,
      isDense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      hintStyle: TextStyle(
        color: WhalePalette.darkTextMuted,
        fontFamily: kWhaleFontFamily,
        fontFamilyFallback: kWhaleFontFallback,
      ),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: BorderSide.none,
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: BorderSide.none,
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(color: Color(0xFF6E9BFF), width: 1.4),
      ),
    ),
    dividerTheme: const DividerThemeData(
      color: WhalePalette.darkBorder,
      thickness: 0.6,
      space: 0.6,
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: WhalePalette.darkSurfaceAlt,
      contentTextStyle: _applyFont(base.textTheme)
          .bodyMedium
          ?.copyWith(color: WhalePalette.darkText),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
    ),
  );
}
