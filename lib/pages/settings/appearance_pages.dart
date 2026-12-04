import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/capabilities.dart';
import '../../core/connection_probe.dart';
import '../../core/whale_prefs.dart';
import '../../native/native_services.dart';
import '../../pages/permissions/permissions_page.dart';
import '../../theme/whale_theme.dart';
import '../../web/web_session_provider.dart';
import '../../widgets/settings_widgets.dart';

/// 通用单选页：主题 / 语言 / 性能 / 回复风格之类都用它。
///
/// 只做一件事：把「当前值」与「可选项」摆出来，点一下立刻保存。
class SimpleChoicePage<T> extends StatelessWidget {
  const SimpleChoicePage({
    super.key,
    required this.title,
    required this.subtitle,
    required this.options,
    required this.selected,
    required this.onPick,
    this.footer,
    this.icon = Icons.radio_button_checked_outlined,
  });

  final String title;
  final String subtitle;
  final List<(T value, String label, String? note)> options;
  final T selected;
  final ValueChanged<T> onPick;
  final String? footer;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(title)),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 32),
        children: <Widget>[
          WhalePageTitle(title: title, subtitle: subtitle),
          WhaleCard(
            children: <Widget>[
              for (final option in options)
                WhaleRow(
                  icon: option.$1 == selected ? Icons.check_circle_outline : icon,
                  title: option.$2,
                  subtitle: option.$3,
                  showArrow: false,
                  trailingText: option.$1 == selected ? '当前' : null,
                  onTap: () {
                    onPick(option.$1);
                    Navigator.of(context).pop();
                  },
                ),
            ],
          ),
          if (footer != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 14, 24, 0),
              child: Text(
                footer!,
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

/// 「外观」二级页：主题 / 对话字号 / 完成后收起过程。
class AppearancePage extends ConsumerStatefulWidget {
  const AppearancePage({super.key});

  @override
  ConsumerState<AppearancePage> createState() => _AppearancePageState();
}

class _AppearancePageState extends ConsumerState<AppearancePage> {
  @override
  Widget build(BuildContext context) {
    final prefs = ref.watch(whalePrefsProvider);
    final themeMode = ref.watch(themeModeProvider);
    final theme = Theme.of(context);

    return Scaffold(
      appBar: AppBar(title: const Text('外观')),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 32),
        children: <Widget>[
          const WhalePageTitle(
            title: '外观',
            subtitle: '鲸盒的深海蓝与线性图标是固定的；这里只调明暗、字号和过程展示。',
          ),
          WhaleCard(
            children: <Widget>[
              WhaleRow(
                icon: Icons.contrast_outlined,
                title: '主题',
                subtitle: '深色模式的底色比浅色更暗，卡片浮起更明显',
                trailingText: switch (themeMode) {
                  ThemeMode.system => '跟随系统',
                  ThemeMode.light => '浅色',
                  ThemeMode.dark => '深色',
                },
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => _ThemeChoicePage(initial: themeMode),
                  ),
                ),
              ),
              WhaleRow(
                icon: Icons.format_size_outlined,
                title: '对话字号',
                subtitle: '原生对话页与网页字号分开调',
                trailingText: '${prefs?.chatFontSize ?? 100}%',
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(builder: (_) => const ChatFontSizePage()),
                ),
              ),
              WhaleRow(
                icon: Icons.unfold_less_outlined,
                title: '完成后收起过程',
                subtitle: '把工具调用过程折成一行摘要，只留结果',
                showArrow: false,
                switchValue: prefs?.collapseProcess ?? true,
                onSwitchChanged: (value) {
                  ref.read(whalePrefsProvider)?.collapseProcess = value;
                  setState(() {});
                },
              ),
            ],
          ),
          const WhaleGroupTitle('预览'),
          WhaleCard(
            dividers: false,
            children: <Widget>[
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
                child: Text(
                  '鲸盒会把网页装进来，这一块只演示原生页的字号与卡片：'
                  '圆角 20、组内细分隔线、线性图标、180ms 淡入。',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontSize: 14 * ((prefs?.chatFontSize ?? 100) / 100).clamp(0.85, 1.5),
                    height: 1.65,
                    color: theme.colorScheme.onSurface.withValues(alpha: 0.72),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _ThemeChoicePage extends ConsumerWidget {
  const _ThemeChoicePage({required this.initial});

  final ThemeMode initial;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final current = ref.watch(themeModeProvider);
    return SimpleChoicePage<ThemeMode>(
      title: '主题',
      subtitle: '深色模式不是简单反色：底色更暗，卡片往上浮。',
      icon: Icons.palette_outlined,
      selected: current,
      options: const <(ThemeMode, String, String?)>[
        (ThemeMode.system, '跟随系统', '系统切换深色时自动跟'),
        (ThemeMode.light, '浅色', '白底卡片，适合白天'),
        (ThemeMode.dark, '深色', '深海蓝底，夜里不刺眼'),
      ],
      onPick: (mode) => ref.read(themeModeProvider.notifier).select(mode),
    );
  }
}

/// 「对话字号」二级页。
class ChatFontSizePage extends ConsumerStatefulWidget {
  const ChatFontSizePage({super.key});

  @override
  ConsumerState<ChatFontSizePage> createState() => _ChatFontSizePageState();
}

class _ChatFontSizePageState extends ConsumerState<ChatFontSizePage> {
  late double _value;

  @override
  void initState() {
    super.initState();
    _value = (ref.read(whalePrefsProvider)?.chatFontSize ?? 100).toDouble();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('对话字号')),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 32),
        children: <Widget>[
          const WhalePageTitle(
            title: '对话字号',
            subtitle: '只影响原生页（酒馆对话、设置）。网页里的字号在网页自己的设置里。',
          ),
          WhaleCard(
            dividers: false,
            children: <Widget>[
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      '${_value.round()}%',
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    Slider(
                      value: _value,
                      min: 85,
                      max: 150,
                      divisions: 13,
                      label: '${_value.round()}%',
                      onChanged: (value) => setState(() => _value = value),
                      onChangeEnd: (value) {
                        ref.read(whalePrefsProvider)?.chatFontSize = value.round();
                      },
                    ),
                    const SizedBox(height: 8),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: theme.colorScheme.surfaceContainerHighest
                            .withValues(alpha: 0.35),
                        borderRadius: BorderRadius.circular(16),
                      ),
                      child: Text(
                        '鲸鱼在深海里不需要很亮的灯。\n'
                        '字号大一点，读长回复会舒服很多。',
                        style: theme.textTheme.bodyMedium?.copyWith(
                          fontSize: 15 * (_value / 100),
                          height: 1.7,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// 「语言」二级页。
class LanguagePage extends ConsumerWidget {
  const LanguagePage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final prefs = ref.watch(whalePrefsProvider);
    final current = prefs?.locale ?? 'zh';
    return SimpleChoicePage<String>(
      title: '语言',
      subtitle: '鲸盒的原生页文案跟随这里；网页文案由 dsh 自己决定。',
      icon: Icons.translate_outlined,
      selected: current,
      options: const <(String, String, String?)>[
        ('zh', '简体中文', '默认。内置简体字体子集，不会出现日文字形'),
        ('en', 'English', '原生页英文文案'),
        ('system', '跟随系统', '系统是中文就用中文'),
      ],
      onPick: (value) => prefs?.locale = value,
      footer: '切换语言不会重载网页，也不会丢掉会话。',
    );
  }
}

/// 「启动时进入」半屏选择器。
Future<void> showStartupTargetSheet(BuildContext context, WidgetRef ref) async {
  final prefs = ref.read(whalePrefsProvider);
  final current = prefs?.startupTarget ?? 'work';
  final picked = await showModalBottomSheet<String>(
    context: context,
    showDragHandle: true,
    builder: (sheetContext) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(
                '启动时进入',
                style: Theme.of(sheetContext).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
              ),
            ),
          ),
          for (final entry in const <(String, String, String, IconData)>[
            ('work', '工作', '冷启动直接进网页会话', Icons.space_dashboard_outlined),
            ('tavern', '酒馆', '冷启动直接进角色卡列表', Icons.local_bar_outlined),
          ])
            ListTile(
              leading: Icon(entry.$4, color: WhalePalette.accent),
              title: Text(entry.$2),
              subtitle: Text(entry.$3),
              trailing: current == entry.$1
                  ? const Icon(Icons.check_outlined, size: 20)
                  : null,
              onTap: () => Navigator.of(sheetContext).pop(entry.$1),
            ),
          const SizedBox(height: 8),
        ],
      ),
    ),
  );
  if (picked == null) return;
  prefs?.startupTarget = picked;
  if (context.mounted) {
    ScaffoldMessenger.maybeOf(context)
      ?..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(content: Text('下次冷启动进入${picked == 'tavern' ? '酒馆' : '工作'}')),
      );
  }
}

/// 「通知」二级页。
class NotifyPage extends ConsumerStatefulWidget {
  const NotifyPage({super.key});

  @override
  ConsumerState<NotifyPage> createState() => _NotifyPageState();
}

class _NotifyPageState extends ConsumerState<NotifyPage> {
  bool _sending = false;
  String? _result;
  bool _ok = false;

  Future<void> _sendTest() async {
    setState(() {
      _sending = true;
      _result = null;
    });
    try {
      await NativeServices.instance.notify(<String, dynamic>{
        'title': '鲸盒',
        'body': '这是一条测试通知。看到它就说明通知链路是通的。',
      });
      if (!mounted) return;
      setState(() {
        _ok = true;
        _result = '已发送，去通知栏看看';
      });
      // 刚授权/刚发完，这一行要跟着变；否则会一直显示「未允许」，
      // 用户会以为权限没生效（实测就是这个观感）。
      ref.invalidate(capabilityStatusProvider(WhaleCapability.notifications));
    } on BridgeException catch (error) {
      if (!mounted) return;
      setState(() {
        _ok = false;
        _result = '发送失败：${error.message}';
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _ok = false;
        _result = '发送失败：$error';
      });
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final prefs = ref.watch(whalePrefsProvider);
    final theme = Theme.of(context);
    final capability = ref.watch(capabilityStatusProvider(WhaleCapability.notifications));

    return Scaffold(
      appBar: AppBar(title: const Text('通知')),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 32),
        children: <Widget>[
          const WhalePageTitle(
            title: '通知',
            subtitle: '网页里的提醒推到系统通知栏。关掉后桥的 notify 直接返回失败，不会再弹窗。',
          ),
          WhaleCard(
            children: <Widget>[
              WhaleRow(
                icon: Icons.notifications_outlined,
                title: '允许通知',
                subtitle: '关掉只是鲸盒不发；系统权限还在',
                showArrow: false,
                switchValue: prefs?.notifyEnabled ?? true,
                onSwitchChanged: (value) {
                  prefs?.notifyEnabled = value;
                  setState(() {});
                },
              ),
              WhaleRow(
                icon: Icons.verified_outlined,
                title: '系统通知权限',
                subtitle: capability.value?.detail ?? '读取中…',
                trailingText: (capability.value?.granted ?? false) ? '已允许' : '未允许',
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(builder: (_) => const PermissionsPage()),
                ),
              ),
            ],
          ),
          const WhaleGroupTitle('测试'),
          WhaleCard(
            dividers: false,
            children: <Widget>[
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      _result ?? '发一条测试通知，确认通道与权限都通。',
                      style: theme.textTheme.bodySmall?.copyWith(
                        fontSize: 12.5,
                        height: 1.5,
                        color: _result == null
                            ? theme.colorScheme.onSurface.withValues(alpha: 0.55)
                            : (_ok ? const Color(0xFF3C9A82) : theme.colorScheme.error),
                      ),
                    ),
                    const SizedBox(height: 12),
                    OutlinedButton.icon(
                      onPressed: _sending ? null : _sendTest,
                      icon: const Icon(Icons.send_outlined, size: 18),
                      label: const Text('发一条测试通知'),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// 权限页作为一个可推入的子页。
///
/// 完整权限页自带 AppBar 与返回，这里只是给它一个稳定的类名，
/// 免得每个调用点都记一遍 `PermissionsPage` 的构造。
class PermissionsPageBody extends StatelessWidget {
  const PermissionsPageBody({super.key});

  @override
  Widget build(BuildContext context) => const PermissionsPage();
}

/// 「语音」二级页。
class VoicePage extends ConsumerStatefulWidget {
  const VoicePage({super.key});

  @override
  ConsumerState<VoicePage> createState() => _VoicePageState();
}

class _VoicePageState extends ConsumerState<VoicePage> {
  late double _rate;

  @override
  void initState() {
    super.initState();
    _rate = (ref.read(whalePrefsProvider)?.voiceRate ?? 100).toDouble();
  }

  @override
  Widget build(BuildContext context) {
    final prefs = ref.watch(whalePrefsProvider);
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('语音')),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 32),
        children: <Widget>[
          const WhalePageTitle(
            title: '语音',
            subtitle: '朗读由系统 TTS 完成。鲸盒只负责开关与语速，不进合成引擎。',
          ),
          WhaleCard(
            children: <Widget>[
              WhaleRow(
                icon: Icons.record_voice_over_outlined,
                title: '朗读回复',
                subtitle: '长按回复也能临时读一次',
                showArrow: false,
                switchValue: prefs?.voiceEnabled ?? false,
                onSwitchChanged: (value) {
                  prefs?.voiceEnabled = value;
                  setState(() {});
                },
              ),
              WhaleRow(
                icon: Icons.mic_none_outlined,
                title: '语音输入权限',
                subtitle: '网页里的语音输入需要麦克风权限',
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(builder: (_) => const PermissionsPageBody()),
                ),
              ),
            ],
          ),
          const WhaleGroupTitle('语速'),
          WhaleCard(
            dividers: false,
            children: <Widget>[
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      '${_rate.round()}%',
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    Slider(
                      value: _rate,
                      min: 60,
                      max: 180,
                      divisions: 12,
                      label: '${_rate.round()}%',
                      onChanged: (value) => setState(() => _rate = value),
                      onChangeEnd: (value) {
                        prefs?.voiceRate = value.round();
                      },
                    ),
                    Text(
                      '系统没装中文 TTS 时，这里能调但读不出来——那种情况请到系统设置装一个语音包。',
                      style: theme.textTheme.bodySmall?.copyWith(
                        fontSize: 12,
                        height: 1.5,
                        color: theme.colorScheme.onSurface.withValues(alpha: 0.45),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// 「性能」二级页。
class PerformancePage extends ConsumerStatefulWidget {
  const PerformancePage({super.key});

  @override
  ConsumerState<PerformancePage> createState() => _PerformancePageState();
}

class _PerformancePageState extends ConsumerState<PerformancePage> {
  @override
  Widget build(BuildContext context) {
    final prefs = ref.watch(whalePrefsProvider);
    final session = ref.watch(webSessionProvider);
    final clock = ref.watch(bootClockProvider);
    final current = prefs?.performance ?? 'balanced';
    final theme = Theme.of(context);

    return Scaffold(
      appBar: AppBar(title: const Text('性能')),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 32),
        children: <Widget>[
          const WhalePageTitle(
            title: '性能',
            subtitle: '三档只影响原生侧：是否预加载网页、是否保留骨架动画、缓存大小。',
          ),
          WhaleCard(
            children: <Widget>[
              for (final entry in const <(String, String, String, IconData)>[
                ('fast', '优先快', '骨架最短、网页立即加载', Icons.bolt_outlined),
                ('balanced', '均衡', '默认。首帧与网页加载都不拖', Icons.balance_outlined),
                ('saver', '省电', '网页加载晚一拍，后台更省', Icons.battery_saver_outlined),
              ])
                WhaleRow(
                  icon: entry.$4,
                  title: entry.$2,
                  subtitle: entry.$3,
                  showArrow: false,
                  trailingText: current == entry.$1 ? '当前' : null,
                  onTap: () {
                    prefs?.performance = entry.$1;
                    setState(() {});
                  },
                ),
            ],
          ),
          const WhaleGroupTitle('缓存'),
          WhaleCard(
            children: <Widget>[
              WhaleRow(
                icon: Icons.cleaning_services_outlined,
                title: '清空网页缓存',
                subtitle: '不影响登录态与设置',
                iconColor: WhalePalette.danger,
                onTap: () async {
                  await session.clearCache();
                  if (!mounted) return;
                  ScaffoldMessenger.maybeOf(context)
                    ?..hideCurrentSnackBar()
                    ..showSnackBar(const SnackBar(content: Text('网页缓存已清空')));
                },
              ),
              WhaleRow(
                icon: Icons.memory_outlined,
                title: '网页状态',
                subtitle: 'WebView 由系统管理，这里只作观察',
                trailingText: session.pageReady ? '正常' : '未加载',
                showArrow: false,
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 14, 24, 0),
            child: Text(
              '冷启动 首帧 ${clock.firstFrameMs ?? '-'}ms · '
              '可输入 ${clock.inputReadyMs ?? '-'}ms · '
              '网页可见 ${clock.webVisibleMs ?? '-'}ms',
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

/// 「后台运行」二级页。
class BackgroundPage extends ConsumerStatefulWidget {
  const BackgroundPage({super.key});

  @override
  ConsumerState<BackgroundPage> createState() => _BackgroundPageState();
}

class _BackgroundPageState extends ConsumerState<BackgroundPage> {
  @override
  Widget build(BuildContext context) {
    final prefs = ref.watch(whalePrefsProvider);
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('后台运行')),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 32),
        children: <Widget>[
          const WhalePageTitle(
            title: '后台运行',
            subtitle: '退到后台后是否保留 WebView 与连接。关掉更省电，但回来要重连。',
          ),
          WhaleCard(
            children: <Widget>[
              WhaleRow(
                icon: Icons.nightlight_outlined,
                title: '后台保留连接',
                subtitle: '关掉后回前台会重新加载网页（会话还在，但要等）',
                showArrow: false,
                switchValue: prefs?.backgroundRun ?? true,
                onSwitchChanged: (value) {
                  prefs?.backgroundRun = value;
                  setState(() {});
                },
              ),
              WhaleRow(
                icon: Icons.battery_alert_outlined,
                title: '电池优化白名单',
                subtitle: '系统把鲸盒冻结时，后台连接会被掐断',
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(builder: (_) => const PermissionsPageBody()),
                ),
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 14, 24, 0),
            child: Text(
              '部分 ROM 会在锁屏后强杀后台应用。这不是鲸盒能绕过的，只能把鲸盒加进系统的电池白名单。',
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

/// 「隐私与分享」二级页。
class PrivacyPage extends ConsumerStatefulWidget {
  const PrivacyPage({super.key});

  @override
  ConsumerState<PrivacyPage> createState() => _PrivacyPageState();
}

class _PrivacyPageState extends ConsumerState<PrivacyPage> {
  @override
  Widget build(BuildContext context) {
    final prefs = ref.watch(whalePrefsProvider);
    final session = ref.watch(webSessionProvider);
    final theme = Theme.of(context);

    return Scaffold(
      appBar: AppBar(title: const Text('隐私与分享')),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 32),
        children: <Widget>[
          const WhalePageTitle(
            title: '隐私与分享',
            subtitle: '鲸盒不收集任何数据。这里控制「导出诊断包」里放不放会话内容。',
          ),
          WhaleCard(
            children: <Widget>[
              WhaleRow(
                icon: Icons.description_outlined,
                title: '诊断包包含会话片段',
                subtitle: '关闭时只导出时间、版本、错误码（默认关闭）',
                showArrow: false,
                switchValue: prefs?.shareDiagnostics ?? false,
                onSwitchChanged: (value) {
                  prefs?.shareDiagnostics = value;
                  setState(() {});
                },
              ),
              WhaleRow(
                icon: Icons.cleaning_services_outlined,
                title: '清空网页缓存与本地存储',
                subtitle: '会退出网页登录，需要重新认证一次',
                iconColor: WhalePalette.danger,
                onTap: () async {
                  final ok = await _confirm(
                    context,
                    title: '清空网页缓存？',
                    body: '网页的 cookie 与本地存储会一起清掉，下次要重新登录。',
                  );
                  if (!ok) return;
                  await session.clearCache();
                  if (!context.mounted) return;
                  ScaffoldMessenger.maybeOf(context)
                    ?..hideCurrentSnackBar()
                    ..showSnackBar(const SnackBar(content: Text('已清空网页缓存')));
                },
              ),
              WhaleRow(
                icon: Icons.restart_alt_outlined,
                title: '重置全部本地设置',
                subtitle: '偏好、主机列表、引导状态全部归零（不删角色卡）',
                iconColor: WhalePalette.danger,
                onTap: () async {
                  final ok = await _confirm(
                    context,
                    title: '重置全部设置？',
                    body: '这会把鲸盒恢复到刚装好的状态，下次启动要重新走引导。',
                  );
                  if (!ok) return;
                  await prefs?.clear();
                  if (!context.mounted) return;
                  ScaffoldMessenger.maybeOf(context)
                    ?..hideCurrentSnackBar()
                    ..showSnackBar(const SnackBar(content: Text('已重置，重启后生效')));
                },
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 14, 24, 0),
            child: Text(
              '角色卡与对话历史存在 App 私有目录，卸载才会删除；重置设置不动它们。',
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

  Future<bool> _confirm(
    BuildContext context, {
    required String title,
    required String body,
  }) async {
    final result = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(title),
        content: Text(body),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('确定'),
          ),
        ],
      ),
    );
    return result ?? false;
  }
}

/// 本机引擎页要用到的探测结果（放在这里避免和主机页循环引用）。
class ProbeStatus {
  const ProbeStatus(this.ok, this.message);

  final bool ok;
  final String message;
}

Future<ProbeStatus> probeLocal(String url) async {
  final result = await probeConnection(url);
  return ProbeStatus(result.ok, result.message);
}
