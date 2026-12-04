import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:dsh_remote/dsh_remote.dart' as remote;
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

/// remote 模块的「运行期配置包」存储（0.1.11 起）。
///
/// ## 先说清一件事：Flutter 是 AOT，Dart 代码不能热更
///
/// 鲸盒发布后 Dart 代码编进 AOT 快照，**没有任何合法路径**在手机上替换
/// 那部分字节码（改 libapp.so 需要重新签名，等于发一次新包）。所以这里
/// 说的「remote 模块独立更新」，更新的是 remote 的**运行期配置**：
///
///  * 协议兼容表（protocolMin / protocolMax）—— 决定和哪些版本的电脑端能连；
///  * bootstrap 脚本 —— 连上 SSH 后怎么在远端拉起 dsh；
///  * 能力清单（capabilities）—— 握手时告诉对方本端支持什么。
///
/// 它不能、也不假装能热更 Dart 代码。真正需要改链路逻辑时只有一条路：
/// 发新版本鲸盒。界面上写「remote 模块」而不是「remote 插件」，就是
/// 为了不让人误以为能在线换算法实现。
///
/// ## 目录结构
///
/// ```
/// <appSupport>/remote_module/
///   current/manifest.json     当前生效的配置包
///   current/module.sha256     manifest.json 的摘要（用来判断有没有被改坏）
///   current/source.txt        这个包从哪来的（界面显示）
///   previous/…               上一次生效的包（回滚目标）
///   staging/…                已下载校验、还没激活的包
/// ```
///
/// 切换靠目录 rename（同卷内是原子的）：先把 current 挪成 previous，
/// 再把 staging 挪成 current。任何一步失败都会把 previous 挪回 current，
/// 并删掉 staging —— 不会留下「半份」目录。

/// App 私有目录下的子目录名。
const String remoteModuleDirName = 'remote_module';

/// 包内固定文件名。
const String remoteModuleManifestFile = 'manifest.json';
const String remoteModuleDigestFile = 'module.sha256';
const String remoteModuleSourceFile = 'source.txt';

/// 目录名：当前生效 / 回滚目标 / 待激活。
const String _currentDir = 'current';
const String _previousDir = 'previous';
const String _stagingDir = 'staging';

/// 更新源信封的 schema。与 dsh-go 的更新清单同一条规则：比自己新的不认，
/// 免得把未来版本的字段按旧规则误读。
const int remoteModuleManifestSchema = 1;

/// 取一个 URL 的原始字节。默认实现走 `package:http`，测试里注入假实现。
typedef RemoteModuleFetchBytes = Future<Uint8List> Function(Uri url);

/// 市场 API 的 JSON 取数回调（路径 → JSON）。宿主把自己的同源 fetch 包进来。
typedef RemoteModuleFetchJson = Future<Map<String, dynamic>?> Function(String path);

/// 更新源取包失败（网络、格式、摘要不符……），message 直接给界面。
class RemoteModuleSourceException implements Exception {
  const RemoteModuleSourceException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// 配置包内容。字段少而硬：多一个字段就多一处两端不一致的可能。
class RemoteModuleManifest {
  const RemoteModuleManifest({
    required this.moduleVersion,
    required this.protocolMin,
    required this.protocolMax,
    required this.capabilities,
    required this.bootstrapScript,
  });

  /// 没有下过包时用的内置默认值。
  ///
  /// 能力清单与协议版本直接读 dsh_remote 的常量，不在这里写死数字：
  /// 包丢了也能连，且不会和真实能力漂移。
  factory RemoteModuleManifest.builtinDefaults() => RemoteModuleManifest(
    moduleVersion: 'builtin',
    protocolMin: remote.minSupportedRemoteProtocol,
    protocolMax: remote.remoteProtocolVersion,
    capabilities: List<String>.unmodifiable(remote.remoteCapabilities),
    bootstrapScript: '',
  );

  final String moduleVersion;
  final int protocolMin;
  final int protocolMax;
  final List<String> capabilities;
  final String bootstrapScript;

  bool get isBuiltin => moduleVersion == 'builtin';

  /// 解析；格式不合法时返回 null（调用方决定是「用内置」还是「拒绝这个包」）。
  static RemoteModuleManifest? tryParse(Object? raw) {
    if (raw is! Map) return null;
    final version = raw['moduleVersion'];
    if (version is! String || version.trim().isEmpty) return null;
    final min = _asInt(raw['protocolMin']);
    final max = _asInt(raw['protocolMax']);
    if (min == null || max == null) return null;
    if (min < 1 || max < 1 || min > max) return null;
    final rawCaps = raw['capabilities'];
    if (rawCaps is! List || rawCaps.isEmpty) return null;
    final caps = <String>[];
    for (final item in rawCaps) {
      if (item is! String || item.trim().isEmpty) return null;
      caps.add(item);
    }
    final script = raw['bootstrapScript'];
    if (script != null && script is! String) return null;
    return RemoteModuleManifest(
      moduleVersion: version.trim(),
      protocolMin: min,
      protocolMax: max,
      capabilities: List<String>.unmodifiable(caps),
      bootstrapScript: (script as String?) ?? '',
    );
  }

  /// 反序列化一个包里读出来的 manifest；不合法返回 null。
  static RemoteModuleManifest? decode(List<int> bytes) {
    try {
      return tryParse(jsonDecode(utf8.decode(bytes)));
    } on FormatException {
      return null;
    }
  }

  Map<String, Object?> toJson() => <String, Object?>{
    'moduleVersion': moduleVersion,
    'protocolMin': protocolMin,
    'protocolMax': protocolMax,
    'capabilities': capabilities,
    'bootstrapScript': bootstrapScript,
  };

  /// 规范化字节：写入磁盘和算摘要都用它，保证摘要可复现。
  Uint8List encode() => Uint8List.fromList(
    utf8.encode(const JsonEncoder.withIndent('  ').convert(toJson())),
  );

  /// 这个包能不能和 [peerVersion] 握手。
  bool supportsPeer(int peerVersion) =>
      peerVersion >= protocolMin && peerVersion <= protocolMax;

  String get range => 'v$protocolMin–v$protocolMax';

  static int? _asInt(Object? value) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    if (value is String) return int.tryParse(value.trim());
    return null;
  }
}

/// 下载下来、待安装的一份包。
class RemoteModuleBundle {
  const RemoteModuleBundle({
    required this.bytes,
    required this.sha256,
    required this.source,
  });

  /// manifest.json 的原始字节。
  final Uint8List bytes;

  /// 期望摘要（已归一化成小写十六进制）。
  final String sha256;

  /// 来源标签，界面直接显示（「dshmarket」「GitHub」…）。
  final String source;
}

/// 更新源：市场 API 或任意 manifest URL（GitHub release 也用这个）。
///
/// [fetch] 返回 null 表示「没有可装的包」（已是最新 / 源里没有 remote 模块），
/// 不是失败；抛出 [RemoteModuleSourceException] 才算失败。
abstract interface class RemoteModuleSource {
  String get label;

  Future<RemoteModuleBundle?> fetch({String? currentVersion});
}

/// 读当前包的结果快照。
class RemoteModuleSnapshot {
  const RemoteModuleSnapshot({
    required this.present,
    required this.manifest,
    required this.source,
    required this.integrityOk,
    this.problem,
    this.previousVersion,
    this.activatedAt,
  });

  /// current 目录里有没有真正下过的包（false = 用内置默认值）。
  final bool present;
  final RemoteModuleManifest manifest;

  /// 「内置」「dshmarket」「GitHub」…。
  final String source;

  /// 摘要与 manifest.json 对得上。
  final bool integrityOk;

  /// 校验不通过时的人话原因。
  final String? problem;

  /// previous 里的版本号；null 表示没有可回滚的包。
  final String? previousVersion;

  final DateTime? activatedAt;

  bool get canRollback => previousVersion != null;

  /// 主机页那一行：`1.4 · dshmarket`。
  String get rowLabel => '${manifest.moduleVersion} · $source';

  /// 校验结果的短说法。
  String get integrityLabel => integrityOk ? '校验通过' : (problem ?? '校验异常');
}

/// stage 的结果。
class RemoteModuleStageResult {
  const RemoteModuleStageResult._({required this.ok, this.reason, this.manifest});

  factory RemoteModuleStageResult.success(RemoteModuleManifest manifest) =>
      RemoteModuleStageResult._(ok: true, manifest: manifest);

  factory RemoteModuleStageResult.failure(String reason) =>
      RemoteModuleStageResult._(ok: false, reason: reason);

  final bool ok;
  final String? reason;
  final RemoteModuleManifest? manifest;
}

/// activate / rollback 的结果。
class RemoteModuleAction {
  const RemoteModuleAction._({required this.ok, this.reason, this.manifest});

  factory RemoteModuleAction.success(RemoteModuleManifest? manifest) =>
      RemoteModuleAction._(ok: true, manifest: manifest);

  factory RemoteModuleAction.failure(String reason) =>
      RemoteModuleAction._(ok: false, reason: reason);

  final bool ok;
  final String? reason;
  final RemoteModuleManifest? manifest;
}

/// 一次「检查更新」的结果（保留旧包时把原因带出来给界面）。
class RemoteModuleUpdateResult {
  const RemoteModuleUpdateResult({
    required this.ok,
    required this.reason,
    required this.snapshot,
  });

  final bool ok;

  /// 失败原因；ok 为 true 时是「已更新到 x」这种说明。
  final String? reason;
  final RemoteModuleSnapshot snapshot;
}

/// remote 模块运行期配置包的存储与生命周期。
class RemoteModuleStore {
  RemoteModuleStore({
    Future<Directory> Function()? appSupportDirectory,
    this.debugBeforeSwap,
  }) : _appSupportDirectory = appSupportDirectory ?? getApplicationSupportDirectory;

  /// App 私有目录提供者（测试注入临时目录）。
  final Future<Directory> Function() _appSupportDirectory;

  /// 只给测试用：在「staging → current」rename 之前插一脚，
  /// 抛异常即可验证激活失败时的回滚路径。
  final void Function()? debugBeforeSwap;

  // ── 路径 ────────────────────────────────────────────────

  /// `<appSupport>/remote_module`。
  Future<Directory> root() async {
    final base = await _appSupportDirectory();
    return Directory(_join(base.path, remoteModuleDirName));
  }

  Future<Directory> _slot(String name) async => Directory(_join((await root()).path, name));

  static String _join(String parent, String child) {
    final sep = Platform.pathSeparator;
    return parent.endsWith(sep) ? '$parent$child' : '$parent$sep$child';
  }

  // ── 读 ─────────────────────────────────────────────────

  /// 读当前包。没有包 → 内置默认值（`present: false`），不抛。
  Future<RemoteModuleSnapshot> read() async {
    final current = await _slot(_currentDir);
    final manifestFile = File(_join(current.path, remoteModuleManifestFile));
    final previousVersion = await _versionIn(await _slot(_previousDir));

    if (!await manifestFile.exists()) {
      return RemoteModuleSnapshot(
        present: false,
        manifest: RemoteModuleManifest.builtinDefaults(),
        source: '内置',
        integrityOk: true,
        previousVersion: previousVersion,
      );
    }

    final bytes = await manifestFile.readAsBytes();
    final manifest = RemoteModuleManifest.decode(bytes);
    final digestFile = File(_join(current.path, remoteModuleDigestFile));
    final expected = await digestFile.exists()
        ? normalizeSha256(await digestFile.readAsString())
        : null;
    final actual = sha256Hex(bytes);
    final sourceFile = File(_join(current.path, remoteModuleSourceFile));
    final source = await sourceFile.exists()
        ? (await sourceFile.readAsString()).trim()
        : '未知';
    final stat = await manifestFile.stat();

    if (manifest == null) {
      // 包坏了：界面照旧能用内置值连，但要明确说「当前包不可用」。
      return RemoteModuleSnapshot(
        present: true,
        manifest: RemoteModuleManifest.builtinDefaults(),
        source: source.isEmpty ? '未知' : source,
        integrityOk: false,
        problem: 'manifest.json 读不出来（格式不对）',
        previousVersion: previousVersion,
        activatedAt: stat.modified,
      );
    }

    final problems = <String>[];
    if (expected == null) {
      problems.add('缺少校验摘要，包可能被手改过');
    } else if (expected != actual) {
      problems.add('摘要不符（期望 ${expected.substring(0, 8)}…，实际 ${actual.substring(0, 8)}…）');
    }
    if (manifest.protocolMin > remote.remoteProtocolVersion ||
        manifest.protocolMax < remote.minSupportedRemoteProtocol) {
      problems.add('协议区间 ${manifest.range} 与本端 v${remote.remoteProtocolVersion} 没有交集');
    }

    return RemoteModuleSnapshot(
      present: true,
      manifest: manifest,
      source: source.isEmpty ? '未知' : source,
      integrityOk: problems.isEmpty,
      problem: problems.isEmpty ? null : problems.join('；'),
      previousVersion: previousVersion,
      activatedAt: stat.modified,
    );
  }

  /// 只读版本号（给 previous 用）。
  Future<String?> _versionIn(Directory dir) async {
    final file = File(_join(dir.path, remoteModuleManifestFile));
    if (!await file.exists()) return null;
    final manifest = RemoteModuleManifest.decode(await file.readAsBytes());
    return manifest?.moduleVersion;
  }

  // ── 下载校验 ────────────────────────────────────────────

  /// 把一份包写进 staging 并校验。失败会删掉 staging，不留半份目录。
  ///
  /// 校验三件事：
  ///  1. 字节的 sha256 与 [expectedSha256] 一致（防下载被截断 / 被换包）；
  ///  2. manifest.json 能解析；
  ///  3. 字段合法（版本非空、协议区间合理、能力清单非空）。
  Future<RemoteModuleStageResult> stage(
    Uint8List bytes, {
    required String expectedSha256,
    String source = '未知',
  }) async {
    final expected = normalizeSha256(expectedSha256);
    if (expected == null) {
      return RemoteModuleStageResult.failure('这份包没有可用的 sha256 摘要，无法校验');
    }
    final actual = sha256Hex(bytes);
    if (actual != expected) {
      return RemoteModuleStageResult.failure(
        '校验失败：摘要不符（期望 ${_short(expected)}，实际 ${_short(actual)}）',
      );
    }
    final manifest = RemoteModuleManifest.decode(bytes);
    if (manifest == null) {
      return RemoteModuleStageResult.failure('校验失败：manifest.json 格式不对（版本号/协议区间/能力清单）');
    }

    final staging = await _slot(_stagingDir);
    try {
      await _resetDir(staging);
      await File(_join(staging.path, remoteModuleManifestFile)).writeAsBytes(bytes, flush: true);
      await File(_join(staging.path, remoteModuleDigestFile)).writeAsString(actual, flush: true);
      await File(_join(staging.path, remoteModuleSourceFile)).writeAsString(source, flush: true);
      // 写完再读一次：确认落盘的内容和校验过的一致（防磁盘截断）。
      final written = await File(_join(staging.path, remoteModuleManifestFile)).readAsBytes();
      if (sha256Hex(written) != expected) {
        await _resetDir(staging);
        return RemoteModuleStageResult.failure('校验失败：写入后的包与摘要不一致，已丢弃');
      }
      return RemoteModuleStageResult.success(manifest);
    } catch (error) {
      await _deleteQuietly(staging);
      return RemoteModuleStageResult.failure('校验失败：写不进临时目录（$error）');
    }
  }

  /// staging 里是否有一份等激活的包。
  Future<bool> hasStaged() async {
    final staging = await _slot(_stagingDir);
    final file = File(_join(staging.path, remoteModuleManifestFile));
    return file.exists();
  }

  // ── 激活 / 回滚 ────────────────────────────────────────

  /// 把 staging 原子切成 current，旧的 current 变成 previous。
  ///
  /// 任何一步失败都把 previous 挪回 current，并删掉 staging。
  Future<RemoteModuleAction> activate() async {
    final staging = await _slot(_stagingDir);
    final current = await _slot(_currentDir);
    final previous = await _slot(_previousDir);

    final stagedFile = File(_join(staging.path, remoteModuleManifestFile));
    if (!await stagedFile.exists()) {
      return RemoteModuleAction.failure('没有待激活的包，先检查更新');
    }
    final manifest = RemoteModuleManifest.decode(await stagedFile.readAsBytes());
    if (manifest == null) {
      await _deleteQuietly(staging);
      return RemoteModuleAction.failure('待激活的包已损坏，已丢弃');
    }

    final hadCurrent = await current.exists();
    try {
      await _deleteQuietly(previous);
      if (hadCurrent) await current.rename(previous.path);
      debugBeforeSwap?.call();
      await staging.rename(current.path);
      return RemoteModuleAction.success(manifest);
    } catch (error) {
      // 回滚到激活前：把 previous 挪回 current，staging 一律丢弃。
      await _restore(current, previous, hadCurrent: hadCurrent);
      await _deleteQuietly(staging);
      return RemoteModuleAction.failure('激活失败，已回滚到原版本（$error）');
    }
  }

  /// current ↔ previous 互换：回到上一版，同时保留刚被换下的版本以便再切回。
  Future<RemoteModuleAction> rollback() async {
    final current = await _slot(_currentDir);
    final previous = await _slot(_previousDir);
    if (!await previous.exists()) {
      return RemoteModuleAction.failure('没有可回滚的版本');
    }
    final swap = Directory(_join((await root()).path, 'swap'));
    try {
      await _deleteQuietly(swap);
      final hadCurrent = await current.exists();
      if (hadCurrent) await current.rename(swap.path);
      await previous.rename(current.path);
      if (hadCurrent) await swap.rename(previous.path);
      // 版本号由调用方重新 read() 取，避免在这里再多读一次文件。
      return RemoteModuleAction.success(null);
    } catch (error) {
      // 尽力恢复：swap 里如果有原 current，挪回去。
      if (await swap.exists() && !await current.exists()) {
        try {
          await swap.rename(current.path);
        } catch (_) {
          // 恢复不了就保持现状，至少不删数据。
        }
      }
      await _deleteQuietly(swap);
      return RemoteModuleAction.failure('回滚失败（$error）');
    }
  }

  /// 激活失败后的恢复：previous 里是激活前的 current。
  Future<void> _restore(Directory current, Directory previous, {required bool hadCurrent}) async {
    if (!hadCurrent || !await previous.exists()) return;
    try {
      if (await current.exists()) await _deleteQuietly(current);
      await previous.rename(current.path);
    } catch (_) {
      // 恢复也失败时宁可留着 previous，也不删数据：下次启动 read() 还能看到问题。
    }
  }

  // ── 一步到位：检查更新 ─────────────────────────────────

  /// 从 [source] 取包 → 校验 → 激活。失败保留旧包，原因带回界面。
  Future<RemoteModuleUpdateResult> updateFrom(RemoteModuleSource source) async {
    final before = await read();
    RemoteModuleBundle? bundle;
    try {
      bundle = await source.fetch(currentVersion: before.manifest.moduleVersion);
    } on RemoteModuleSourceException catch (error) {
      return RemoteModuleUpdateResult(ok: false, reason: error.message, snapshot: before);
    } catch (error) {
      return RemoteModuleUpdateResult(
        ok: false,
        reason: '取包失败（$error）；已保留 ${before.manifest.moduleVersion}',
        snapshot: before,
      );
    }
    if (bundle == null) {
      return RemoteModuleUpdateResult(
        ok: true,
        reason: '已经是最新（${before.manifest.moduleVersion}）',
        snapshot: before,
      );
    }
    final staged = await stage(bundle.bytes, expectedSha256: bundle.sha256, source: bundle.source);
    if (!staged.ok) {
      return RemoteModuleUpdateResult(
        ok: false,
        reason: '${staged.reason}；已保留 ${before.manifest.moduleVersion}',
        snapshot: await read(),
      );
    }
    final activated = await activate();
    if (!activated.ok) {
      return RemoteModuleUpdateResult(
        ok: false,
        reason: '${activated.reason}；已保留 ${before.manifest.moduleVersion}',
        snapshot: await read(),
      );
    }
    final after = await read();
    return RemoteModuleUpdateResult(
      ok: true,
      reason: '已更新到 ${after.manifest.moduleVersion}（来源 ${after.source}）',
      snapshot: after,
    );
  }

  // ── 内部工具 ────────────────────────────────────────────

  static Future<void> _resetDir(Directory dir) async {
    await _deleteQuietly(dir);
    await dir.create(recursive: true);
  }

  /// 删目录。Windows 上刚写完的文件可能还被占用，重试几次。
  static Future<void> _deleteQuietly(Directory dir) async {
    for (var attempt = 0; attempt < 3; attempt++) {
      try {
        if (await dir.exists()) await dir.delete(recursive: true);
        return;
      } catch (_) {
        await Future<void>.delayed(const Duration(milliseconds: 40));
      }
    }
  }

  static String _short(String hex) => hex.length <= 8 ? hex : hex.substring(0, 8);
}

/// 默认取字节实现：`package:http`。
Future<Uint8List> _httpFetchBytes(Uri url) async {
  final response = await http.get(url).timeout(const Duration(seconds: 20));
  if (response.statusCode != 200) {
    throw RemoteModuleSourceException('下载失败：HTTP ${response.statusCode}');
  }
  return response.bodyBytes;
}

/// 字节的 sha256，小写十六进制。
String sha256Hex(List<int> bytes) => sha256.convert(bytes).toString();

/// 摘要归一化：与 dsh-go `update/release.dart` 的 `normalizeSha256` 同语义
/// —— 认 `sha256:` 前缀与大小写，只接受 64 位十六进制；不合法返回 null。
///
/// 额外兼容 `sha256sum` 那种「摘要 + 两个空格 + 文件名」的一行：
/// 取第一段再判断（多文件清单里常见）。
String? normalizeSha256(Object? value) {
  if (value is! String) return null;
  var hex = value.trim().toLowerCase();
  if (hex.startsWith('sha256:')) hex = hex.substring(7);
  final whitespace = hex.indexOf(RegExp(r'\s'));
  if (whitespace > 0) hex = hex.substring(0, whitespace);
  return RegExp(r'^[0-9a-f]{64}$').hasMatch(hex) ? hex : null;
}

/// 从任意 manifest URL 取包（GitHub release 的 raw manifest 就是这种）。
///
/// 信封格式（两种都认）：
/// ```json
/// {"moduleVersion":"1.4.0", "manifest":{…manifest 字段…}, "sha256":"…"}
/// {"moduleVersion":"1.4.0", "url":"https://…/manifest.json", "sha256":"…"}
/// ```
/// [manifest] 内联时摘要由本端自己算（远端的 sha256 可省略）；
/// 给 [url] 时必须提供 sha256，否则拒收。
class ManifestUrlRemoteModuleSource implements RemoteModuleSource {
  ManifestUrlRemoteModuleSource({
    required this.manifestUrl,
    this.label = 'manifest URL',
    RemoteModuleFetchBytes? fetchBytes,
  }) : _fetch = fetchBytes ?? _httpFetchBytes;

  final Uri manifestUrl;
  final RemoteModuleFetchBytes _fetch;

  @override
  final String label;

  @override
  Future<RemoteModuleBundle?> fetch({String? currentVersion}) async {
    final Uint8List envelopeBytes;
    try {
      envelopeBytes = await _fetch(manifestUrl);
    } catch (error) {
      throw RemoteModuleSourceException('连不上更新源（$error）');
    }
    final Object? decoded;
    try {
      decoded = jsonDecode(utf8.decode(envelopeBytes));
    } on FormatException {
      throw const RemoteModuleSourceException('更新源返回的不是 JSON');
    }
    if (decoded is! Map) throw const RemoteModuleSourceException('更新源回包格式不对');
    final envelope = decoded;
    final schema = envelope['schema'];
    if (schema is num && schema.toInt() > remoteModuleManifestSchema) {
      throw RemoteModuleSourceException('清单 schema $schema 太新，本端只认 $remoteModuleManifestSchema');
    }

    final inline = envelope['manifest'];
    if (inline is Map) {
      final manifest = RemoteModuleManifest.tryParse(inline);
      if (manifest == null) throw const RemoteModuleSourceException('更新源给的 manifest 字段不合法');
      if (currentVersion != null && manifest.moduleVersion == currentVersion) return null;
      final bytes = manifest.encode();
      final expected = normalizeSha256(envelope['sha256']);
      final actual = sha256Hex(bytes);
      if (expected != null && expected != actual) {
        throw const RemoteModuleSourceException('更新源给的摘要与 manifest 不符');
      }
      return RemoteModuleBundle(bytes: bytes, sha256: actual, source: label);
    }

    final rawUrl = envelope['url'];
    if (rawUrl is String && rawUrl.trim().isNotEmpty) {
      final expected = normalizeSha256(envelope['sha256']);
      if (expected == null) {
        throw const RemoteModuleSourceException('更新源没给 sha256，这份包无法校验，已拒收');
      }
      final Uint8List bytes;
      try {
        bytes = await _fetch(Uri.parse(rawUrl.trim()));
      } catch (error) {
        throw RemoteModuleSourceException('下载包失败（$error）');
      }
      if (sha256Hex(bytes) != expected) {
        throw const RemoteModuleSourceException('下载到的包摘要不符，已拒收');
      }
      return RemoteModuleBundle(bytes: bytes, sha256: expected, source: label);
    }

    throw const RemoteModuleSourceException('更新源没有给出 manifest 或下载地址');
  }
}

/// 走 dshmarket 更新 API（schema `dsh-market/update-api/v1`）的源。
///
/// 取数用宿主传进来的 [fetchJson]（WebView 同源 fetch，带登录 cookie）；
/// 真正的包字节走 [fetchBytes]（默认 http）。端点从 capabilities 的
/// `endpoints['remoteModule']` 读，读不到才退到约定路径。
class MarketRemoteModuleSource implements RemoteModuleSource {
  MarketRemoteModuleSource({
    required this.fetchJson,
    this.endpoints = const <String, String>{},
    RemoteModuleFetchBytes? fetchBytes,
    this.label = 'dshmarket',
  }) : _fetch = fetchBytes ?? _httpFetchBytes;

  final RemoteModuleFetchJson fetchJson;
  final Map<String, String> endpoints;
  final RemoteModuleFetchBytes _fetch;

  @override
  final String label;

  String get _path =>
      endpoints['remoteModule'] ?? '/dsh-market/api/v1/updates?module=remote_module';

  @override
  Future<RemoteModuleBundle?> fetch({String? currentVersion}) async {
    final Map<String, dynamic>? json;
    try {
      json = await fetchJson(_path);
    } catch (error) {
      throw RemoteModuleSourceException('读市场更新接口失败（$error）');
    }
    if (json == null) throw const RemoteModuleSourceException('市场接口没有回包');
    final schema = json['schema'];
    if (schema is num && schema.toInt() > remoteModuleManifestSchema) {
      throw RemoteModuleSourceException('市场清单 schema $schema 太新，本端只认 $remoteModuleManifestSchema');
    }

    // 两种形状都认：`{module:{manifest:…}}` 与直接给 manifest。
    final Object? node = json['module'] ?? json['manifest'] ?? json;
    if (node is! Map) throw const RemoteModuleSourceException('市场回包里没有 remote 模块');

    if (node['url'] is String) {
      final expected = normalizeSha256(node['sha256'] ?? json['sha256']);
      if (expected == null) {
        throw const RemoteModuleSourceException('市场没给 sha256，这份包无法校验，已拒收');
      }
      final bytes = await _fetch(Uri.parse(node['url'] as String));
      if (sha256Hex(bytes) != expected) {
        throw const RemoteModuleSourceException('下载到的包摘要不符，已拒收');
      }
      return RemoteModuleBundle(bytes: bytes, sha256: expected, source: label);
    }

    final manifest = RemoteModuleManifest.tryParse(node);
    if (manifest == null) throw const RemoteModuleSourceException('市场给的 manifest 不合法');
    if (currentVersion != null && manifest.moduleVersion == currentVersion) return null;
    final bytes = manifest.encode();
    final actual = sha256Hex(bytes);
    final expected = normalizeSha256(node['sha256'] ?? json['sha256']);
    if (expected != null && expected != actual) {
      throw const RemoteModuleSourceException('市场给的摘要与 manifest 不符');
    }
    return RemoteModuleBundle(bytes: bytes, sha256: actual, source: label);
  }
}

/// 离线 / 测试用：直接把一个包当成更新源。
class StaticRemoteModuleSource implements RemoteModuleSource {
  StaticRemoteModuleSource(this.bundle, {this.label = '本地'});

  final RemoteModuleBundle? bundle;

  @override
  final String label;

  @override
  Future<RemoteModuleBundle?> fetch({String? currentVersion}) async => bundle;
}
