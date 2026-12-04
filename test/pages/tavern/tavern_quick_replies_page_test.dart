// 快捷回复页的冒烟测试：空态能画、有内容能画出每一行。
//
// 只验证「拿真实数据源能构建出来、该有的行都在」，不验像素。

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:whalebox/pages/tavern/chat/tavern_quick_replies_page.dart';
import 'package:whalebox/pages/tavern/slash/tavern_quick_replies.dart';
import 'package:whalebox/tavern_ui/tavern_ui.dart';

// TavernTheme 的皮肤直接交给 MaterialApp.theme：包在 MaterialApp 外面会被它
// 自带的那层 Theme 盖掉，DshColors 这类 extension 就取不到了。
Widget _app(Widget child) => MaterialApp(
      theme: tavernThemeData(brightness: Brightness.dark),
      home: child,
    );

void main() {
  setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

  testWidgets('空态：显示「还没有快速回复」与「加一条」', (tester) async {
    final quick = TavernQuickReplies();
    await tester.pumpWidget(_app(TavernQuickRepliesPage(quick: quick)));
    await tester.pumpAndSettle();

    expect(find.text('快速回复'), findsOneWidget);
    expect(find.text('还没有快速回复'), findsOneWidget);
    expect(find.text('加一条'), findsOneWidget);

    quick.dispose();
  });

  testWidgets('有内容：每行一个 SettingsTile，末尾还有「加一条」', (tester) async {
    final quick = TavernQuickReplies();
    await quick.set(<String>['（继续）', '*安静地看着你*']);

    await tester.pumpWidget(_app(TavernQuickRepliesPage(quick: quick)));
    await tester.pumpAndSettle();

    expect(find.text('（继续）'), findsOneWidget);
    expect(find.text('*安静地看着你*'), findsOneWidget);
    expect(find.byKey(const ValueKey('tavern-qr-row-0')), findsOneWidget);
    expect(find.byKey(const ValueKey('tavern-qr-row-1')), findsOneWidget);
    expect(find.byKey(const ValueKey('tavern-qr-add')), findsOneWidget);
    // 有内容时不再画空态。
    expect(find.text('还没有快速回复'), findsNothing);

    quick.dispose();
  });
}
