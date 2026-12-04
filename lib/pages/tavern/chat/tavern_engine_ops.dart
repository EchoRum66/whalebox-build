/// 酒馆的「引擎侧动作」：对一条已有回复再生成一次，有哪几种。
///
/// 对应 dsh-go 的 `Tavern.continueReply(chatId, nodeId)` 与 `Tavern.regenerate(chatId, nodeId)`
/// —— 那两个方法直接作用在消息节点上。鲸盒没有那套节点树引擎，只有 `deepseek_client` 的
/// 「system + 历史 + 一条 user」通道（而且没有 assistant 前缀续写），所以这两种动作只能表达成
/// 「一次请求 + 一条固定指令」。
///
/// 也就是说：**指令文本是这一层的事，业务层不该出现中文串**。改说法、加动作都只改这里。
/// 将来如果引擎通道支持 assistant 前缀（DeepSeek 的 prefix 续写），把 [TavernEngineOpSpec.instruction]
/// 置空、改成用前缀即可，调用方不用动。
library;

/// 一次请求要做的动作。
enum TavernEngineOp {
  /// 普通一轮：用户自己写的字就是这次请求的 user 内容。
  reply,

  /// 接着上一段写（源码 `continueReply`）：续在原回复后面，不新起一段。
  continueReply,

  /// 把上一条回复重新写一遍（源码 `regenerate`）：同上下文、换一种写法。
  regenerate,

  /// 模型替你写下一句（源码 `impersonate`）：结果填进输入框，不发送、不落盘。
  impersonate,
}

/// 一种动作的完整定义：这次请求发什么、结果要不要进历史。
class TavernEngineOpSpec {
  const TavernEngineOpSpec({
    required this.op,
    required this.instruction,
    required this.keepsHistory,
  });

  final TavernEngineOp op;

  /// 这次请求唯一的一条 user 内容。空串表示「用用户在输入框里写的字」（只有 [TavernEngineOp.reply]）。
  final String instruction;

  /// 结果是否作为新的一轮写进历史。
  ///
  /// 续写与重生成都是「替换上一次结果」，所以是 false —— 写进历史会把那次请求也留成一条
  /// 用户发言，读起来像自己在自言自语。
  final bool keepsHistory;

  bool get usesUserText => instruction.isEmpty;
}

/// 集中定义，可查、可测。
abstract final class TavernEngineOps {
  /// 接着写：不要把上一段复述一遍，从断点往下接。
  static const TavernEngineOpSpec continueReply = TavernEngineOpSpec(
    op: TavernEngineOp.continueReply,
    instruction: '接着上一段继续写，不要复述已经写过的内容，直接往下接。',
    keepsHistory: false,
  );

  /// 重新生成：同上下文、换个说法，长度与信息量尽量不变。
  static const TavernEngineOpSpec regenerate = TavernEngineOpSpec(
    op: TavernEngineOp.regenerate,
    instruction: '把上一段重新写一遍，换个写法，意思和长度尽量不变。',
    keepsHistory: false,
  );

  /// 用户自己写字的那一轮。
  static const TavernEngineOpSpec reply = TavernEngineOpSpec(
    op: TavernEngineOp.reply,
    instruction: '',
    keepsHistory: true,
  );

  /// 替你写一句：以「我」的口吻续一句，放进输入框等用户改。
  static const TavernEngineOpSpec impersonate = TavernEngineOpSpec(
    op: TavernEngineOp.impersonate,
    instruction: '以「我」的口吻接着写一句，作为我的下一句发言，只写这一句。',
    keepsHistory: false,
  );

  static const List<TavernEngineOpSpec> all = <TavernEngineOpSpec>[reply, continueReply, regenerate, impersonate];

  /// 按动作取定义；未知动作退回普通一轮。
  static TavernEngineOpSpec of(TavernEngineOp op) => switch (op) {
        TavernEngineOp.continueReply => continueReply,
        TavernEngineOp.regenerate => regenerate,
        TavernEngineOp.impersonate => impersonate,
        TavernEngineOp.reply => reply,
      };
}
