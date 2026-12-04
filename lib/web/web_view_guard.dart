import 'package:flutter/foundation.dart';

import '../core/whale_prefs.dart';

/// 崩溃守卫（鲸盒版，与 dsh-go 的 `web_view_guard.dart` 同职责、不同手段）。
///
/// **照搬不了的根因**：dsh-go 自己写了 platform view（`IslandsPlugin`），
/// 能把 `WebViewClient.onRenderProcessGone` 包出来，渲染进程一死就换成
/// 「网页已关闭 · 重新打开」。鲸盒用的是官方 `webview_flutter`，它没有暴露
/// 设置 WebViewClient 的入口，也就接不到这个回调——渲染进程被系统回收时，
/// 进程会一起没（不是我们能 catch 的 Dart 异常）。
///
/// 所以这里做的是**进程级兜底**，把能确定的三件事做掉：
///  1. 进入网页前写「会话未正常结束」标记，正常退出时清掉；
///  2. 下次冷启动发现标记还在 → 说明上次是被系统杀掉的，提示一次并照常重建；
///  3. 记录次数，诊断页能看到「上次非正常退出」，不用靠用户描述。
///
/// 真要接 render-process-gone，需要换自写 platform view（或 fork
/// webview_flutter_android），那是另一个量级的改动，见 verify 文档的缺口清单。
class WebViewGuard {
  WebViewGuard(this._prefs);

  final WhalePrefs? _prefs;

  /// 进入网页（attach 成功、开始 loadUrl）时调用。
  void markAlive() {
    _prefs?.webSessionAlive = true;
  }

  /// 正常离开（dispose）时调用。
  void markClean() {
    _prefs?.webSessionAlive = false;
  }

  /// 上次是否是「没走正常退出」的。读一次就把标记清掉，避免反复提示。
  bool consumeUncleanExit() {
    final prefs = _prefs;
    if (prefs == null) return false;
    final unclean = prefs.webSessionAlive;
    if (unclean) {
      prefs.webSessionAlive = false;
      prefs.webCrashCount = prefs.webCrashCount + 1;
      debugPrint('WebViewGuard: 上次网页会话没有正常结束（累计 ${prefs.webCrashCount} 次）');
    }
    return unclean;
  }
}
