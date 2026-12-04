/// 快捷回复：几句话经常要发，点一下就到输入框。
///
/// 从 dsh-go 的 `app/lib/tavern/tavern_quick_replies.dart` 搬过来。
/// 源码是一个 riverpod `Notifier<List<String>>`，这里换成普通的
/// `ChangeNotifier`——行为一样（读一次、改了就落 preferences、所有卡共用
/// 一份），但不引入任何状态容器，页面挂个 listener 就能用。
library;

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

class TavernQuickReplies extends ChangeNotifier {
  static const String storageKey = 'tavern.quickReplies';

  /// 编辑面板里给的建议句。源码里首次启动就是空表，所以这里只在用户
  /// 主动点「添加」时才写进去，不自动塞。
  static const List<String> suggestions = <String>[
    '（继续）',
    '……',
    '*安静地看着你*',
    '我笑了一下，没接话。',
  ];

  List<String> _replies = const <String>[];

  /// 读过或改过之后就置位：晚到的读取不能把用户的修改冲掉。
  bool _settled = false;
  bool _disposed = false;

  List<String> get replies => _replies;

  /// 读一次持久化的列表。没有 preferences 后端（测试）时当空表。
  Future<void> load() async {
    List<String>? stored;
    try {
      stored = (await SharedPreferences.getInstance()).getStringList(storageKey);
    } on Object {
      stored = null;
    }
    if (_settled || _disposed) {
      return;
    }
    _settled = true;
    _replies = List<String>.unmodifiable(stored ?? const <String>[]);
    notifyListeners();
  }

  /// 整表替换；空行丢掉。
  Future<void> set(List<String> replies) async {
    _settled = true;
    _replies = List<String>.unmodifiable(<String>[
      for (final String reply in replies)
        if (reply.trim().isNotEmpty) reply,
    ]);
    _notify();
    try {
      await (await SharedPreferences.getInstance()).setStringList(storageKey, _replies);
    } on Object {
      // 存不下就算了：本次会话里已经生效，下次启动回到旧的那份。
    }
  }

  Future<void> add(String reply) => set(<String>[..._replies, reply]);

  Future<void> replaceAt(int index, String reply) =>
      set(<String>[..._replies]..[index] = reply);

  Future<void> removeAt(int index) => set(<String>[..._replies]..removeAt(index));

  void _notify() {
    if (_disposed) {
      return;
    }
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
