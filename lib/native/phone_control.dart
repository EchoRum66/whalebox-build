import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// 手机操控（无障碍）通道。
///
/// Kotlin 侧是 [WhaleAccessibilityService]，通道挂在 Activity 上再转发（服务
/// 没有 FlutterEngine）。服务没连上时所有方法都返回「不可用」，绝不抛异常——
/// 网页问「能不能点」的时候，答案只能是能不能，不是一个异常。
const String kPhoneChannel = 'io.github.echorum66.whalebox/phone';

/// 一条可访问节点（读屏树的扁平化结果）。
class PhoneNode {
  const PhoneNode({
    required this.text,
    required this.description,
    required this.className,
    required this.packageName,
    required this.clickable,
    required this.editable,
    required this.scrollable,
    required this.left,
    required this.top,
    required this.right,
    required this.bottom,
    required this.depth,
  });

  final String text;
  final String description;
  final String className;
  final String packageName;
  final bool clickable;
  final bool editable;
  final bool scrollable;
  final int left;
  final int top;
  final int right;
  final int bottom;
  final int depth;

  /// 人能认出的标签：文本优先，其次描述，再其次类名。
  String get label {
    if (text.trim().isNotEmpty) return text.trim();
    if (description.trim().isNotEmpty) return description.trim();
    final short = className.split('.').last;
    return short.isEmpty ? '（无标签）' : short;
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'text': text,
        'desc': description,
        'cls': className,
        'pkg': packageName,
        'clickable': clickable,
        'editable': editable,
        'scrollable': scrollable,
        'bounds': <int>[left, top, right, bottom],
      };

  static PhoneNode? tryParse(Object? raw) {
    if (raw is! Map) return null;
    final bounds = raw['bounds'];
    int at(int index) =>
        (bounds is List && bounds.length > index) ? (bounds[index] as num?)?.toInt() ?? 0 : 0;
    return PhoneNode(
      text: raw['text']?.toString() ?? '',
      description: raw['desc']?.toString() ?? '',
      className: raw['cls']?.toString() ?? '',
      packageName: raw['pkg']?.toString() ?? '',
      clickable: raw['clickable'] == true,
      editable: raw['editable'] == true,
      scrollable: raw['scrollable'] == true,
      left: at(0),
      top: at(1),
      right: at(2),
      bottom: at(3),
      depth: (raw['depth'] as num?)?.toInt() ?? 0,
    );
  }
}

/// 手机操控的调用口。
class PhoneControl {
  PhoneControl({MethodChannel? channel})
      : _channel = channel ?? const MethodChannel(kPhoneChannel);

  final MethodChannel _channel;

  /// 服务是否连上 / 用户是否在系统设置里勾选 / 三态。
  ///
  /// `state` 照 dsh-go 的 `PhoneControl.a11yState()`：
  /// `connected`（已连上）/ `enabled_not_connected`（设置里开着但没连上）/ `disabled`（没开）。
  Future<({bool connected, bool enabled, String state})> status() async {
    try {
      final result = await _channel.invokeMapMethod<String, Object?>('status');
      return (
        connected: result?['connected'] == true,
        enabled: result?['enabled'] == true,
        state: result?['state']?.toString() ?? 'disabled',
      );
    } on MissingPluginException {
      return (connected: false, enabled: false, state: 'disabled');
    } on PlatformException {
      return (connected: false, enabled: false, state: 'disabled');
    }
  }

  /// 读当前窗口的树（服务端已截到 400 节点 / 深度 24）。
  Future<List<PhoneNode>> tree() async {
    try {
      final raw = await _channel.invokeMethod<String>('tree') ?? '[]';
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const <PhoneNode>[];
      return decoded.map(PhoneNode.tryParse).whereType<PhoneNode>().toList(growable: false);
    } on MissingPluginException {
      return const <PhoneNode>[];
    } on PlatformException {
      return const <PhoneNode>[];
    } catch (_) {
      return const <PhoneNode>[];
    }
  }

  /// 事件里带的文本（最近若干条）。用于「节点读出来是空串」的那类 App。
  Future<List<String>> recentTexts() async {
    try {
      final raw = await _channel.invokeMethod<String>('texts') ?? '[]';
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const <String>[];
      return decoded.map((e) => e.toString()).toList(growable: false);
    } catch (_) {
      return const <String>[];
    }
  }

  /// 悬浮条状态：hidden / running / paused / stopped。
  Future<Map<String, Object?>> overlayStatus() async {
    try {
      final result = await _channel.invokeMapMethod<String, Object?>('overlayStatus');
      return result ?? const <String, Object?>{};
    } on MissingPluginException {
      return const <String, Object?>{};
    } on PlatformException {
      return const <String, Object?>{};
    }
  }

  /// 显示 / 收起悬浮条。
  Future<Map<String, Object?>> overlayShow(bool show) async {
    try {
      final result = await _channel.invokeMapMethod<String, Object?>(
        'overlayShow',
        <String, dynamic>{'show': show},
      );
      return result ?? const <String, Object?>{};
    } on MissingPluginException {
      return const <String, Object?>{};
    } on PlatformException {
      return const <String, Object?>{};
    }
  }

  /// 由设置页改变悬浮条状态（running / paused）。
  Future<Map<String, Object?>> setOverlayState(String state) async {
    try {
      final result = await _channel.invokeMapMethod<String, Object?>(
        'overlayState',
        <String, dynamic>{'state': state},
      );
      return result ?? const <String, Object?>{};
    } on MissingPluginException {
      return const <String, Object?>{};
    } on PlatformException {
      return const <String, Object?>{};
    }
  }

  Future<bool> tap(int x, int y) => _bool('tap', <String, dynamic>{'x': x, 'y': y});

  /// 常驻（A11yKeeper）的状态：是否期望开启、授权方式、最近一次恢复结果、
  /// 系统里是否勾选、是否已绑定、是否检测到 root、可复制的授权命令。
  Future<Map<String, Object?>> keeperStatus() async {
    try {
      final result = await _channel.invokeMapMethod<String, Object?>('keeperStatus');
      return result ?? const <String, Object?>{};
    } on MissingPluginException {
      return const <String, Object?>{};
    } on PlatformException {
      return const <String, Object?>{};
    }
  }

  /// 设置守夜人：期望状态 + 授权方式（self / shizuku / adb / root）。
  Future<Map<String, Object?>> keeperSet({
    required bool expected,
    required String mode,
  }) async {
    try {
      final result = await _channel.invokeMapMethod<String, Object?>('keeperSet', <String, dynamic>{
        'expected': expected,
        'mode': mode,
      });
      return result ?? const <String, Object?>{};
    } on MissingPluginException {
      return const <String, Object?>{};
    } on PlatformException {
      return const <String, Object?>{};
    }
  }

  Future<bool> swipe(int x1, int y1, int x2, int y2, {int durationMs = 300}) =>
      _bool('swipe', <String, dynamic>{
        'x1': x1,
        'y1': y1,
        'x2': x2,
        'y2': y2,
        'durationMs': durationMs,
      });

  Future<bool> global(String action) => _bool('global', <String, dynamic>{'action': action});

  /// 截图，返回 base64 PNG；拿不到时返回 null（API < 30、系统拒绝）。
  Future<String?> screenshot() async {
    try {
      return await _channel.invokeMethod<String>('screenshot');
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  Future<bool> _bool(String method, Map<String, dynamic> args) async {
    try {
      return await _channel.invokeMethod<bool>(method, args) ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  // ── 悬浮窗权限（走 capability 通道，挂在 Activity 上）──────────────

  static const MethodChannel _capability =
      MethodChannel('io.github.echorum66.whalebox/capability');

  /// 系统是否允许「显示在其他应用上层」。没有这条权限，悬浮条根本加不了窗。
  Future<bool> canDrawOverlays() async {
    try {
      return await _capability.invokeMethod<bool>('canDrawOverlays') ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  /// 跳到系统的「显示在其他应用上层」页（部分 ROM 落到应用详情页）。
  Future<void> openOverlaySettings() async {
    try {
      await _capability.invokeMethod<Object?>('openOverlaySettings');
    } catch (_) {
      // 设置页打不开也不影响主流程，UI 会提示原因。
    }
  }
}

/// 手机操控 provider。
final phoneControlProvider = Provider<PhoneControl>((ref) => PhoneControl());
