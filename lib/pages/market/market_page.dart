import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/whale_prefs.dart';
import '../../theme/whale_theme.dart';
import '../../web/web_session_provider.dart';
import '../../widgets/settings_widgets.dart';
import 'dshmarket_client.dart';
import 'plugin_installer.dart';
import 'plugin_source.dart';

/// 插件市场（0.1.10 重写）。
///
/// 两条数据源并存，职责不同：
///  * **dshmarket**（`/dsh-market/api/v1/*`）：dsh 自带的插件市场，页面里的
///    「已安装/可更新」以它为准——分类、端点、版本全部从 capabilities 读，不硬编码；
///  * **GitHub topic `dsh-plugin`**：社区索引，用来发现还没进市场的插件。
///
/// 安装动作分两种：dshmarket 里有的交给它自己（打开市场面板）；社区条目可以
/// 下载 .zip 装到 App 私有目录（`PluginInstaller`，带 zip-slip 防护与原子替换）。
class MarketPage extends ConsumerStatefulWidget {
  const MarketPage({super.key});

  @override
  ConsumerState<MarketPage> createState() => _MarketPageState();
}

class _MarketPageState extends ConsumerState<MarketPage>
    with SingleTickerProviderStateMixin {
  late final TabController _tabs = TabController(length: 2, vsync: this);
  final TextEditingController _search = TextEditingController();

  /// 0 = GitHub topic，1 = 自定义索引，2 = 内置样例
  int _sourceIndex = 0;
  String _customIndex = '';

  List<PluginEntry> _entries = const <PluginEntry>[];
  bool _loading = false;
  String? _error;

  /// dshmarket 的能力与可更新数。
  DshMarketCapabilities? _caps;
  DshUpdateSummary? _summary;
  bool _marketLoading = true;

  @override
  void initState() {
    super.initState();
    _customIndex = ref.read(whalePrefsProvider)?.marketIndexes ?? '';
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _reload();
      _loadMarket();
    });
  }

  @override
  void dispose() {
    _tabs.dispose();
    _search.dispose();
    super.dispose();
  }

  PluginSource get _source => switch (_sourceIndex) {
        1 => JsonIndexSource(url: _customIndex, labelOverride: '自定义索引'),
        2 => const JsonIndexSource(url: kSampleIndexUrl, labelOverride: '内置样例'),
        _ => const GithubTopicSource(),
      };

  /// 本地过滤后的列表。
  ///
  /// 0.1.15 的问题是搜索框只在「回车」时才去请求数据源（GitHub 那边还会限流），
  /// 用户打的字没有任何即时反馈。现在按 name / description / author / tags
  /// 在本地筛，输入即过滤，不再依赖后端。
  List<PluginEntry> get _visible {
    final query = _search.text.trim().toLowerCase();
    if (query.isEmpty) return _entries;
    return _entries
        .where(
          (entry) =>
              entry.name.toLowerCase().contains(query) ||
              entry.description.toLowerCase().contains(query) ||
              entry.author.toLowerCase().contains(query) ||
              entry.tags.any((tag) => tag.toLowerCase().contains(query)),
        )
        .toList(growable: false);
  }

  Future<void> _reload() async {
    if (_sourceIndex == 1 && _customIndex.trim().isEmpty) {
      setState(() {
        _entries = const <PluginEntry>[];
        _error = '还没有填索引地址。切到「样例」可以先看看列表长什么样。';
      });
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final entries = await _source.list(query: _search.text);
      if (!mounted) return;
      setState(() {
        _entries = entries;
        _loading = false;
      });
    } on PluginSourceException catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = error.message;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = '$error';
      });
    }
  }

  /// 读 dshmarket 的能力与可更新数。失败不挡列表，只在顶部说明原因。
  Future<void> _loadMarket() async {
    final api = DshMarketApi(ref.read(webSessionProvider));
    final caps = await api.capabilities();
    DshUpdateSummary? summary;
    if (caps.available) summary = await api.updatesSummary(caps);
    if (!mounted) return;
    setState(() {
      _caps = caps;
      _summary = summary;
      _marketLoading = false;
    });
  }

  void _saveCustomIndex(String value) {
    _customIndex = value.trim();
    ref.read(whalePrefsProvider)?.marketIndexes = _customIndex;
  }

  /// 交给 DSH 网页里的市场面板（安装、更新、回滚都在那边）。
  void _openInWeb([PluginEntry? entry]) {
    final origin = ref.read(whalePrefsProvider)?.origin ?? 'http://127.0.0.1:3080';
    final target = entry?.homepage ?? entry?.downloadUrl;
    final url = target != null && target.startsWith('http')
        ? target
        : '$origin/?panel=plugin-market';
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      const SnackBar(content: Text('已交给网页：安装与进度在 dsh 自己的市场里')),
    );
    Navigator.of(context).popUntil((route) => route.isFirst);
    unawaited(ref.read(webSessionProvider).loadExternal(url));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: const Text('插件市场'),
        bottom: TabBar(
          controller: _tabs,
          tabs: const <Widget>[
            Tab(text: '已安装'),
            Tab(text: '市场'),
          ],
        ),
        actions: <Widget>[
          IconButton(
            tooltip: '刷新',
            icon: const Icon(Icons.refresh_outlined),
            onPressed: _loading
                ? null
                : () {
                    _reload();
                    _loadMarket();
                  },
          ),
          IconButton(
            tooltip: '在网页里打开',
            icon: const Icon(Icons.open_in_new_outlined),
            onPressed: () => _openInWeb(),
          ),
        ],
      ),
      body: Column(
        children: <Widget>[
          _MarketStatusBar(
            loading: _marketLoading,
            caps: _caps,
            summary: _summary,
            onRefresh: () {
              setState(() => _marketLoading = true);
              _loadMarket();
            },
          ),
          Expanded(
            child: TabBarView(
              controller: _tabs,
              children: <Widget>[
                _InstalledTab(
                  entries: _entries,
                  onOpenWeb: () => _openInWeb(),
                  onBrowse: () => _tabs.animateTo(1),
                ),
                Column(
                  children: <Widget>[
                    _SourceBar(
                      sourceIndex: _sourceIndex,
                      searchController: _search,
                      customIndex: _customIndex,
                      onSourceChanged: (index) {
                        setState(() => _sourceIndex = index);
                        _reload();
                      },
                      onSearch: _reload,
                      // 输入即过滤（本地），不等回车也不打网络。
                      onQueryChanged: (_) => setState(() {}),
                      onCustomIndexCommitted: _saveCustomIndex,
                    ),
                    if (_loading) const LinearProgressIndicator(minHeight: 2),
                    if (_error != null)
                      Container(
                        width: double.infinity,
                        margin: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: theme.colorScheme.error.withValues(alpha: 0.08),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Text(
                          _error!,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: theme.colorScheme.error,
                            height: 1.5,
                          ),
                        ),
                      ),
                    Expanded(child: _buildList(theme)),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildList(ThemeData theme) {
    final visible = _visible;
    if (_entries.isEmpty && !_loading && _error == null) {
      return Center(
        child: Text(
          '没有结果。换个搜索词，或切到「样例」确认列表是通的。',
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurface.withValues(alpha: 0.55),
          ),
        ),
      );
    }
    return RefreshIndicator(
      onRefresh: _reload,
      child: ListView.separated(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        itemCount: visible.length,
        separatorBuilder: (_, __) => const SizedBox(height: 8),
        itemBuilder: (context, index) {
          final entry = visible[index];
          return _PluginCard(entry: entry, onTap: () => _showDetail(entry));
        },
      ),
    );
  }

  void _showDetail(PluginEntry entry) {
    // 条目只有两类：有 .zip 下载地址的（plugin）能装到本机；只有仓库地址的
    // （project）不该给安装按钮——0.1.15 点「安装到本机」才报「这是项目页」，
    // 等于让用户先撞一次墙。判定就用索引给的 downloadUrl，不猜。
    final download = (entry.downloadUrl ?? '').trim();
    final installable = download.toLowerCase().endsWith('.zip');
    String? message;
    bool busy = false;
    bool ok = false;
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (sheetContext) {
        final theme = Theme.of(sheetContext);
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    _PluginAvatar(entry: entry, size: 44),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Text(
                            entry.name,
                            style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600),
                          ),
                          Text(
                            <String>[
                              if (entry.version.isNotEmpty) 'v${entry.version}',
                              if (entry.author.isNotEmpty) entry.author,
                            ].join(' · '),
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: theme.colorScheme.onSurface.withValues(alpha: 0.55),
                            ),
                          ),
                        ],
                      ),
                    ),
                    _RiskChip(risk: entry.risk),
                  ],
                ),
                if (entry.description.isNotEmpty) ...<Widget>[
                  const SizedBox(height: 14),
                  Text(entry.description, style: theme.textTheme.bodyMedium?.copyWith(height: 1.6)),
                ],
                const SizedBox(height: 16),
                Text(
                  installable
                      ? '安装到本机：下载 .zip → 解到 App 私有目录 → 网页刷新后由 dsh 加载。'
                          '已经在 dshmarket 里的插件，直接在网页市场里装/更新更稳。'
                      : '这个条目只给了仓库地址，没有可安装的 .zip 包。'
                          '回到发布页找 Release 里的 .zip 资产，或者直接在网页市场里装。',
                  style: theme.textTheme.bodySmall?.copyWith(
                    height: 1.5,
                    color: theme.colorScheme.onSurface.withValues(alpha: 0.55),
                  ),
                ),
                const SizedBox(height: 14),
                StatefulBuilder(
                  builder: (innerContext, setSheet) {
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: <Widget>[
                        if (message != null) ...<Widget>[
                          Text(
                            message!,
                            style: theme.textTheme.bodySmall?.copyWith(
                              height: 1.5,
                              color: ok ? WhalePalette.accent : theme.colorScheme.error,
                            ),
                          ),
                          const SizedBox(height: 10),
                        ],
                        if (installable)
                          FilledButton.icon(
                            onPressed: busy
                                ? null
                                : () async {
                                    setSheet(() {
                                      busy = true;
                                      message = null;
                                    });
                                    final result = await PluginInstaller.install(
                                      entry,
                                      sourceLabel: _source.label,
                                    );
                                    if (!innerContext.mounted) return;
                                    setSheet(() {
                                      busy = false;
                                      ok = result.ok;
                                      message = result.ok
                                          ? '已安装到本机：${result.plugin!.name}'
                                          : result.reason;
                                    });
                                    if (result.ok) {
                                      final prefs = ref.read(whalePrefsProvider);
                                      final ids = <String>{
                                        ...?prefs?.installedPlugins,
                                        result.plugin!.id,
                                      }.toList();
                                      await prefs?.setInstalledPlugins(ids);
                                      // 让「已安装」Tab 与设置页的计数立刻跟上。
                                      if (mounted) setState(() {});
                                    }
                                  },
                            icon: busy
                                ? const SizedBox(
                                    width: 16,
                                    height: 16,
                                    child: CircularProgressIndicator(strokeWidth: 2),
                                  )
                                : const Icon(Icons.download_outlined, size: 18),
                            label: Text(busy ? '正在安装…' : '安装到本机'),
                          ),
                        if (!installable)
                          FilledButton.icon(
                            onPressed: () {
                              Navigator.of(innerContext).pop();
                              _openInWeb(entry);
                            },
                            icon: const Icon(Icons.open_in_new_outlined, size: 18),
                            label: const Text('打开仓库页'),
                          ),
                        const SizedBox(height: 6),
                        TextButton.icon(
                          onPressed: () {
                            Navigator.of(innerContext).pop();
                            _openInWeb(entry);
                          },
                          icon: const Icon(Icons.storefront_outlined, size: 16),
                          label: const Text('去 dsh 网页市场装/更新'),
                        ),
                      ],
                    );
                  },
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// 顶部状态条：dshmarket 的版本、runtime、可更新数。
class _MarketStatusBar extends StatelessWidget {
  const _MarketStatusBar({
    required this.loading,
    required this.caps,
    required this.summary,
    required this.onRefresh,
  });

  final bool loading;
  final DshMarketCapabilities? caps;
  final DshUpdateSummary? summary;
  final VoidCallback onRefresh;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final caps = this.caps;
    final String title;
    final String subtitle;
    var ok = false;

    if (loading) {
      title = '正在读取 dshmarket';
      subtitle = '/dsh-market/api/v1/capabilities';
    } else if (caps == null || !caps.available) {
      title = 'dshmarket 不可用';
      subtitle = describeMarketFailure(caps ?? const DshMarketCapabilities.unavailable('未取到'));
    } else {
      ok = true;
      title = caps.summary;
      final s = summary;
      subtitle = s == null
          ? '读不到可更新汇总'
          : (s.available
              ? '可更新 ${s.updatable} / 已检查 ${s.checked}'
              : '汇总不可用：${s.reason ?? '未知'}');
    }

    return Container(
      width: double.infinity,
      margin: const EdgeInsets.fromLTRB(16, 8, 16, 4),
      padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
      decoration: BoxDecoration(
        color: theme.colorScheme.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: (ok ? WhalePalette.accent : theme.colorScheme.error).withValues(alpha: 0.25),
        ),
      ),
      child: Row(
        children: <Widget>[
          Icon(
            ok ? Icons.storefront_outlined : Icons.error_outline,
            size: 18,
            color: ok ? WhalePalette.accent : theme.colorScheme.error,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  title,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  style: theme.textTheme.bodySmall?.copyWith(
                    fontSize: 11.5,
                    height: 1.4,
                    color: theme.colorScheme.onSurface.withValues(alpha: 0.55),
                  ),
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: '重新读取',
            onPressed: loading ? null : onRefresh,
            icon: loading
                ? const SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.refresh_outlined, size: 18),
          ),
        ],
      ),
    );
  }
}

/// 数据源切换 + 搜索。
class _SourceBar extends StatelessWidget {
  const _SourceBar({
    required this.sourceIndex,
    required this.searchController,
    required this.customIndex,
    required this.onSourceChanged,
    required this.onSearch,
    required this.onQueryChanged,
    required this.onCustomIndexCommitted,
  });

  final int sourceIndex;
  final TextEditingController searchController;
  final String customIndex;
  final ValueChanged<int> onSourceChanged;
  final VoidCallback onSearch;
  final ValueChanged<String> onQueryChanged;
  final ValueChanged<String> onCustomIndexCommitted;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
      child: Column(
        children: <Widget>[
          TextField(
            controller: searchController,
            textInputAction: TextInputAction.search,
            onChanged: onQueryChanged,
            onSubmitted: (_) => onSearch(),
            decoration: InputDecoration(
              hintText: '搜索插件名或描述',
              prefixIcon: const Icon(Icons.search, size: 18),
              suffixIcon: IconButton(
                icon: const Icon(Icons.arrow_forward_outlined, size: 18),
                onPressed: onSearch,
              ),
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: <Widget>[
              Text(
                '数据源',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurface.withValues(alpha: 0.5),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: DropdownButton<int>(
                  value: sourceIndex,
                  isDense: true,
                  isExpanded: true,
                  underline: const SizedBox.shrink(),
                  items: const <DropdownMenuItem<int>>[
                    DropdownMenuItem<int>(value: 0, child: Text('GitHub · dsh-plugin')),
                    DropdownMenuItem<int>(value: 1, child: Text('自定义索引')),
                    DropdownMenuItem<int>(value: 2, child: Text('内置样例')),
                  ],
                  onChanged: (value) {
                    if (value != null) onSourceChanged(value);
                  },
                ),
              ),
            ],
          ),
          if (sourceIndex == 1)
            TextField(
              autocorrect: false,
              decoration: const InputDecoration(
                hintText: 'https://…/index.json',
              ),
              onSubmitted: onCustomIndexCommitted,
            ),
        ],
      ),
    );
  }
}

/// 插件卡片。
class _PluginCard extends StatelessWidget {
  const _PluginCard({required this.entry, required this.onTap});

  final PluginEntry entry;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Material(
      color: theme.colorScheme.surface,
      borderRadius: BorderRadius.circular(16),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              _PluginAvatar(entry: entry, size: 44),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Row(
                      children: <Widget>[
                        Expanded(
                          child: Text(
                            entry.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodyLarge?.copyWith(
                              fontSize: 15,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        _RiskChip(risk: entry.risk),
                      ],
                    ),
                    if (entry.description.isNotEmpty) ...<Widget>[
                      const SizedBox(height: 4),
                      Text(
                        entry.description,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          fontSize: 12,
                          height: 1.45,
                          color: theme.colorScheme.onSurface.withValues(alpha: 0.6),
                        ),
                      ),
                    ],
                    const SizedBox(height: 4),
                    Text(
                      <String>[
                        if (entry.version.isNotEmpty) 'v${entry.version}',
                        if (entry.author.isNotEmpty) entry.author,
                      ].join(' · '),
                      style: theme.textTheme.labelSmall?.copyWith(
                        fontSize: 11,
                        color: theme.colorScheme.onSurface.withValues(alpha: 0.4),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 4),
              Icon(
                Icons.chevron_right_outlined,
                size: 20,
                color: theme.colorScheme.onSurface.withValues(alpha: 0.3),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 头像：有 iconUrl 就拉网络图，没有就用首字母色块。
class _PluginAvatar extends StatelessWidget {
  const _PluginAvatar({required this.entry, required this.size});

  final PluginEntry entry;
  final double size;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final url = entry.iconUrl;
    return ClipRRect(
      borderRadius: BorderRadius.circular(14),
      child: SizedBox(
        width: size,
        height: size,
        child: url == null || url.isEmpty
            ? Container(
                color: WhalePalette.accent.withValues(alpha: 0.12),
                alignment: Alignment.center,
                child: Text(
                  entry.name.isEmpty ? '?' : entry.name.characters.first.toUpperCase(),
                  style: TextStyle(
                    fontSize: size * 0.4,
                    fontWeight: FontWeight.w600,
                    color: WhalePalette.accent,
                  ),
                ),
              )
            : Image.network(
                url,
                fit: BoxFit.cover,
                errorBuilder: (context, error, stack) => Container(
                  color: theme.colorScheme.surfaceContainerHighest,
                  alignment: Alignment.center,
                  child: Icon(Icons.extension_outlined, size: size * 0.45),
                ),
              ),
      ),
    );
  }
}

/// 风险标签。
class _RiskChip extends StatelessWidget {
  const _RiskChip({required this.risk});

  final String risk;

  @override
  Widget build(BuildContext context) {
    final (label, color) = switch (risk) {
      'low' => ('低风险', const Color(0xFF2FA36B)),
      'medium' => ('中风险', const Color(0xFFE0A32E)),
      'high' => ('高风险', const Color(0xFFD9534F)),
      _ => ('未评估', const Color(0xFF8A94A6)),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        label,
        style: TextStyle(fontSize: 10, height: 1.2, color: color, fontWeight: FontWeight.w600),
      ),
    );
  }
}

/// 「已安装」页签：本机私有目录里的插件（可启停、卸载）。
class _InstalledTab extends StatefulWidget {
  const _InstalledTab({
    required this.entries,
    required this.onOpenWeb,
    required this.onBrowse,
  });

  final List<PluginEntry> entries;
  final VoidCallback onOpenWeb;
  final VoidCallback onBrowse;

  @override
  State<_InstalledTab> createState() => _InstalledTabState();
}

class _InstalledTabState extends State<_InstalledTab> {
  List<InstalledPlugin> _plugins = const <InstalledPlugin>[];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final plugins = await PluginInstaller.list();
    if (!mounted) return;
    setState(() {
      _plugins = plugins;
      _loading = false;
    });
  }

  String? _latestVersionFor(InstalledPlugin plugin) {
    for (final entry in widget.entries) {
      if (entry.name.trim().toLowerCase() == plugin.name.trim().toLowerCase()) {
        if (entry.version.isNotEmpty && entry.version != plugin.version) return entry.version;
      }
    }
    return null;
  }

  Future<void> _toggle(InstalledPlugin plugin, bool enabled) async {
    await PluginInstaller.setEnabled(plugin.id, enabled);
    await _load();
  }

  Future<void> _uninstall(InstalledPlugin plugin) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('卸载 ${plugin.name}？'),
        content: const Text('会删除本地的插件文件。dsh 运行时里的同名片要刷新网页后才消失。'),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('卸载'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await PluginInstaller.uninstall(plugin.id);
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (_loading) {
      return const Center(
        child: SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2)),
      );
    }
    if (_plugins.isEmpty) {
      return Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            children: <Widget>[
              WhaleEmptyState(
                message: '本机还没有装插件。\n市场里带 .zip 资产的条目可以直接装到这里。',
                action: FilledButton.tonal(
                  onPressed: widget.onBrowse,
                  child: const Text('去市场看看'),
                ),
              ),
              TextButton(onPressed: widget.onOpenWeb, child: const Text('打开 dsh 的插件市场')),
            ],
          ),
        ),
      );
    }
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 28),
        children: <Widget>[
          Text(
            '已装 ${_plugins.length} 个 · 装在 App 私有目录，卸载 App 才会一起删',
            style: theme.textTheme.bodySmall?.copyWith(
              fontSize: 12,
              color: theme.colorScheme.onSurface.withValues(alpha: 0.45),
            ),
          ),
          const SizedBox(height: 10),
          for (final plugin in _plugins)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: WhaleCard(
                dividers: false,
                children: <Widget>[
                  Padding(
                    padding: const EdgeInsets.fromLTRB(14, 12, 8, 8),
                    child: Row(
                      children: <Widget>[
                        Container(
                          width: 40,
                          height: 40,
                          decoration: BoxDecoration(
                            color: theme.colorScheme.primary.withValues(alpha: 0.10),
                            borderRadius: BorderRadius.circular(14),
                          ),
                          child: Icon(
                            Icons.extension_outlined,
                            size: 20,
                            color: theme.colorScheme.primary,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              Text(
                                plugin.name,
                                style: theme.textTheme.bodyLarge?.copyWith(
                                  fontSize: 15.5,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                <String>[
                                  if (plugin.version.isNotEmpty) 'v${plugin.version}',
                                  if (plugin.source.isNotEmpty) plugin.source,
                                  if (_latestVersionFor(plugin) != null)
                                    '有更新 v${_latestVersionFor(plugin)}',
                                ].join(' · '),
                                style: theme.textTheme.bodySmall?.copyWith(
                                  fontSize: 12,
                                  color: _latestVersionFor(plugin) != null
                                      ? WhalePalette.accent
                                      : theme.colorScheme.onSurface.withValues(alpha: 0.5),
                                ),
                              ),
                            ],
                          ),
                        ),
                        Switch.adaptive(
                          value: plugin.enabled,
                          onChanged: (value) => _toggle(plugin, value),
                        ),
                        IconButton(
                          tooltip: '卸载',
                          onPressed: () => _uninstall(plugin),
                          icon: const Icon(Icons.delete_outline, size: 20),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          const SizedBox(height: 6),
          Center(
            child: TextButton.icon(
              onPressed: widget.onOpenWeb,
              icon: const Icon(Icons.open_in_new_outlined, size: 16),
              label: const Text('在 dsh 市场里看这些插件'),
            ),
          ),
        ],
      ),
    );
  }
}
