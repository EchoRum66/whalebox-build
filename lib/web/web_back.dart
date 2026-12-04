import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

/// 系统返回键在网页里的一步（照 dsh-go 的 `web_back.dart`）。
///
/// 为什么不直接用 WebView 的 history：DSH Web 把「你在哪」放在组件状态里，
/// 既不 pushState 也不改 URL，所以 history 里没有「打开的设置面板」这一层。
/// 只用 goBack 会一步跳过还开着的弹层，甚至直接退出应用。
///
/// 顺序：先问页面（`window.__dshAppBack()`）→ 再退 WebView 历史 → 最后才离开。
enum WebBackOutcome {
  /// 页面自己退了一步（关掉弹层/抽屉/右侧面板/插件页）。
  page,

  /// WebView 在历史里退了一步。
  history,

  /// 离开本页/本应用。
  leave,

  /// 等待期间页面没了：这一按作废。
  dropped,
}

/// 页面能回答的步骤。
abstract final class WebBack {
  /// 问页面退一步；没有这个函数就返回 `'none'`。
  static const script =
      "window.__dshAppBack ? window.__dshAppBack() : 'none'";

  /// 页面最多多久必须回答：卡在长任务里的渲染进程就当它答不出。
  static const answerTimeout = Duration(seconds: 2);

  /// 页面说「我退了」的合法答案（`none` 不算）。
  @visibleForTesting
  static const steps = <String>{'layer', 'popup', 'drawer', 'panel', 'page', 'chat'};

  /// Android 会把 JS 结果包成 JSON 字符串（带引号）；只有已知步骤才算数。
  static bool tookStep(Object? answer) {
    var value = answer;
    if (value is String && value.length >= 2 && value.startsWith('"')) {
      try {
        value = jsonDecode(value);
      } on FormatException {
        return false;
      }
    }
    return value is String && steps.contains(value);
  }
}

/// 串行执行返回键：一按一步、上一步做完再做下一步。
///
/// 串行的必要性：连按两下时，第二下不该看到第一下做到一半的界面（同一个
/// 对话框被问两次 Escape）。
class WebBackDispatcher {
  WebBackDispatcher({
    required this.askPage,
    required this.canGoBack,
    required this.goBack,
    required this.leave,
    this.isActive,
    this.answerTimeout = WebBack.answerTimeout,
  });

  /// 在页面里跑 [WebBack.script]；页面不可问时返回 null。
  final Future<Object?>? Function() askPage;
  final Future<bool> Function() canGoBack;
  final Future<void> Function() goBack;
  final Future<void> Function() leave;

  /// 页面没了之后返回 false：排队中的按键直接作废。
  final bool Function()? isActive;

  final Duration answerTimeout;

  Future<void> _last = Future<void>.value();

  /// 按一次返回；完成后告诉调用方这一按去了哪里。
  Future<WebBackOutcome> press() {
    final done = _last.then((_) => _step());
    _last = done.then<void>((_) {}, onError: (_) {});
    return done;
  }

  Future<WebBackOutcome> _step() async {
    if (!(isActive?.call() ?? true)) return WebBackOutcome.dropped;
    final asked = askPage();
    if (asked != null) {
      Object? answer;
      try {
        answer = await asked.timeout(answerTimeout);
      } catch (_) {
        // 超时或页面没有 DOM：当作它没什么可退。
      }
      if (WebBack.tookStep(answer)) return WebBackOutcome.page;
      if (!(isActive?.call() ?? true)) return WebBackOutcome.dropped;
    }
    var history = false;
    try {
      history = await canGoBack();
    } catch (_) {}
    if (!(isActive?.call() ?? true)) return WebBackOutcome.dropped;
    if (history) {
      await goBack();
      return WebBackOutcome.history;
    }
    await leave();
    return WebBackOutcome.leave;
  }
}
