import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/app_info.dart';
import '../../core/whale_prefs.dart';
import '../../theme/whale_theme.dart';
import '../../web/web_session_provider.dart';
import '../../widgets/settings_widgets.dart';
import '../about/about_page.dart';
import '../hosts/hosts_page.dart';
import '../market/market_page.dart';
import '../permissions/permissions_page.dart';
import '../permissions/phone_control_page.dart';
import 'about_pages.dart';
import 'ai_pages.dart';
import 'appearance_pages.dart';

/// App 设置（0.1.7 结构，照 dsh-go 分组，配色与图标是鲸盒自己的）。
///
/// 顶部：返回钮 + 大标题「设置」+ 搜索框 + 账号卡（头像/账号/余额 + 引擎状态行）。
/// 六组：AI / 能力 / 外观 / 通用 / 主机 / 帮助与关于。
/// 每一行点开都是真实二级页，没有「开发中」，也没有界面切换、社区、宠物。
class SettingsPage extends ConsumerStatefulWidget {
  const SettingsPage({super.key});

  @override
  ConsumerState<SettingsPage> createState() => _SettingsPageState();
}

/// 一行设置。搜索就是在这张表上做的，所以每行必须自带 group 与 title。
class _SettingItem {
  const _SettingItem({
    required this.group,
    required this.title,
    required this.icon,
    this.subtitle,
    this.tint,
    this.trailing,
    this.onTap,
    this.switchValue,
    this.onSwitch,
  });

  final String group;
  final String title;
  final String? subtitle;
  final IconData icon;
  final Color? tint;
  final String? trailing;
  final VoidCallback? onTap;
  final bool? switchValue;
  final ValueChanged<bool>? onSwitch;
}

class _SettingsPageState extends ConsumerState<SettingsPage> {
  final TextEditingController _search = TextEditingController();
  final FocusNode _searchFocus = FocusNode();
  String _query = '';

  @override
  void initState() {
    super.initState();
    // 从二级页返回时不要恢复搜索框焦点：否则键盘自动弹起，
    // 下一次滚动会被输入法当成滑行输入（实测会往搜索框里灌字母）。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _searchFocus.unfocus();
    });
  }

  @override
  void dispose() {
    _search.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  void _push(Widget page) {
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));
  }

  // ─────────────────────────── 行表 ───────────────────────────

  List<_SettingItem> _rows(WhalePrefs? prefs) {
    final pluginCount = prefs?.installedPlugins.length ?? 0;
    return <_SettingItem>[
      // ── AI ────────────────────────────────────────────────
      _SettingItem(
        group: 'AI',
        title: '模型',
        subtitle: '只列 DeepSeek 系列，切换立刻生效',
        icon: Icons.memory_outlined,
        tint: WhalePalette.accent,
        onTap: () => _push(const ModelPage()),
      ),
      _SettingItem(
        group: 'AI',
        title: '权限',
        subtitle: '联网搜索、图像、语音、手机操控等工具授权',
        icon: Icons.verified_user_outlined,
        tint: const Color(0xFF2E8FB0),
        onTap: () => _push(const AiPermissionsPage()),
      ),
      _SettingItem(
        group: 'AI',
        title: '个性化',
        subtitle: '称呼与回复风格',
        icon: Icons.person_outline,
        tint: const Color(0xFF8A6FD0),
        onTap: () => _push(const PersonaPage()),
      ),

      // ── 能力（由插件动态生成）──────────────────────────────
      _SettingItem(
        group: '能力',
        title: '手机操控',
        subtitle: prefs?.toolEnabled('phoneControl') == true
            ? '已开启 · 无障碍服务由系统设置控制'
            : '看屏幕、帮你点按，随时可以停',
        icon: Icons.touch_app_outlined,
        tint: const Color(0xFF4A7BD0),
        trailing: prefs?.toolEnabled('phoneControl') == true ? '开' : '关',
        onTap: () => _push(const PhoneControlPage()),
      ),
      _SettingItem(
        group: '能力',
        title: '联网搜索',
        subtitle: '允许模型查网',
        icon: Icons.public_outlined,
        tint: const Color(0xFF3C9A82),
        trailing: prefs?.toolEnabled('webSearch') == true ? '开' : '关',
        onTap: () => _push(
          const AiPermissionsPage(),
        ),
      ),
      _SettingItem(
        group: '能力',
        title: '图像与视频',
        subtitle: '读取贴进来的图片与视频帧',
        icon: Icons.image_outlined,
        tint: const Color(0xFFC08A3E),
        trailing: prefs?.toolEnabled('image') == true ? '开' : '关',
        onTap: () => _push(const AiPermissionsPage()),
      ),
      _SettingItem(
        group: '能力',
        title: '插件',
        subtitle: pluginCount == 0 ? '还没装插件 · 进市场看看' : '已装 $pluginCount 个',
        icon: Icons.extension_outlined,
        tint: const Color(0xFF8A6FD0),
        trailing: '$pluginCount',
        onTap: () => _push(const MarketPage()),
      ),
      _SettingItem(
        group: '能力',
        title: '语音朗读',
        subtitle: '把回答读出来（需语音开关与系统 TTS）',
        icon: Icons.graphic_eq_outlined,
        tint: const Color(0xFF2E8FB0),
        trailing: prefs?.voiceEnabled == true ? '开' : '关',
        onTap: () => _push(const VoicePage()),
      ),
      _SettingItem(
        group: '能力',
        title: '中文思考',
        subtitle: '要求模型用中文写推理过程',
        icon: Icons.translate_outlined,
        tint: WhalePalette.accent,
        trailing: prefs?.toolEnabled('zhThinking') == true ? '开' : '关',
        onTap: () => _push(const AiPermissionsPage()),
      ),

      // ── 外观 ──────────────────────────────────────────────
      _SettingItem(
        group: '外观',
        title: '主题',
        subtitle: '深海蓝固定，只调明暗',
        icon: Icons.contrast_outlined,
        tint: const Color(0xFF4A7BD0),
        trailing: switch (ref.read(themeModeProvider)) {
          ThemeMode.system => '跟随系统',
          ThemeMode.light => '浅色',
          ThemeMode.dark => '深色',
        },
        onTap: () => _push(const AppearancePage()),
      ),
      _SettingItem(
        group: '外观',
        title: '对话字号',
        subtitle: '原生对话页的字号',
        icon: Icons.format_size_outlined,
        tint: const Color(0xFF3C9A82),
        trailing: '${prefs?.chatFontSize ?? 100}%',
        onTap: () => _push(const ChatFontSizePage()),
      ),
      _SettingItem(
        group: '外观',
        title: '完成后收起过程',
        subtitle: '把工具过程折成一行摘要',
        icon: Icons.unfold_less_outlined,
        tint: const Color(0xFFC08A3E),
        switchValue: prefs?.collapseProcess ?? true,
        onSwitch: (value) {
          prefs?.collapseProcess = value;
          setState(() {});
        },
      ),

      // ── 通用 ──────────────────────────────────────────────
      _SettingItem(
        group: '通用',
        title: '语言',
        subtitle: '原生页文案语言',
        icon: Icons.translate_outlined,
        tint: const Color(0xFF4A7BD0),
        trailing: switch (prefs?.locale ?? 'zh') {
          'en' => 'English',
          'system' => '跟随系统',
          _ => '简体中文',
        },
        onTap: () => _push(const LanguagePage()),
      ),
      _SettingItem(
        group: '通用',
        title: '启动时进入',
        subtitle: '冷启动落在工作还是酒馆',
        icon: Icons.rocket_launch_outlined,
        tint: WhalePalette.accent,
        trailing: (prefs?.startupTarget ?? 'work') == 'tavern' ? '酒馆' : '工作',
        onTap: () => showStartupTargetSheet(context, ref),
      ),
      _SettingItem(
        group: '通用',
        title: '通知',
        subtitle: '网页提醒推到通知栏',
        icon: Icons.notifications_outlined,
        tint: const Color(0xFFC08A3E),
        trailing: prefs?.notifyEnabled == true ? '开' : '关',
        onTap: () => _push(const NotifyPage()),
      ),
      _SettingItem(
        group: '通用',
        title: '语音',
        subtitle: '朗读开关与语速',
        icon: Icons.record_voice_over_outlined,
        tint: const Color(0xFF2E8FB0),
        trailing: '${prefs?.voiceRate ?? 100}%',
        onTap: () => _push(const VoicePage()),
      ),
      _SettingItem(
        group: '通用',
        title: '性能',
        subtitle: '快 / 均衡 / 省电，清网页缓存',
        icon: Icons.speed_outlined,
        tint: const Color(0xFF3C9A82),
        trailing: switch (prefs?.performance ?? 'balanced') {
          'fast' => '优先快',
          'saver' => '省电',
          _ => '均衡',
        },
        onTap: () => _push(const PerformancePage()),
      ),
      _SettingItem(
        group: '通用',
        title: '后台运行',
        subtitle: '退后台是否保留连接',
        icon: Icons.nightlight_outlined,
        tint: const Color(0xFF8A6FD0),
        trailing: prefs?.backgroundRun == true ? '保留' : '不保留',
        onTap: () => _push(const BackgroundPage()),
      ),
      _SettingItem(
        group: '通用',
        title: '系统权限',
        subtitle: '文件 / 相册 / 相机 / 麦克风 / 通知 / 悬浮窗 / 无障碍',
        icon: Icons.shield_outlined,
        tint: const Color(0xFF4A7BD0),
        onTap: () => _push(const PermissionsPage()),
      ),
      _SettingItem(
        group: '通用',
        title: '隐私与分享',
        subtitle: '诊断包内容、清缓存、重置设置',
        icon: Icons.lock_outline,
        tint: WhalePalette.danger,
        onTap: () => _push(const PrivacyPage()),
      ),

      // ── 主机 ──────────────────────────────────────────────
      _SettingItem(
        group: '主机',
        title: '本机引擎',
        subtitle: prefs?.origin ?? 'http://127.0.0.1:3080',
        icon: Icons.dns_outlined,
        tint: const Color(0xFF3C9A82),
        onTap: () => _push(const LocalEnginePage()),
      ),
      _SettingItem(
        group: '主机',
        title: '远程主机',
        subtitle: '局域网 / SSH / DSH Remote',
        icon: Icons.lan_outlined,
        tint: WhalePalette.accent,
        onTap: () => _push(const HostsPage()),
      ),
      _SettingItem(
        group: '主机',
        title: '引擎参数',
        subtitle: '启动命令、工作目录、额外参数',
        icon: Icons.tune_outlined,
        tint: const Color(0xFF8A6FD0),
        onTap: () => _push(const EngineParamsPage()),
      ),

      // ── 帮助与关于 ────────────────────────────────────────
      _SettingItem(
        group: '帮助与关于',
        title: '使用帮助',
        subtitle: '七个最常见的问题',
        icon: Icons.help_outline,
        tint: const Color(0xFF4A7BD0),
        onTap: () => _push(const HelpPage()),
      ),
      _SettingItem(
        group: '帮助与关于',
        title: '诊断',
        subtitle: '首帧 / 可输入 / 网页可见 / 端口 / 桥错误',
        icon: Icons.monitor_heart_outlined,
        tint: const Color(0xFF3C9A82),
        onTap: () => _push(const DiagnosticsPage()),
      ),
      _SettingItem(
        group: '帮助与关于',
        title: '关于鲸盒',
        subtitle: '版本、签名指纹、桥方法',
        icon: Icons.info_outline,
        tint: const Color(0xFFC08A3E),
        trailing: 'v$kWhaleBoxVersion',
        onTap: () => _push(const AboutPage()),
      ),
    ];
  }

  // ─────────────────────────── 构建 ───────────────────────────

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final prefs = ref.watch(whalePrefsProvider);
    final rows = _rows(prefs);
    final query = _query.trim().toLowerCase();
    final matched = query.isEmpty
        ? const <_SettingItem>[]
        : rows
            .where((row) =>
                row.title.toLowerCase().contains(query) ||
                (row.subtitle ?? '').toLowerCase().contains(query) ||
                row.group.toLowerCase().contains(query))
            .toList(growable: false);

    return Scaffold(
      body: SafeArea(
        child: Column(
          children: <Widget>[
            _Header(
              onBack: () => Navigator.of(context).maybePop(),
            ),
            WhaleSearchField(
              controller: _search,
              focusNode: _searchFocus,
              onChanged: (value) => setState(() => _query = value),
            ),
            Expanded(
              child: GestureDetector(
                // 点空白处收键盘：滚动前先收，避免滑行输入抢走滚动。
                behavior: HitTestBehavior.translucent,
                onTap: () => FocusScope.of(context).unfocus(),
                child: WhaleFadeIn(
                child: ListView(
                  padding: const EdgeInsets.only(bottom: 40),
                  children: query.isEmpty
                      ? <Widget>[
                          const SizedBox(height: 12),
                          const Padding(
                            padding: EdgeInsets.symmetric(horizontal: 20),
                            child: AccountCard(),
                          ),
                          const SizedBox(height: 6),
                          _LoginRow(onPush: _push),
                          ..._groupedRows(theme, rows),
                        ]
                      : <Widget>[
                          WhaleGroupTitle(
                            '搜索结果',
                            topGap: 12,
                            trailing: '${matched.length} 项',
                          ),
                          if (matched.isEmpty)
                            WhaleCard(
                              children: <Widget>[
                                WhaleEmptyState(
                                  message: '没有匹配「${_query.trim()}」的设置项。\n'
                                      '试试点号或关键词，例如「通知」「字号」「主机」。',
                                ),
                              ],
                            )
                          else
                            _buildGroupCard(matched),
                        ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  List<Widget> _groupedRows(ThemeData theme, List<_SettingItem> rows) {
    final widgets = <Widget>[];
    String? lastGroup;
    final buffer = <_SettingItem>[];
    void flush() {
      if (buffer.isEmpty) return;
      widgets.add(_buildGroupCard(List<_SettingItem>.from(buffer)));
      buffer.clear();
    }

    for (final row in rows) {
      if (lastGroup != null && row.group != lastGroup) flush();
      lastGroup = row.group;
      buffer.add(row);
    }
    flush();
    return widgets;
  }

  Widget _buildGroupCard(List<_SettingItem> groupRows) {
    final group = groupRows.first.group;
    final pluginCount = ref.read(whalePrefsProvider)?.installedPlugins.length ?? 0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        WhaleGroupTitle(
          group,
          trailing: group == '能力' ? '已装 $pluginCount' : null,
        ),
        WhaleCard(
          children: <Widget>[
            for (final row in groupRows)
              WhaleRow(
                icon: row.icon,
                title: row.title,
                subtitle: row.subtitle,
                iconColor: row.tint,
                trailingText: row.trailing,
                showArrow: row.switchValue == null,
                switchValue: row.switchValue,
                onSwitchChanged: row.onSwitch,
                onTap: row.onTap,
              ),
          ],
        ),
      ],
    );
  }
}

/// 顶部：返回钮 + 大标题「设置」。
class _Header extends StatelessWidget {
  const _Header({required this.onBack});

  final VoidCallback onBack;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(6, 6, 20, 0),
      child: Row(
        children: <Widget>[
          IconButton(
            tooltip: '返回',
            onPressed: onBack,
            icon: Icon(
              Icons.arrow_back_outlined,
              color: theme.colorScheme.onSurface.withValues(alpha: 0.8),
            ),
          ),
          const SizedBox(width: 4),
          Text(
            '设置',
            style: theme.textTheme.headlineSmall?.copyWith(
              fontSize: 26,
              fontWeight: FontWeight.w600,
              letterSpacing: 3,
            ),
          ),
        ],
      ),
    );
  }
}

/// 账号卡下面那两个登录入口：网页登录 / API Key。
class _LoginRow extends StatelessWidget {
  const _LoginRow({required this.onPush});

  final void Function(Widget page) onPush;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 10, 20, 0),
      child: Row(
        children: <Widget>[
          Expanded(
            child: OutlinedButton.icon(
              onPressed: () => onPush(const WebLoginPage()),
              icon: const Icon(Icons.login_outlined, size: 17),
              label: const Text('网页登录'),
              style: OutlinedButton.styleFrom(
                minimumSize: const Size.fromHeight(42),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
              ),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: OutlinedButton.icon(
              onPressed: () => onPush(const ApiKeyPage()),
              icon: const Icon(Icons.key_outlined, size: 17),
              label: const Text('API Key'),
              style: OutlinedButton.styleFrom(
                minimumSize: const Size.fromHeight(42),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 网页登录：把 WebView 导航到 dsh 的登录入口，cookie 落在 WebView 里。
class WebLoginPage extends ConsumerWidget {
  const WebLoginPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final prefs = ref.watch(whalePrefsProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('网页登录')),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 32),
        children: <Widget>[
          const WhalePageTitle(
            title: '网页登录',
            subtitle: '在 App 内的网页里完成 DeepSeek 授权。完成后 cookie 留在 WebView，之后冷启动免 token。',
          ),
          WhaleCard(
            dividers: false,
            children: <Widget>[
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    SelectableText(
                      '${prefs?.origin ?? 'http://127.0.0.1:3080'}/?login=1',
                      style: theme.textTheme.bodySmall?.copyWith(
                        fontFamily: 'monospace',
                        fontSize: 12,
                        color: theme.colorScheme.onSurface.withValues(alpha: 0.5),
                      ),
                    ),
                    const SizedBox(height: 12),
                    WhalePrimaryButton(
                      label: '打开网页登录',
                      onPressed: () async {
                        final origin = prefs?.origin ?? 'http://127.0.0.1:3080';
                        await ref
                            .read(webSessionProvider)
                            .loadExternal('$origin/?login=1');
                        if (!context.mounted) return;
                        Navigator.of(context).popUntil((route) => route.isFirst);
                        ScaffoldMessenger.maybeOf(context)
                          ?..hideCurrentSnackBar()
                          ..showSnackBar(
                            const SnackBar(content: Text('在网页里完成登录，回来就是登录态')),
                          );
                      },
                    ),
                  ],
                ),
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 14, 24, 0),
            child: Text(
              '登录只需要做一次。之后哪怕换了 Wi-Fi、重启了手机，只要服务地址没变，'
              '鲸盒都会用这张 cookie 直接进，不会让你再粘一次 token。',
              style: theme.textTheme.bodySmall?.copyWith(
                fontSize: 12,
                height: 1.6,
                color: theme.colorScheme.onSurface.withValues(alpha: 0.45),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
