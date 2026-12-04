// 酒馆子树要用的少量文案与语言判定。
//
// dsh-go 的 `l10n/l10n.dart` 依赖生成的 `gen/app_localizations.dart`（几十个 arb 合并），
// 酒馆视觉包只需要其中两类东西：强调色的展示名、以及「当前是不是英文」这一个判定。
// 这里给出同样的语义，不外扩。

import 'package:flutter/widgets.dart';

/// 当前是否英文界面。
///
/// dsh-go 用 `AppLocale.isEnglish`（用户选的语言优先，其次系统语言）。酒馆包里没有
/// 语言选择器，按系统语言判断：只要系统首选语言是英文就算英文，其余一律中文
/// （与 dsh-go `AppLocale.resolve` 的默认分支一致）。
bool get tavernIsEnglish {
  final locales = WidgetsBinding.instance.platformDispatcher.locales;
  final first = locales.isEmpty ? null : locales.first;
  return first?.languageCode == 'en';
}

/// 强调色预设的展示名（对应 dsh-go `AppL10n.phoneAccent*`）。
abstract final class AccentLabels {
  static const mist = '薄雾';
  static const daiqing = '黛青';
  static const dusk = '暮色';
  static const turquoise = '青绿';
  static const amber = '琥珀';
  static const graphite = '石墨';
  static const custom = '自定义';
}
