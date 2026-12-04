// 掷骰面板的冒烟测试：能构建、按「掷」之后数字会落定成一个总数。
//
// 落定走的是面板自己的 Timer（560ms / 70ms 一拍），所以这里直接 pump 700ms。

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:whalebox/pages/tavern/chat/tavern_dice_sheet.dart';
import 'package:whalebox/pages/tavern/slash/tavern_dice.dart';
import 'package:whalebox/tavern_ui/tavern_ui.dart';

// TavernTheme 必须在 MaterialApp 之内：MaterialApp 自带一层 Theme，
// 包在外面会被它整个盖掉，DshColors 这类 extension 就拿不到了。
Widget _app(Widget child) => MaterialApp(
      theme: tavernThemeData(brightness: Brightness.dark),
      home: Scaffold(body: child),
    );

void main() {
  testWidgets('面板能构建：标题、骰子胶囊、两个步进器、掷骰按钮', (tester) async {
    await tester.pumpWidget(_app(const TavernDiceSheet(initial: TavernDice())));
    await tester.pumpAndSettle();

    expect(find.text('掷骰'), findsOneWidget);
    for (final sides in tavernDiceSides) {
      expect(find.byKey(ValueKey('tavern-dice-d$sides')), findsOneWidget);
    }
    expect(find.byKey(const ValueKey('tavern-dice-count')), findsOneWidget);
    expect(find.byKey(const ValueKey('tavern-dice-modifier')), findsOneWidget);
    expect(find.byKey(const ValueKey('tavern-dice-roll')), findsOneWidget);
    // 还没掷过：没有「放进输入框」。
    expect(find.byKey(const ValueKey('tavern-dice-use')), findsNothing);
  });

  testWidgets('按「掷」后数字落定：出现总数与「放进输入框」', (tester) async {
    await tester.pumpWidget(_app(const TavernDiceSheet(initial: TavernDice(count: 1, sides: 20))));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('tavern-dice-roll')));
    // 翻滚中：按钮还在（变成「再掷一次」要等落定后的 roll 赋值，这里只等时间）。
    await tester.pump(const Duration(milliseconds: 700));

    expect(find.byKey(const ValueKey('tavern-dice-total')), findsOneWidget);
    expect(find.byKey(const ValueKey('tavern-dice-use')), findsOneWidget);
    expect(find.text('再掷一次'), findsOneWidget);

    // 落定的文本得是一个 1–20 的整数（外加可能的说明行）。
    final total = tester.widget<RollingCount>(find.byKey(const ValueKey('tavern-dice-total')));
    final value = int.tryParse(total.text);
    expect(value, isNotNull);
    expect(value, inInclusiveRange(1, 20));
  });
}
