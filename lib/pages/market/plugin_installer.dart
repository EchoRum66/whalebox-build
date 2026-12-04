import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:path_provider/path_provider.dart';

import 'plugin_source.dart';

/// 一个已安装的插件（读自 `<appSupport>/plugins/<id>/manifest.json`）。
class InstalledPlugin {
  const InstalledPlugin({
    required this.id,
    required this.name,
    required this.version,
    required this.source,
    required this.enabled,
    required this.installedAt,
    required this.dir,
  });

  final String id;
  final String name;
  final String version;
  final String source;
  final bool enabled;
  final DateTime installedAt;
  final String dir;

  InstalledPlugin copyWith({bool? enabled}) => InstalledPlugin(
        id: id,
        name: name,
        version: version,
        source: source,
        enabled: enabled ?? this.enabled,
        installedAt: installedAt,
        dir: dir,
      );
}

/// 安装结果：成功给 [plugin]，失败给 [reason]（必须是人话，不是异常串）。
class InstallResult {
  const InstallResult.ok(this.plugin)
      : reason = null,
        canOpenPage = false;

  const InstallResult.fail(this.reason, {this.canOpenPage = false}) : plugin = null;

  final InstalledPlugin? plugin;
  final String? reason;

  /// 失败时是否值得建议「打开项目页」（例如条目没有发布包）。
  final bool canOpenPage;

  bool get ok => plugin != null;
}

/// 插件安装器。
///
/// 总表要求：下载 → 解到 App 私有目录 → 通知网页刷新；失败可回滚。
/// 这里只做前三步里「本地能做的部分」：
///  * 只接受压缩包（.zip）作为安装源；仓库页/HTML 页会被明确拒绝并给出原因，
///    不去猜 GitHub release 的资产名（那是猜，不是实现）；
///  * 解压带路径穿越防护（zip slip），单文件与总量都有上限；
///  * 先解到 `plugins/<id>.tmp`，成功再原子改名 → 失败不留半成品（回滚）。
class PluginInstaller {
  PluginInstaller._();

  /// 单次下载上限：32MB。插件包不该比整个 App 还大。
  static const int maxBytes = 32 * 1024 * 1024;

  /// 解压后总上限：128MB（防 zip bomb）。
  static const int maxUnpackedBytes = 128 * 1024 * 1024;

  static Future<Directory> root() async {
    final support = await getApplicationSupportDirectory();
    final dir = Directory('${support.path}/plugins');
    if (!await dir.exists()) await dir.create(recursive: true);
    return dir;
  }

  /// 列已安装插件。坏 manifest 跳过，不让一个坏条目炸掉整个列表。
  static Future<List<InstalledPlugin>> list() async {
    final dir = await root();
    final out = <InstalledPlugin>[];
    await for (final entity in dir.list()) {
      if (entity is! Directory) continue;
      final manifest = File('${entity.path}/manifest.json');
      if (!await manifest.exists()) continue;
      try {
        final map = jsonDecode(await manifest.readAsString());
        if (map is! Map) continue;
        out.add(
          InstalledPlugin(
            id: map['id']?.toString() ?? entity.path.split(Platform.pathSeparator).last,
            name: map['name']?.toString() ?? '未命名插件',
            version: map['version']?.toString() ?? '',
            source: map['source']?.toString() ?? '',
            enabled: map['enabled'] != false,
            installedAt:
                DateTime.tryParse(map['installedAt']?.toString() ?? '') ??
                    DateTime.fromMillisecondsSinceEpoch(0),
            dir: entity.path,
          ),
        );
      } catch (_) {
        continue;
      }
    }
    out.sort((a, b) => b.installedAt.compareTo(a.installedAt));
    return out;
  }

  /// 安装。
  static Future<InstallResult> install(
    PluginEntry entry, {
    required String sourceLabel,
  }) async {
    final url = entry.downloadUrl;
    if (url == null || url.isEmpty) {
      return const InstallResult.fail('这个条目没有下载地址');
    }
    if (!url.toLowerCase().endsWith('.zip')) {
      return const InstallResult.fail(
        '这个条目给的是项目页，不是插件包。装不了——去发布页找 .zip 资产。',
        canOpenPage: true,
      );
    }

    final id = _safeId(entry.id.isEmpty ? entry.name : entry.id);
    final rootDir = await root();
    final staging = Directory('${rootDir.path}/$id.tmp');
    final target = Directory('${rootDir.path}/$id');

    if (await staging.exists()) await staging.delete(recursive: true);
    await staging.create(recursive: true);

    try {
      final bytes = await _download(url);
      final archive = ZipDecoder().decodeBytes(bytes);
      var total = 0;
      for (final file in archive) {
        if (!file.isFile) continue;
        final relative = _safeRelative(file.name);
        if (relative == null) continue; // 绝对路径或 ../：丢掉
        total += file.size;
        if (total > maxUnpackedBytes) {
          throw const FormatException('解压后体积超过上限');
        }
        final out = File('${staging.path}/$relative');
        await out.parent.create(recursive: true);
        await out.writeAsBytes(file.content as List<int>, flush: true);
      }

      final manifest = <String, dynamic>{
        'id': id,
        'name': entry.name,
        'version': entry.version,
        'source': sourceLabel,
        'homepage': entry.homepage,
        'enabled': true,
        'installedAt': DateTime.now().toIso8601String(),
      };
      await File('${staging.path}/manifest.json').writeAsString(
        const JsonEncoder.withIndent('  ').convert(manifest),
      );

      // 原子替换：先把旧的挪走，成功再删旧的。
      Directory? backup;
      if (await target.exists()) {
        backup = Directory('${rootDir.path}/$id.old');
        if (await backup.exists()) await backup.delete(recursive: true);
        await target.rename(backup.path);
      }
      await staging.rename(target.path);
      if (backup != null) await backup.delete(recursive: true);

      final plugin = InstalledPlugin(
        id: id,
        name: entry.name,
        version: entry.version,
        source: sourceLabel,
        enabled: true,
        installedAt: DateTime.now(),
        dir: target.path,
      );
      return InstallResult.ok(plugin);
    } catch (error) {
      try {
        if (await staging.exists()) await staging.delete(recursive: true);
      } catch (_) {}
      return InstallResult.fail('安装失败：$error');
    }
  }

  static Future<void> setEnabled(String id, bool enabled) async {
    final dir = await root();
    final manifest = File('${dir.path}/$id/manifest.json');
    if (!await manifest.exists()) return;
    try {
      final map = jsonDecode(await manifest.readAsString());
      if (map is! Map) return;
      map['enabled'] = enabled;
      await manifest.writeAsString(const JsonEncoder.withIndent('  ').convert(map));
    } catch (_) {
      // 坏 manifest 不改。
    }
  }

  static Future<void> uninstall(String id) async {
    final dir = await root();
    final target = Directory('${dir.path}/$id');
    if (await target.exists()) await target.delete(recursive: true);
  }

  /// 下载。只允许 http/https，且限制大小。
  static Future<List<int>> _download(String url) async {
    final uri = Uri.tryParse(url);
    if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) {
      throw const FormatException('下载地址不是 http/https');
    }
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
    try {
      final request = await client.getUrl(uri);
      request.headers.set(HttpHeaders.userAgentHeader, 'WhaleBox/0.1.7');
      final response = await request.close().timeout(const Duration(seconds: 30));
      if (response.statusCode >= 400) {
        throw FormatException('下载失败 HTTP ${response.statusCode}');
      }
      final builder = BytesBuilder(copy: false);
      await for (final chunk in response) {
        builder.add(chunk);
        if (builder.length > maxBytes) {
          throw const FormatException('包超过 32MB 上限');
        }
      }
      return builder.takeBytes();
    } finally {
      client.close(force: true);
    }
  }

  /// 归一化 id：只留字母数字与 - _ .，防止用它拼路径时跑出目录。
  static String _safeId(String raw) {
    final cleaned = raw
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9\-_.]+'), '-')
        .replaceAll(RegExp(r'-{2,}'), '-');
    final trimmed = cleaned.length > 64 ? cleaned.substring(0, 64) : cleaned;
    return trimmed.isEmpty ? 'plugin' : trimmed;
  }

  /// 解压路径归一化：拒绝绝对路径、盘符、任何 `..` 段。
  static String? _safeRelative(String name) {
    final normalized = name.replaceAll('\\', '/');
    if (normalized.startsWith('/')) return null;
    if (RegExp(r'^[A-Za-z]:').hasMatch(normalized)) return null;
    final parts = <String>[];
    for (final part in normalized.split('/')) {
      if (part.isEmpty || part == '.') continue;
      if (part == '..') return null;
      parts.add(part);
    }
    if (parts.isEmpty) return null;
    return parts.join('/');
  }
}
