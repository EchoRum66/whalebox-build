/// 骰子：桌面上常见的那几种，在手机上滚。
///
/// 从 dsh-go 的 `app/lib/tavern/tavern_dice.dart` 搬过来。源码里的
/// `TavernDiceChoice`（Notifier）和 `tavernDiceRandomProvider` 换成了
/// 一个普通可变类 + 调用方自己持有的 `math.Random`，不引入 riverpod。
library;

import 'dart:math' as math;

/// 能选的骰子面数。
const List<int> tavernDiceSides = <int>[4, 6, 8, 10, 12, 20, 100];

const int tavernDiceMaxCount = 10;
const int tavernDiceMaxModifier = 20;

/// 要滚什么：[count] 个 [sides] 面骰，加 [modifier]。
class TavernDice {
  const TavernDice({this.count = 1, this.sides = 20, this.modifier = 0});

  final int count;
  final int sides;
  final int modifier;

  /// 桌面写法：1d20、2d6+1、3d8-2。
  String get notation {
    final String suffix = switch (modifier) {
      0 => '',
      > 0 => '+$modifier',
      _ => '$modifier',
    };
    return '${count}d$sides$suffix';
  }

  int get lowest => count + modifier;

  int get highest => count * sides + modifier;

  TavernDice copyWith({int? count, int? sides, int? modifier}) => TavernDice(
        count: (count ?? this.count).clamp(1, tavernDiceMaxCount),
        sides: sides ?? this.sides,
        modifier: (modifier ?? this.modifier)
            .clamp(-tavernDiceMaxModifier, tavernDiceMaxModifier),
      );

  TavernRoll roll(math.Random random) => TavernRoll(
        this,
        <int>[for (int i = 0; i < count; i++) 1 + random.nextInt(sides)],
      );

  /// [notation]（1d20、2d6+1、d8-2）解析回骰子；不像写法时返回 null。
  static TavernDice? parse(String notation) {
    final Match? match = RegExp(r'^(\d*)d(\d+)([+-]\d+)?$').firstMatch(notation);
    if (match == null) {
      return null;
    }
    return TavernDice(
      count: match.group(1)!.isEmpty ? 1 : int.parse(match.group(1)!),
      sides: int.parse(match.group(2)!),
      modifier: match.group(3) == null ? 0 : int.parse(match.group(3)!),
    );
  }
}

/// 一次投掷：每颗骰子的点数，以及加上修正后的总数。
class TavernRoll {
  const TavernRoll(this.dice, this.faces);

  final TavernDice dice;
  final List<int> faces;

  int get total => faces.fold<int>(0, (int sum, int face) => sum + face) + dice.modifier;

  /// 总数是怎么来的（3 + 5 + 1）；一颗骰子又没有修正时为 null。
  String? get working {
    if (faces.length == 1 && dice.modifier == 0) {
      return null;
    }
    final String modifier = switch (dice.modifier) {
      0 => '',
      > 0 => ' + ${dice.modifier}',
      _ => ' - ${-dice.modifier}',
    };
    return '${faces.join(' + ')}$modifier';
  }
}

/// 放进输入框的那一行，格式照 `tavern_zh.arb` 的两条文案：
/// `tavernDiceLine` = `🎲 {notation} 掷出 {total}{working}`，
/// `tavernDiceWorking` = `（{working}）`。
String tavernRollLine(TavernRoll roll) {
  final String? working = roll.working;
  return '🎲 ${roll.dice.notation} 掷出 ${roll.total}'
      '${working == null ? '' : '（$working）'}';
}

/// 最近一次选的骰子，只在 App 开着的时候有效（源码同样不落盘）。
class TavernDiceChoice {
  TavernDice _value = const TavernDice();

  TavernDice get value => _value;

  void select(TavernDice dice) => _value = dice;
}
