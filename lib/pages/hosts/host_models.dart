import 'dart:convert';

import '../../core/whale_prefs.dart';

/// 一台远程连接。
///
/// 只描述「怎么连」，不含凭据：密码/私钥引用在 [Secrets] 里按 host id 单独存。
/// 0.1.7 加了三个字段，都是「添加 SSH 主机」页要求有的：
///  * [managed]：DSH 实例管理是「托管启动」还是「只连接」；
///  * [workdir]：托管启动时的工作目录（如 `~/code`）；
///  * [compress]：SSH 压缩开关；
///  * [fingerprint]：主机指纹（未确认时为空串）。
class RemoteHost {
  const RemoteHost({
    required this.id,
    required this.name,
    required this.kind,
    required this.address,
    required this.port,
    this.sshPort = 22,
    this.user = '',
    this.hasSecret = false,
    this.managed = true,
    this.workdir = '',
    this.compress = true,
    this.fingerprint = '',
  });

  final String id;
  final String name;

  /// lan / ssh / dsh-remote
  final String kind;
  final String address;

  /// 远端 dsh web 的端口（SSH 隧道把它映射到本地随机端口）。
  final int port;

  /// SSH 服务端口。局域网直连用不到。
  final int sshPort;

  final String user;
  final bool hasSecret;

  /// 托管启动（远端没有 dsh 在跑时，由鲸盒拉起）还是只连接。
  final bool managed;

  /// 托管启动的工作目录。
  final String workdir;

  /// SSH 压缩。
  final bool compress;

  /// 主机指纹（SHA256:…）；空串表示尚未确认。
  final String fingerprint;

  String get baseUrl {
    if (address.startsWith('http://') || address.startsWith('https://')) {
      return address.contains(':') ? address : '$address:$port';
    }
    return 'http://$address:$port';
  }

  String get kindLabel => switch (kind) {
        'lan' => '局域网直连',
        'ssh' => 'SSH',
        'dsh-remote' => 'DSH Remote',
        _ => kind,
      };

  /// 主机行右侧的状态词：离线 / LAN 局域网。
  String get transportLabel => switch (kind) {
        'ssh' => 'SSH 隧道',
        'dsh-remote' => 'LAN 局域网',
        _ => 'LAN 局域网',
      };

  RemoteHost copyWith({
    String? name,
    String? kind,
    String? address,
    int? port,
    int? sshPort,
    String? user,
    bool? hasSecret,
    bool? managed,
    String? workdir,
    bool? compress,
    String? fingerprint,
  }) {
    return RemoteHost(
      id: id,
      name: name ?? this.name,
      kind: kind ?? this.kind,
      address: address ?? this.address,
      port: port ?? this.port,
      sshPort: sshPort ?? this.sshPort,
      user: user ?? this.user,
      hasSecret: hasSecret ?? this.hasSecret,
      managed: managed ?? this.managed,
      workdir: workdir ?? this.workdir,
      compress: compress ?? this.compress,
      fingerprint: fingerprint ?? this.fingerprint,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'name': name,
        'kind': kind,
        'address': address,
        'port': port,
        'sshPort': sshPort,
        'user': user,
        'hasSecret': hasSecret,
        'managed': managed,
        'workdir': workdir,
        'compress': compress,
        'fingerprint': fingerprint,
      };

  static RemoteHost? tryParse(Object? node) {
    if (node is! Map) return null;
    final id = node['id']?.toString() ?? '';
    final address = node['address']?.toString() ?? '';
    if (id.isEmpty || address.isEmpty) return null;
    return RemoteHost(
      id: id,
      name: node['name']?.toString() ?? address,
      kind: node['kind']?.toString() ?? 'lan',
      address: address,
      port: (node['port'] as num?)?.toInt() ?? 3080,
      sshPort: (node['sshPort'] as num?)?.toInt() ?? 22,
      user: node['user']?.toString() ?? '',
      hasSecret: node['hasSecret'] == true,
      managed: node['managed'] != false,
      workdir: node['workdir']?.toString() ?? '',
      compress: node['compress'] != false,
      fingerprint: node['fingerprint']?.toString() ?? '',
    );
  }
}

/// 读写远程主机列表（JSON 存在 prefs 的一个键里）。
///
/// 列表本身不是秘密（地址、端口、备注），所以放普通偏好；凭据进 secure storage。
class RemoteHosts {
  const RemoteHosts(this._prefs);

  final WhalePrefs _prefs;

  static const String key = 'wbx.hosts.json';

  List<RemoteHost> load() {
    final raw = _prefs.hostsJson;
    if (raw.isEmpty) return const <RemoteHost>[];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const <RemoteHost>[];
      return decoded
          .map(RemoteHost.tryParse)
          .whereType<RemoteHost>()
          .toList(growable: true);
    } catch (_) {
      return const <RemoteHost>[];
    }
  }

  Future<void> save(List<RemoteHost> hosts) async {
    _prefs.hostsJson = jsonEncode(hosts.map((h) => h.toJson()).toList());
  }
}
