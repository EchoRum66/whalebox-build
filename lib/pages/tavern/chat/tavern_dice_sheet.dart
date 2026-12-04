// 掷骰面板：选骰子、掷、把结果放进输入框。
//
// 照 dsh-go `ui/tavern/tavern_dice_sheet.dart` 整块搬入。见 docs/design/roleplay-ui.md
// §6 / §11：数字先滚一下再落定（减弱动效时不滚），落定时轻震一下。
//
// **未实现：引擎掷骰。** 源码在真酒馆里会把这次掷骰交给引擎（`TavernRollIntent.submit`
// 配 `tavernKeepRollIntent` / `tavernRollIntent` / `tavernForgetRollIntent`）：结果由引擎
// 落库，没确认时可以「再查一次」而不是重掷，失败还有忙碌 / 被关掉 / 存不下几种回执。
// 鲸盒没有那套 tavern 工具通道（`package:dsh_tavern` 的 intent 链），所以这里只有本地
// 掷骰（`math.Random`）：不落库、不可重查，面板里也如实说明。没有留 `_pending` 那种
// 永远走不到的状态位。
//
// 与源码的差异：
//  - 骰子选择从 riverpod `tavernDiceProvider` 换成面板自己持有 [TavernDice]（初值入参）；
//  - 随机数用面板自己的 `math.Random`；
//  - 文案直接从 dsh-go 的 `tavern_zh.arb` 抄中文字面量。

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../feel/feel.dart';
import '../../../tavern_ui/tavern_ui.dart';
import '../slash/tavern_dice.dart';

/// 打开掷骰面板：返回要放进输入框的那一行，直接关掉时返回 null。
Future<String?> showTavernDiceSheet(BuildContext context, {required TavernDice dice}) =>
    showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => TavernTheme(
        child: _SheetShell(child: TavernDiceSheet(initial: dice)),
      ),
    );

/// 一次投掷要放进聊天的那一行：🎲 2d6+1 掷出 9（3 + 5 + 1）。
///
/// 与 `lib/pages/tavern/slash/tavern_dice.dart` 的 [tavernRollLine] 是同一个函数，
/// 这里只换一个更好读的名字给页面层用。
String tavernRollLineOf(TavernRoll roll) => tavernRollLine(roll);

/// 面板本体：自己持有当前骰子与这一次的结果。
class TavernDiceSheet extends StatefulWidget {
  const TavernDiceSheet({super.key, required this.initial});

  /// 打开时的骰子（一般沿用上一次的选择）。
  final TavernDice initial;

  /// 数字翻滚多久落定。
  static const tumble = Duration(milliseconds: 560);
  static const tick = Duration(milliseconds: 70);

  @override
  State<TavernDiceSheet> createState() => _TavernDiceSheetState();
}

class _TavernDiceSheetState extends State<TavernDiceSheet> {
  final math.Random _random = math.Random();

  late TavernDice _dice = widget.initial;

  /// 这一次掷出来的结果；null 表示还没掷过（或换了骰子）。
  TavernRoll? _roll;

  /// 大号数字此刻显示什么：滚动时是随机的一面，落定后是总数。
  String? _shown;

  Timer? _tumble;

  /// 正在滚（翻滚动画没结束）。
  bool get _rolling => _tumble != null;

  @override
  void dispose() {
    _tumble?.cancel();
    super.dispose();
  }

  void _choose(TavernDice dice) {
    // 还在滚就先别换：落定的是当初那颗骰子的结果。
    if (_rolling) return;
    setState(() {
      _dice = dice;
      // 换了骰子，之前掷出来的就不再对应它了。
      _roll = null;
      _shown = null;
    });
  }

  void _throw() {
    final dice = _dice;
    final roll = dice.roll(_random);

    void land() {
      _tumble?.cancel();
      setState(() {
        _tumble = null;
        _roll = roll;
        _shown = '${roll.total}';
      });
      Feel.tap();
    }

    _tumble?.cancel();
    if (AppMotion.reduced(context)) {
      land();
      return;
    }
    // 560 / 70 = 8 帧：先滚 7 次随机面，第 8 拍落定。
    int left = TavernDiceSheet.tumble.inMilliseconds ~/ TavernDiceSheet.tick.inMilliseconds;
    setState(() {
      _tumble = Timer.periodic(TavernDiceSheet.tick, (_) {
        if (!mounted) return;
        if (--left <= 0) {
          land();
        } else {
          setState(() => _shown = '${dice.lowest + _random.nextInt(dice.highest - dice.lowest + 1)}');
        }
      });
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dsh = DshColors.of(context);
    final dice = _dice;
    final roll = _roll;
    // 正在滚时什么都还没落定。
    final settled = _rolling ? null : roll;
    final working = settled?.working;
    final big = AppType.tabular(
      (theme.textTheme.displaySmall ?? const TextStyle(fontSize: 36)).copyWith(fontWeight: FontWeight.w600),
    );
    final label = theme.textTheme.bodyLarge;
    final value = AppType.tabular(
      (theme.textTheme.titleMedium ?? const TextStyle(fontSize: 16)).copyWith(fontWeight: FontWeight.w600),
    );

    Widget stepper({
      required String title,
      required String shown,
      required String fewer,
      required String more,
      required VoidCallback? onFewer,
      required VoidCallback? onMore,
      required String name,
    }) =>
        Row(
          children: [
            Expanded(child: Text(title, style: label)),
            StepKey(
              key: ValueKey('tavern-dice-$name-down'),
              icon: AppIcons.decrement,
              tooltip: fewer,
              onPressed: onFewer,
            ),
            SizedBox(
              width: 56,
              child: Text(shown, key: ValueKey('tavern-dice-$name'), textAlign: TextAlign.center, style: value),
            ),
            StepKey(
              key: ValueKey('tavern-dice-$name-up'),
              icon: AppIcons.increment,
              tooltip: more,
              onPressed: onMore,
            ),
          ],
        );

    return SingleChildScrollView(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SheetTitleBar('掷骰'),
          Padding(
            padding: const EdgeInsets.fromLTRB(SheetTitleBar.inset, 0, SheetTitleBar.inset, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // 掷出来的是什么。
                SheetCard(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
                  child: Semantics(
                    liveRegion: true,
                    label: settled == null ? dice.notation : tavernRollLineOf(settled),
                    excludeSemantics: true,
                    child: Column(
                      children: [
                        SizedBox(
                          height: 56,
                          child: Center(
                            child: _shown == null
                                ? Text(dice.notation, style: big.copyWith(color: dsh.textTertiary))
                                : RollingCount(_shown!, key: const ValueKey('tavern-dice-total'), style: big),
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          settled == null ? ' ' : (working == null ? dice.notation : '${dice.notation} · $working'),
                          key: const ValueKey('tavern-dice-working'),
                          textAlign: TextAlign.center,
                          style: AppType.tabular(
                            (theme.textTheme.bodyMedium ?? const TextStyle(fontSize: 14))
                                .copyWith(color: theme.colorScheme.onSurfaceVariant),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                // 在结果下方居中，跟大号的数字一样。
                Wrap(
                  alignment: WrapAlignment.center,
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final sides in tavernDiceSides)
                      CapsuleChoiceChip(
                        key: ValueKey('tavern-dice-d$sides'),
                        label: 'd$sides',
                        selected: dice.sides == sides,
                        onSelected: () => _choose(dice.copyWith(sides: sides)),
                      ),
                  ],
                ),
                const SizedBox(height: 16),
                stepper(
                  name: 'count',
                  title: '个数',
                  shown: '${dice.count}',
                  fewer: '少一个骰子',
                  more: '多一个骰子',
                  onFewer: dice.count > 1 ? () => _choose(dice.copyWith(count: dice.count - 1)) : null,
                  onMore: dice.count < tavernDiceMaxCount ? () => _choose(dice.copyWith(count: dice.count + 1)) : null,
                ),
                const SizedBox(height: 12),
                stepper(
                  name: 'modifier',
                  title: '加值',
                  shown: dice.modifier > 0 ? '+${dice.modifier}' : '${dice.modifier}',
                  fewer: '加值减 1',
                  more: '加值加 1',
                  onFewer:
                      dice.modifier > -tavernDiceMaxModifier ? () => _choose(dice.copyWith(modifier: dice.modifier - 1)) : null,
                  onMore:
                      dice.modifier < tavernDiceMaxModifier ? () => _choose(dice.copyWith(modifier: dice.modifier + 1)) : null,
                ),
                const SizedBox(height: 20),
                Row(
                  children: [
                    Expanded(
                      child: roll == null
                          ? FilledButton(
                              key: const ValueKey('tavern-dice-roll'),
                              onPressed: _rolling ? null : _throw,
                              child: const Text('掷'),
                            )
                          : OutlinedButton(
                              key: const ValueKey('tavern-dice-roll'),
                              onPressed: _rolling ? null : _throw,
                              child: const Text('再掷一次'),
                            ),
                    ),
                    if (roll != null) ...[
                      const SizedBox(width: 12),
                      Expanded(
                        child: FilledButton(
                          key: const ValueKey('tavern-dice-use'),
                          onPressed: _rolling ? null : () => Navigator.of(context).pop(tavernRollLineOf(roll)),
                          child: const Text('放进输入框'),
                        ),
                      ),
                    ],
                  ],
                ),
                // 引擎掷骰没做，明着说一句，不拿假逻辑顶。
                const SizedBox(height: 10),
                Text(
                  '这里的掷骰只在本机进行：结果不会记进会话，也不能事后重查。',
                  key: const ValueKey('tavern-dice-engine-note'),
                  textAlign: TextAlign.center,
                  style: (theme.textTheme.bodySmall ?? const TextStyle(fontSize: 12)).copyWith(color: dsh.textTertiary),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// 底部弹层的外壳：拖手柄 + 玻璃底 + 底部安全区。
class _SheetShell extends StatelessWidget {
  const _SheetShell({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 24),
      child: SafeArea(
        top: false,
        child: GlassSurface(
          tier: GlassTier.sheet,
          borderRadius: AppShape.radiusXl,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // 拖手柄：下划即关，与标题栏右侧的圆键并存（本面板走 button 关闭）。
              Container(
                margin: const EdgeInsets.only(top: 8, bottom: 4),
                width: 36,
                height: 4,
                decoration: ShapeDecoration(
                  color: theme.colorScheme.onSurfaceVariant.withValues(alpha: 0.35),
                  shape: const StadiumBorder(),
                ),
              ),
              Flexible(child: child),
            ],
          ),
        ),
      ),
    );
  }
}
