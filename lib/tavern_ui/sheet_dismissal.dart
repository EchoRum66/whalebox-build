// 弹层的「关闭方式」标记（照 dsh-go `ui/common/sheet_dismissal.dart` 裁剪）。
//
// 原文件还有 `SheetDragHolds`（可拖拽弹层"内容有未保存输入时不许拖走"）。酒馆视觉包
// 不接管弹层拖拽，只留 [SheetTitleBar] 用得到的那个枚举与作用域，其余剪掉。

import 'package:flutter/widgets.dart';

/// 一个弹层只有一种关闭方式：拖手柄，或标题栏右侧的圆键。
enum SheetDismissal { drag, button }

/// 沿继承树说明当前弹层用哪种关闭方式。
class SheetDismissScope extends InheritedWidget {
  const SheetDismissScope({super.key, required this.dismissal, required super.child});

  final SheetDismissal dismissal;

  /// 没包这一层时按独立标题行处理（带显式关闭键）。
  static SheetDismissal of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<SheetDismissScope>()?.dismissal ?? SheetDismissal.button;

  @override
  bool updateShouldNotify(SheetDismissScope oldWidget) => dismissal != oldWidget.dismissal;
}
