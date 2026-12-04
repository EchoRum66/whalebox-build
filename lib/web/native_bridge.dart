import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../native/native_services.dart';

/// JS → Dart 的桥。
///
/// 协议（JSON 字符串，走 `WhaleBridge` 这个 JavaScriptChannel）：
/// ```jsonc
/// // 网页 → 原生
/// {"i":"w1","m":"camera","a":{"attach":true}}
/// // 原生 → 网页（成功）
/// window.__wbxSettle("w1", true, {"path":"...","dataUrl":"..."})
/// // 原生 → 网页（失败）
/// window.__wbxSettle("w1", false, {"code":"denied","message":"没有相机权限"})
/// ```
///
/// 三条硬约束：
///  1. 白名单：只有 [NativeServices.allowedMethods] 里的方法会被转发；
///  2. 失败必须 reject：任何分支都要回到网页，不能让 Promise 悬死；
///  3. 每次调用都有超时兜底（[callTimeout]），超时按 `failed` 拒绝。
class NativeBridge {
  NativeBridge({required WebViewController controller}) : _controller = controller;

  /// JavaScriptChannel 的名字。改这里必须同步改 assets/js/mobile_boot.js。
  static const String channelName = 'WhaleBridge';

  /// 单次调用的超时。比网页侧（30s）短，让结构化错误先到。
  static const Duration callTimeout = Duration(seconds: 25);

  /// 失败码清单（关于页要展示，也是契约测试的比对对象）。
  static const List<String> failureCodes = <String>[
    'cancelled',
    'denied',
    'tooLarge',
    'failed',
  ];

  final WebViewController _controller;

  /// id → 超时定时器。
  final Map<String, Timer> _timers = <String, Timer>{};

  /// 已经回过网页的 id，用于防止「超时后又成功」造成二次 settle。
  final Set<String> _settled = <String>{};

  /// 记录最近一次失败，设置页的「诊断」会读它。
  String? lastError;

  /// 收到网页消息。由 `addJavaScriptChannel(onMessageReceived:)` 直接挂上。
  Future<void> handleMessage(JavaScriptMessage message) async {
    final Object? decoded;
    try {
      decoded = jsonDecode(message.message);
    } catch (error) {
      debugPrint('NativeBridge: 无法解析消息 $error');
      return;
    }
    if (decoded is! Map) return;

    final id = decoded['i'];
    final method = decoded['m'];
    if (id is! String || method is! String) {
      debugPrint('NativeBridge: 消息缺少 i/m 字段');
      return;
    }
    final rawArgs = decoded['a'];
    final args = rawArgs is Map
        ? rawArgs.map((key, value) => MapEntry(key.toString(), value))
        : <String, dynamic>{};

    if (!NativeServices.allowedMethods.contains(method)) {
      await _reject(
        id,
        BridgeException(BridgeErrorCode.failed, '方法不在白名单：$method'),
      );
      return;
    }

    _settled.remove(id);
    _timers[id]?.cancel();
    _timers[id] = Timer(callTimeout, () {
      // 超时也走 reject，网页侧的 finally 一定能跑到。
      unawaited(
        _reject(
          id,
          BridgeException(
            BridgeErrorCode.failed,
            '原生调用超时（$method，${callTimeout.inSeconds}s）',
          ),
        ),
      );
    });

    try {
      final result = await NativeServices.instance.invoke(method, args);

      // 相机要求直接进附件：拿到 dataUrl 后立刻调网页侧的注入函数，
      // 把它写进页面里已有的 <input type="file">。
      if (method == 'camera' && args['attach'] == true) {
        final dataUrl = result['dataUrl'] as String?;
        if (dataUrl != null && dataUrl.isNotEmpty) {
          final attached = await _attachToPage(
            dataUrl,
            (result['name'] as String?) ?? 'photo.jpg',
            (result['mime'] as String?) ?? 'image/jpeg',
          );
          result['attached'] = attached;
          if (!attached) {
            result['attachError'] = '网页里没有找到附件输入框，图片已保存到缓存目录';
          }
        }
      }

      await _resolve(id, result);
    } on BridgeException catch (error) {
      lastError = error.toString();
      await _reject(id, error);
    } catch (error, stack) {
      lastError = '$error';
      debugPrint('NativeBridge: $method 失败 $error\n$stack');
      await _reject(
        id,
        BridgeException(BridgeErrorCode.failed, '原生调用失败：$error'),
      );
    } finally {
      _timers.remove(id)?.cancel();
    }
  }

  /// 把图片塞进网页的附件区。返回是否成功。
  Future<bool> _attachToPage(String dataUrl, String name, String mime) async {
    final script =
        'window.__wbxAttach && window.__wbxAttach(${jsonEncode(dataUrl)},'
        ' ${jsonEncode(name)}, ${jsonEncode(mime)}) === true';
    try {
      final result = await _controller.runJavaScriptReturningResult(script);
      // Android 返回 "true"/"false" 字符串，iOS 返回 bool。
      return result == true || result == 'true';
    } catch (error) {
      debugPrint('NativeBridge: 附件注入失败 $error');
      return false;
    }
  }

  Future<void> _resolve(String id, Map<String, dynamic> value) async {
    if (!_settled.add(id)) return;
    await _call('window.__wbxSettle(${jsonEncode(id)}, true, ${jsonEncode(value)});');
  }

  Future<void> _reject(String id, BridgeException error) async {
    if (!_settled.add(id)) return;
    lastError = error.message;
    await _call(
      'window.__wbxSettle(${jsonEncode(id)}, false, '
      '${jsonEncode(<String, dynamic>{'code': error.code.name, 'message': error.message})});',
    );
  }

  Future<void> _call(String script) async {
    try {
      await _controller.runJavaScript(script);
    } catch (error) {
      // 页面已经跳走或 WebView 已销毁：这里没有补救手段，记一笔即可。
      debugPrint('NativeBridge: 回写网页失败 $error');
    }
  }

  /// 释放所有定时器（WebView 销毁时调用）。
  void dispose() {
    for (final timer in _timers.values) {
      timer.cancel();
    }
    _timers.clear();
    _settled.clear();
  }
}
