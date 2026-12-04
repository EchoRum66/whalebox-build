import 'dart:convert';

import '../../web/web_surface.dart';

/// dshmarket 的公开更新 API 客户端（v1）。
///
/// 契约见 `code/dshmarket-UPDATE-API-V1.md`：所有响应带
/// `{"schema":"dsh-market/update-api/v1"}`，端点路径以 capabilities 的
/// `endpoints` 为准（不硬编码），`restart.supported=false` 时客户端不显示重启。
///
/// 取数走 WebView 的同源 fetch（`WebSession.fetchJson`）：这些端点在 DSH 自己的
/// 登录后面，原生 HttpClient 没有那份 cookie。
class DshMarketApi {
  const DshMarketApi(this._session);

  final WebSession _session;

  static const String schema = 'dsh-market/update-api/v1';

  /// 发现接口：版本、profile、runtime、features、端点、restart 归属。
  Future<DshMarketCapabilities> capabilities() async {
    final result = await _session.fetchJson('/dsh-market/api/v1/capabilities');
    if (!result.ok) {
      return DshMarketCapabilities.unavailable(result.error ?? 'HTTP ${result.status}');
    }
    final json = result.json;
    if (json == null) return const DshMarketCapabilities.unavailable('回包不是 JSON');
    final incoming = json['schema']?.toString() ?? '';
    if (incoming != schema) {
      return DshMarketCapabilities.unavailable('schema 不匹配：$incoming');
    }
    return DshMarketCapabilities.fromJson(json);
  }

  /// 可更新数。`checked` 是被看过的插件数，没有它分不清「没有可更新」与「没检查」。
  Future<DshUpdateSummary> updatesSummary(DshMarketCapabilities caps) async {
    final path = caps.endpoints['updatesSummary'] ?? '/dsh-market/api/v1/updates/summary';
    final result = await _session.fetchJson(path);
    if (!result.ok) return DshUpdateSummary.unavailable(result.error ?? 'HTTP ${result.status}');
    final json = result.json;
    if (json == null) return const DshUpdateSummary.unavailable('回包不是 JSON');
    return DshUpdateSummary.fromJson(json);
  }
}

/// capabilities 的解析结果（字段缺失一律给默认值，不抛）。
class DshMarketCapabilities {
  const DshMarketCapabilities({
    required this.available,
    required this.reason,
    required this.marketVersion,
    required this.profile,
    required this.runtime,
    required this.stability,
    required this.features,
    required this.endpoints,
    required this.restartSupported,
    required this.restartManagedBy,
  });

  factory DshMarketCapabilities.fromJson(Map<String, dynamic> json) {
    final restart = json['restart'];
    final features = <String, bool>{};
    final rawFeatures = json['features'];
    if (rawFeatures is Map) {
      rawFeatures.forEach((key, value) {
        if (value is bool) features[key.toString()] = value;
      });
    }
    final endpoints = <String, String>{};
    final rawEndpoints = json['endpoints'];
    if (rawEndpoints is Map) {
      rawEndpoints.forEach((key, value) {
        if (value is String) endpoints[key.toString()] = value;
      });
    }
    return DshMarketCapabilities(
      available: true,
      reason: null,
      marketVersion: json['marketVersion']?.toString() ?? '未知',
      profile: json['profile']?.toString() ?? '未知',
      runtime: json['runtime']?.toString() ?? '未知',
      stability: json['stability']?.toString() ?? '未知',
      features: features,
      endpoints: endpoints,
      restartSupported: restart is Map && restart['supported'] == true,
      restartManagedBy: restart is Map ? (restart['managedBy']?.toString() ?? '') : '',
    );
  }

  const DshMarketCapabilities.unavailable(this.reason)
      : available = false,
        marketVersion = '未知',
        profile = '未知',
        runtime = '未知',
        stability = '未知',
        features = const <String, bool>{},
        endpoints = const <String, String>{},
        restartSupported = false,
        restartManagedBy = '';

  final bool available;
  final String? reason;
  final String marketVersion;
  final String profile;
  final String runtime;
  final String stability;
  final Map<String, bool> features;
  final Map<String, String> endpoints;
  final bool restartSupported;
  final String restartManagedBy;

  /// 一行摘要，给市场页顶部用。
  String get summary =>
      'dshmarket $marketVersion · $runtime · $stability';
}

/// 可更新汇总。
class DshUpdateSummary {
  const DshUpdateSummary({
    required this.available,
    required this.reason,
    required this.checked,
    required this.updatable,
    required this.packages,
  });

  factory DshUpdateSummary.fromJson(Map<String, dynamic> json) {
    final raw = json['packages'];
    final packages = <DshUpdatablePackage>[];
    if (raw is List) {
      for (final item in raw) {
        if (item is Map<String, dynamic>) {
          packages.add(DshUpdatablePackage.fromJson(item));
        } else if (item is Map) {
          packages.add(DshUpdatablePackage.fromJson(item.map((k, v) => MapEntry(k.toString(), v))));
        }
      }
    }
    return DshUpdateSummary(
      available: true,
      reason: null,
      checked: (json['checked'] as num?)?.toInt() ?? 0,
      updatable: (json['updatable'] as num?)?.toInt() ?? 0,
      packages: packages,
    );
  }

  const DshUpdateSummary.unavailable(this.reason)
      : available = false,
        checked = 0,
        updatable = 0,
        packages = const <DshUpdatablePackage>[];

  final bool available;
  final String? reason;
  final int checked;
  final int updatable;
  final List<DshUpdatablePackage> packages;
}

class DshUpdatablePackage {
  const DshUpdatablePackage({
    required this.name,
    required this.source,
    required this.installedVersion,
    required this.latestVersion,
  });

  factory DshUpdatablePackage.fromJson(Map<String, dynamic> json) => DshUpdatablePackage(
        name: json['name']?.toString() ?? '',
        source: json['source']?.toString() ?? '',
        installedVersion: json['installedVersion']?.toString() ?? '',
        latestVersion: json['latestVersion']?.toString() ?? '',
      );

  final String name;
  final String source;
  final String installedVersion;
  final String latestVersion;
}

/// 用来把「读不到」与「读到了但是空」分开的调试串。
String describeMarketFailure(DshMarketCapabilities caps) {
  if (caps.available) return '';
  final reason = caps.reason ?? '未知原因';
  if (reason.contains('404')) {
    return 'dshmarket 没装在这个 profile（$reason）';
  }
  if (reason.contains('401') || reason.contains('403')) {
    return '页面登录态失效（$reason）';
  }
  return '读不到 dshmarket（$reason）';
}

/// 让 Dart 侧也能读原始 JSON（诊断用）。
String prettyJson(Object? value) => const JsonEncoder.withIndent('  ').convert(value);
