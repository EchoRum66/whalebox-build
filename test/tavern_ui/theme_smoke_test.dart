// 酒馆视觉包的冒烟测试：证明 TavernTheme 子树里 DshColors / DshSurfaces /
// 排版 / 形状 / 玻璃都能正常取到，且基础件都能构建。

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:whalebox/feel/feel.dart';
import 'package:whalebox/tavern_ui/tavern_ui.dart';

void main() {
  testWidgets('TavernTheme 注册了 DshColors / DshSurfaces / 排版 / 形状', (tester) async {
    late BuildContext ctx;
    await tester.pumpWidget(
      MaterialApp(
        home: TavernTheme(
          brightness: Brightness.dark,
          child: Builder(
            builder: (c) {
              ctx = c;
              return const SizedBox();
            },
          ),
        ),
      ),
    );
    // DshColors.of / DshSurfaces.of 内部是 `!`，取不到就会抛。
    expect(DshColors.of(ctx), isNotNull);
    expect(DshSurfaces.of(ctx), isNotNull);
    expect(Theme.of(ctx).textTheme.titleLarge, isNotNull);
    expect(AppType.tabular(const TextStyle()).fontFeatures, isNotEmpty);
    expect(AppShape.radiusLg, isA<BorderRadius>());
  });

  testWidgets('明暗两档都能装配', (tester) async {
    for (final b in Brightness.values) {
      await tester.pumpWidget(
        MaterialApp(home: TavernTheme(brightness: b, child: const Scaffold(body: SizedBox()))),
      );
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('基础件在 TavernTheme 子树里都能构建', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: TavernTheme(
          brightness: Brightness.light,
          child: Scaffold(
            body: SingleChildScrollView(
              child: Column(
                children: [
                  SheetTitleBar('标题'),
                  SheetSectionLabel('分组'),
                  Pressable(child: const Text('按我')),
                  CapsuleChoiceChip(label: '全部', selected: true, onSelected: () {}),
                  const GlassSurface(child: Text('玻璃')),
                  const SheetCard(child: Text('卡片')),
                  StepKey(icon: Icons.remove, tooltip: '减一', onPressed: () {}),
                  const RollingCount('12'),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    expect(tester.takeException(), isNull);
  });

  test('Feel 的三个常用动作 API 保持原样', () {
    // 只取方法引用，确认签名没变（不真的触发震动通道）。
    final void Function() tick = Feel.tick;
    final void Function() tap = Feel.tap;
    final void Function() thud = Feel.thud;
    expect(tick, isNotNull);
    expect(tap, isNotNull);
    expect(thud, isNotNull);
  });
}
