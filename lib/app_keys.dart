import 'package:flutter/material.dart';

/// 全局 key：原生页要能被「网页发起的调用」推起来，而桥的调用方往往没有
/// BuildContext（它只是 JavaScriptChannel 的回调）。所以导航与 SnackBar
/// 都走这里。
abstract final class AppKeys {
  /// 根 Navigator。
  static final GlobalKey<NavigatorState> navigator = GlobalKey<NavigatorState>();

  /// 根 ScaffoldMessenger（Toast 风格提示）。
  static final GlobalKey<ScaffoldMessengerState> messenger =
      GlobalKey<ScaffoldMessengerState>();
}
