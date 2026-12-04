import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// 归一化之后的插件条目。
///
/// 不同来源的字段名五花八门（GitHub 叫 `full_name`/`stargazers_count`，
/// 索引 JSON 可能叫 `package`/`summary`），这里统一成一套，界面只认这套。
class PluginEntry {
  const PluginEntry({
    required this.id,
    required this.name,
    required this.version,
    required this.description,
    required this.author,
    required this.risk,
    required this.iconUrl,
    required this.downloadUrl,
    required this.minApp,
    required this.tags,
    required this.homepage,
  });

  final String id;
  final String name;
  final String version;
  final String description;
  final String author;

  /// 风险标记：`unknown` / `low` / `medium` / `high`。
  ///
  /// 目前只有 GitHub 源会给「来源可信度」这种粗粒度判断（未认证作者 = unknown），
  /// 真正的沙箱评估要等安装链路做完才有意义。
  final String risk;

  final String? iconUrl;
  final String? downloadUrl;
  final String? minApp;
  final List<String> tags;
  final String? homepage;
}

/// 插件数据源。
///
/// 抽象出来的目的：市场页永远只调 [list] / [search]，换源不需要动 UI。
/// 先实现两个——GitHub topic 与任意 JSON 索引。
abstract class PluginSource {
  /// 给界面看的名字。
  String get label;

  /// 拉列表。[query] 为空表示不带搜索词。
  Future<List<PluginEntry>> list({String? query});
}

/// GitHub topic 源。
///
/// 为什么用它当默认：dshplugin.store 首页写着「Community plugins synced from
/// the GitHub topic dsh-plugin」，也就是说它自己就是从这个 topic 同步的。
/// 与其去逆它的 Next.js 内部接口（随时会变、还可能有反爬），不如直接用
/// 公开、有文档、字段稳定的 GitHup Search API。
///
/// 匿名调用限速 10 次/分钟、60 次/小时；把 `token` 填进设置可以放宽到 30 次/分钟。
class GithubTopicSource implements PluginSource {
  const GithubTopicSource({this.topic = 'dsh-plugin', this.token});

  final String topic;
  final String? token;

  @override
  String get label => 'GitHub · topic:$topic';

  @override
  Future<List<PluginEntry>> list({String? query}) async {
    final q = (query == null || query.trim().isEmpty)
        ? 'topic:$topic'
        : 'topic:$topic ${query.trim()}';
    final uri = Uri.https('api.github.com', '/search/repositories', <String, String>{
      'q': q,
      'sort': 'stars',
      'order': 'desc',
      'per_page': '40',
    });

    final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
    try {
      final request = await client.getUrl(uri);
      request.headers.set(HttpHeaders.acceptHeader, 'application/vnd.github+json');
      request.headers.set(HttpHeaders.userAgentHeader, 'WhaleBox/0.1.1');
      final accessToken = token;
      if (accessToken != null && accessToken.isNotEmpty) {
        request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $accessToken');
      }
      final response = await request.close().timeout(const Duration(seconds: 15));
      final body = await response.transform(utf8.decoder).join();
      if (response.statusCode == 403 || response.statusCode == 429) {
        throw const PluginSourceException('GitHub 限速了，等一分钟再刷，或到设置里填一个 token');
      }
      if (response.statusCode >= 400) {
        throw PluginSourceException('GitHub 返回 HTTP ${response.statusCode}');
      }
      final decoded = jsonDecode(body);
      final items = (decoded is Map ? decoded['items'] : null);
      if (items is! List) return const <PluginEntry>[];
      return items
          .map(_fromGithubRepo)
          .whereType<PluginEntry>()
          .toList(growable: false);
    } on SocketException catch (error) {
      throw PluginSourceException('连不上 GitHub：${error.osError?.message ?? '网络不可达'}');
    } on TimeoutException {
      throw const PluginSourceException('GitHub 响应超时');
    } finally {
      client.close(force: true);
    }
  }

  static PluginEntry? _fromGithubRepo(Object? node) {
    if (node is! Map) return null;
    String pick(List<String> keys) {
      for (final key in keys) {
        final value = node[key];
        if (value is String && value.trim().isNotEmpty) return value.trim();
      }
      return '';
    }

    final fullName = pick(<String>['full_name', 'name']);
    if (fullName.isEmpty) return null;
    final owner = (node['owner'] is Map)
        ? ((node['owner'] as Map)['login']?.toString() ?? '')
        : '';
    final topics = node['topics'];
    return PluginEntry(
      id: node['id']?.toString() ?? fullName,
      name: fullName,
      version: pick(<String>['version']),
      description: pick(<String>['description']),
      author: owner,
      risk: 'unknown',
      iconUrl: owner.isEmpty ? null : 'https://github.com/$owner.png?size=96',
      downloadUrl: pick(<String>['html_url']),
      minApp: null,
      tags: topics is List ? topics.map((t) => t.toString()).take(4).toList() : const <String>[],
      homepage: pick(<String>['homepage', 'html_url']),
    );
  }
}

/// 任意 JSON 索引源（自定义地址，也用于内置样例）。
class JsonIndexSource implements PluginSource {
  const JsonIndexSource({required this.url, this.labelOverride});

  final String url;
  final String? labelOverride;

  @override
  String get label => labelOverride ?? url;

  @override
  Future<List<PluginEntry>> list({String? query}) async {
    final raw = await fetch();
    final filtered = (query == null || query.trim().isEmpty)
        ? raw
        : raw
            .where((e) =>
                e.name.toLowerCase().contains(query.toLowerCase()) ||
                e.description.toLowerCase().contains(query.toLowerCase()))
            .toList(growable: false);
    return filtered;
  }

  Future<List<PluginEntry>> fetch() async {
    if (url == kSampleIndexUrl) return _sample;
    final uri = Uri.tryParse(url);
    if (uri == null || !uri.hasScheme) {
      throw const PluginSourceException('索引地址不完整');
    }
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
    try {
      final request = await client.getUrl(uri);
      request.headers.set(HttpHeaders.acceptHeader, 'application/json');
      final response = await request.close().timeout(const Duration(seconds: 12));
      if (response.statusCode >= 400) {
        throw PluginSourceException('HTTP ${response.statusCode}');
      }
      final body = await response.transform(utf8.decoder).join();
      return parse(jsonDecode(body));
    } on SocketException catch (error) {
      throw PluginSourceException('连不上：${error.osError?.message ?? '网络不可达'}');
    } finally {
      client.close(force: true);
    }
  }

  /// 宽容解析：顶层数组、`{plugins:[]}`、`{entries:[]}`，或对象里任意一个数组。
  static List<PluginEntry> parse(Object? root) {
    List<Object?>? list;
    if (root is List) {
      list = root;
    } else if (root is Map) {
      for (final key in <String>['plugins', 'entries', 'items', 'packages', 'list']) {
        final value = root[key];
        if (value is List) {
          list = value;
          break;
        }
      }
      list ??= () {
        for (final value in root.values) {
          if (value is List && value.isNotEmpty) return value;
        }
        return null;
      }();
    }
    if (list == null) return const <PluginEntry>[];
    return list.map(_fromIndexNode).whereType<PluginEntry>().toList(growable: false);
  }

  static PluginEntry? _fromIndexNode(Object? node) {
    if (node is String) {
      return PluginEntry(
        id: node,
        name: node,
        version: '',
        description: '',
        author: '',
        risk: 'unknown',
        iconUrl: null,
        downloadUrl: null,
        minApp: null,
        tags: const <String>[],
        homepage: null,
      );
    }
    if (node is! Map) return null;
    String pick(List<String> keys) {
      for (final key in keys) {
        final value = node[key];
        if (value is String && value.trim().isNotEmpty) return value.trim();
        if (value is num) return value.toString();
      }
      return '';
    }

    final name = pick(<String>['name', 'title', 'package', 'id', 'key']);
    if (name.isEmpty) return null;
    final tags = node['tags'] ?? node['keywords'];
    return PluginEntry(
      id: pick(<String>['id', 'key', 'package', 'name']),
      name: name,
      version: pick(<String>['version', 'latest', 'latestVersion']),
      description: pick(<String>['description', 'summary', 'desc', 'about']),
      author: pick(<String>['author', 'publisher', 'owner', 'maintainer']),
      risk: pick(<String>['risk', 'riskLevel']).isEmpty ? 'unknown' : pick(<String>['risk', 'riskLevel']),
      iconUrl: pick(<String>['icon', 'iconUrl', 'logo']).isEmpty ? null : pick(<String>['icon', 'iconUrl', 'logo']),
      downloadUrl: pick(<String>['downloadUrl', 'download', 'archive', 'tarball']).isEmpty
          ? null
          : pick(<String>['downloadUrl', 'download', 'archive', 'tarball']),
      minApp: pick(<String>['minApp', 'minVersion']).isEmpty ? null : pick(<String>['minApp', 'minVersion']),
      tags: tags is List ? tags.map((t) => t.toString()).take(4).toList() : const <String>[],
      homepage: pick(<String>['homepage', 'url', 'repo']).isEmpty ? null : pick(<String>['homepage', 'url', 'repo']),
    );
  }

  /// 内置样例：用来验证列表/搜索/详情渲染，不代表真实插件。
  static const String kSampleUrl = 'sample://builtin';

  static const List<PluginEntry> _sample = <PluginEntry>[
    PluginEntry(
      id: 'sample-toolbox',
      name: 'toolbox（示例）',
      version: '1.2.0',
      description: '一组常用小工具：时间、编码、正则测试。内置样例，不会真的安装。',
      author: 'whalebox',
      risk: 'low',
      iconUrl: null,
      downloadUrl: null,
      minApp: '0.1.0',
      tags: <String>['tools', 'utils'],
      homepage: null,
    ),
    PluginEntry(
      id: 'sample-theme',
      name: 'theme-pack（示例）',
      version: '0.4.1',
      description: '深色主题包，含两套配色与一组图标。',
      author: 'whalebox',
      risk: 'low',
      iconUrl: null,
      downloadUrl: null,
      minApp: '0.1.0',
      tags: <String>['theme'],
      homepage: null,
    ),
    PluginEntry(
      id: 'sample-voice',
      name: 'voice-input（示例）',
      version: '2.0.0',
      description: '语音输入插件，调用系统识别服务。',
      author: 'whalebox',
      risk: 'medium',
      iconUrl: null,
      downloadUrl: null,
      minApp: '0.1.0',
      tags: <String>['voice', 'asr'],
      homepage: null,
    ),
  ];
}

/// 样例索引的地址别名。
const String kSampleIndexUrl = JsonIndexSource.kSampleUrl;

/// 数据源统一抛这个，界面只负责把 message 显示出来。
class PluginSourceException implements Exception {
  const PluginSourceException(this.message);

  final String message;

  @override
  String toString() => message;
}
