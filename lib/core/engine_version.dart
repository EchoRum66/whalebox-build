import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../web/web_session_provider.dart';
import '../web/web_surface.dart';

/// 引擎版本读不到时的显示文本。
///
/// 界面上一律用它，不要各页各写一遍「未知」。
const String kUnknownEngineVersion = '未知';

/// `/api/version` 响应里版本字段的兼容探测顺序。
///
/// 上游不同版本/不同实现给过 `version`、`engineVersion`，也有包在 `data` 里
/// 的形态；只取第一个非空字符串，不去猜语义。
const List<String> kEngineVersionKeys = <String>['version', 'engineVersion'];

/// 引擎版本探测（内存缓存，不轮询）。
///
/// 为什么必须走 WebView：`/api/version` 在 dsh 的登录后面（实测裸请求是
/// 401 而不是 404），而登录 cookie 只在 WebView 的 cookie jar 里。原生
/// HttpClient 复制不到凭据，只能让页面代发一次同源 fetch。
///
/// 状态机刻意很轻：成功就把版本号记住；失败就把版本清成「未知」并把原因
/// 留下来（诊断页与诊断包会读到），任何异常都不往外抛。
class EngineVersionController extends ChangeNotifier {
  EngineVersionController(this._session);

  final WebSession _session;

  /// 内存缓存的新鲜期。页面可见时命中它就只刷新一次，不重复打接口。
  static const Duration freshFor = Duration(seconds: 30);

  String? _version;
  String? _reason;
  bool _checking = false;
  DateTime? _checkedAt;
  Future<void>? _inFlight;

  /// 版本号；未知时为 null。
  String? get version => _version;

  /// 界面上直接显示的版本文本（未知 → 「未知」）。
  String get label =>
      (_version == null || _version!.isEmpty) ? kUnknownEngineVersion : _version!;

  /// 最近一次失败的原因（成功时为 null）。
  String? get reason => _reason;

  /// 是否正在探测。
  bool get checking => _checking;

  /// 最近一次探测的时间点。
  DateTime? get checkedAt => _checkedAt;

  /// 是否拿到了版本号。
  bool get known => _version != null && _version!.isNotEmpty;

  /// 一行诊断文本：成功给版本，失败给「未知（原因）」。
  String get detail {
    if (known) return '/api/version · ${_version!}';
    final why = _reason;
    return why == null ? '/api/version · 尚未探测' : '/api/version · 未知（$why）';
  }

  /// 页面可见时调用：缓存未过期就跳过，过期才真正请求。
  Future<void> refreshIfStale({Duration maxAge = freshFor}) {
    final at = _checkedAt;
    if (at != null && DateTime.now().difference(at) < maxAge) {
      return Future<void>.value();
    }
    return refresh();
  }

  /// 真正探测一次（同一时刻只允许一个请求在飞）。
  ///
  /// [force] 为 true 时忽略缓存，用于「重新检测」按钮。
  Future<void> refresh({bool force = false}) {
    final pending = _inFlight;
    if (pending != null) return pending;
    late final Future<void> future;
    future = _probe(force: force).whenComplete(() {
      if (identical(_inFlight, future)) _inFlight = null;
    });
    _inFlight = future;
    return future;
  }

  Future<void> _probe({required bool force}) async {
    if (!_session.pageReady || _session.controller == null) {
      // 页面还没就绪：不算失败结论，保留上一次的缓存，等页面可见再探测。
      return;
    }
    final at = _checkedAt;
    if (!force && at != null && DateTime.now().difference(at) < freshFor) {
      return;
    }
    _checking = true;
    notifyListeners();
    try {
      final result = await _session.fetchVersionJson();
      final failure = _failureReason(result);
      if (failure != null) {
        _markFailure(failure);
        return;
      }
      final body = result.json;
      final parsed = body == null ? null : parseEngineVersion(body);
      if (parsed == null) {
        _markFailure('响应里没有版本字段');
        return;
      }
      _version = parsed;
      _reason = null;
      _checkedAt = DateTime.now();
      debugPrint('EngineVersion: /api/version → $parsed');
    } catch (error) {
      _markFailure('请求异常：$error');
    } finally {
      _checking = false;
      notifyListeners();
    }
  }

  /// 记一次失败：版本回到「未知」，原因留给诊断。
  void _markFailure(String reason) {
    _version = null;
    _reason = reason;
    _checkedAt = DateTime.now();
    debugPrint('EngineVersion: /api/version 失败（$reason）');
    notifyListeners();
  }

  /// HTTP 结果 → 失败原因；ok 时返回 null。
  static String? _failureReason(MarketFetchResult result) {
    final status = result.status;
    if (status == 401 || status == 403) return 'HTTP $status 未认证';
    if (status == 404) return 'HTTP 404（端点不存在）';
    final error = result.error;
    if (error != null && error.isNotEmpty) return error;
    if (status == 0) return '没有拿到响应';
    if (status < 200 || status >= 300) return 'HTTP $status';
    return null;
  }

  /// 从响应体里取第一个版本字符串。
  ///
  /// 兼容三种形态：顶层 `version` / `engineVersion`、`data.version` /
  /// `data.engineVersion`、以及 `data.engine.version`（有的实现多包一层）。
  @visibleForTesting
  static String? parseEngineVersion(Map<String, dynamic> body) {
    final direct = _pick(body);
    if (direct != null) return direct;
    final data = body['data'];
    if (data is Map) {
      final fromData = _pick(data);
      if (fromData != null) return fromData;
      final engine = data['engine'];
      if (engine is Map) {
        final fromEngine = _pick(engine);
        if (fromEngine != null) return fromEngine;
      }
    }
    final engine = body['engine'];
    if (engine is Map) {
      final fromEngine = _pick(engine);
      if (fromEngine != null) return fromEngine;
    }
    return null;
  }

  static String? _pick(Map<dynamic, dynamic> map) {
    for (final key in kEngineVersionKeys) {
      final value = map[key];
      if (value is String) {
        final trimmed = value.trim();
        if (trimmed.isNotEmpty) return trimmed;
      } else if (value is num) {
        return value.toString();
      }
    }
    return null;
  }
}

/// 引擎版本单例。
///
/// 刻意用 `ref.read` 拿 WebSession：它必须和界面共享同一个 WebView，
/// 换实例就等于换掉 cookie jar，探测永远 401。
final engineVersionProvider = Provider<EngineVersionController>((ref) {
  final session = ref.read(webSessionProvider);
  final controller = EngineVersionController(session);
  ref.onDispose(controller.dispose);
  return controller;
});
