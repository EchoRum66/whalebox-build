import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/app_info.dart';
import '../../core/connection_probe.dart';
import '../../core/engine_version.dart';
import '../../core/whale_prefs.dart';
import '../../theme/whale_theme.dart';
import '../../web/web_session_provider.dart';
import '../../widgets/settings_widgets.dart';

/// 「主机 → 本机引擎」二级页。
///
/// 说清一件容易被误解的事：鲸盒**不内置** Linux 运行时，本机引擎指的是
/// 这台手机上（或通过 adb reverse 从开发机）已经在跑的 dsh web。
class LocalEnginePage extends ConsumerStatefulWidget {
  const LocalEnginePage({super.key});

  @override
  ConsumerState<LocalEnginePage> createState() => _LocalEnginePageState();
}

class _LocalEnginePageState extends ConsumerState<LocalEnginePage> {
  final TextEditingController _port = TextEditingController();
  bool _probing = false;
  String? _probeText;
  bool _probeOk = false;

  @override
  void initState() {
    super.initState();
    _port.text = '${ref.read(whalePrefsProvider)?.serverPort ?? 3080}';
    // 本页打开时读一次引擎版本（命中 30s 缓存就不重复请求）。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(ref.read(engineVersionProvider).refreshIfStale());
    });
  }

  @override
  void dispose() {
    _port.dispose();
    super.dispose();
  }

  Future<void> _probe() async {
    setState(() {
      _probing = true;
      _probeText = null;
    });
    final prefs = ref.read(whalePrefsProvider);
    final url = prefs?.origin ?? 'http://127.0.0.1:3080';
    final result = await probeConnection(url);
    if (!mounted) return;
    setState(() {
      _probing = false;
      _probeOk = result.ok;
      _probeText = result.message;
    });
  }

  Future<void> _applyPort() async {
    final prefs = ref.read(whalePrefsProvider);
    final port = int.tryParse(_port.text.trim());
    if (prefs == null || port == null || port < 1 || port > 65535) {
      _toast('端口必须是 1–65535');
      return;
    }
    prefs.serverPort = port;
    await ref.read(webSessionProvider).goHome();
    if (!mounted) return;
    _toast('已保存并重连 $port');
  }

  void _toast(String message) {
    ScaffoldMessenger.maybeOf(context)
      ?..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final prefs = ref.watch(whalePrefsProvider);
    final session = ref.watch(webSessionProvider);
    final engine = ref.read(engineVersionProvider);
    final theme = Theme.of(context);
    final online = session.pageReady && !session.failed;

    return Scaffold(
      appBar: AppBar(title: const Text('本机引擎')),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 32),
        children: <Widget>[
          const WhalePageTitle(
            title: '本机引擎',
            subtitle: '鲸盒不内置 Linux 运行时。这里指的是本机 127.0.0.1 上已经在跑的 dsh web。',
          ),
          ListenableBuilder(
            listenable: engine,
            builder: (context, _) => WhaleCard(
              children: <Widget>[
                WhaleRow(
                  icon: Icons.info_outline,
                  title: '引擎版本',
                  subtitle: engine.known
                      ? '读自 /api/version（同源 cookie）'
                      : (engine.reason ?? '尚未读取'),
                  trailingText: engine.label,
                  iconColor:
                      engine.known ? const Color(0xFF3C9A82) : WhalePalette.warning,
                  onTap: engine.checking
                      ? null
                      : () => unawaited(engine.refresh(force: true)),
                ),
                WhaleRow(
                  icon: Icons.dns_outlined,
                  title: prefs?.origin ?? 'http://127.0.0.1:3080',
                  subtitle: online
                      ? '运行中 · 网页已加载'
                      : (session.failed ? '未响应' : '连接中'),
                  trailingText: _probing ? '测试中' : null,
                  iconColor: online ? const Color(0xFF3C9A82) : WhalePalette.warning,
                  onTap: _probing ? null : _probe,
                ),
                WhaleRow(
                  icon: Icons.settings_ethernet_outlined,
                  title: '端口',
                  subtitle: '改完会立刻回到首页重连',
                  trailingText: '${prefs?.serverPort ?? 3080}',
                  onTap: () async {
                    final result = await showDialog<bool>(
                      context: context,
                      builder: (dialogContext) => AlertDialog(
                        title: const Text('dsh web 端口'),
                        content: TextField(
                          controller: _port,
                          keyboardType: TextInputType.number,
                          decoration: const InputDecoration(
                            helperText: '默认 3080',
                          ),
                        ),
                        actions: <Widget>[
                          TextButton(
                            onPressed: () => Navigator.of(dialogContext).pop(false),
                            child: const Text('取消'),
                          ),
                          FilledButton(
                            onPressed: () => Navigator.of(dialogContext).pop(true),
                            child: const Text('保存'),
                          ),
                        ],
                      ),
                    );
                    if (result == true) await _applyPort();
                  },
                ),
                WhaleRow(
                  icon: Icons.refresh_outlined,
                  title: '重新加载网页',
                  subtitle: '会话不丢，只是重新拉一次页面',
                  onTap: () => session.reload(),
                ),
              ],
            ),
          ),
          if (_probeText != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 12, 24, 0),
              child: Text(
                _probeText!,
                style: theme.textTheme.bodySmall?.copyWith(
                  fontSize: 12.5,
                  height: 1.55,
                  color: _probeOk ? const Color(0xFF3C9A82) : theme.colorScheme.error,
                ),
              ),
            ),
          const WhaleGroupTitle('怎么让本机引擎跑起来'),
          WhaleCard(
            dividers: false,
            children: <Widget>[
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      '电脑上：在 dsh 里执行 `dsh web`，把它打印的那条地址打开一次。\n'
                      '开发机连真机：adb reverse tcp:3080 tcp:3080，然后直接进鲸盒。\n'
                      '手机本地：把 dsh 装进 Termux 并保持它在后台运行。',
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontSize: 13.5,
                        height: 1.7,
                        color: theme.colorScheme.onSurface.withValues(alpha: 0.7),
                      ),
                    ),
                    const SizedBox(height: 10),
                    Text(
                      '鲸盒不内置 arm64 rootfs：包体小一半，也不会在后台常驻一个 Linux。',
                      style: theme.textTheme.bodySmall?.copyWith(
                        fontSize: 12,
                        height: 1.6,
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

/// 「主机 → 引擎参数」二级页。
class EngineParamsPage extends ConsumerStatefulWidget {
  const EngineParamsPage({super.key});

  @override
  ConsumerState<EngineParamsPage> createState() => _EngineParamsPageState();
}

class _EngineParamsPageState extends ConsumerState<EngineParamsPage> {
  late final TextEditingController _command;
  late final TextEditingController _workdir;
  late final TextEditingController _args;

  @override
  void initState() {
    super.initState();
    final prefs = ref.read(whalePrefsProvider);
    _command = TextEditingController(text: prefs?.engineCommand ?? 'dsh web');
    _workdir = TextEditingController(text: prefs?.engineWorkdir ?? '');
    _args = TextEditingController(text: prefs?.engineArgs ?? '');
  }

  @override
  void dispose() {
    _command.dispose();
    _workdir.dispose();
    _args.dispose();
    super.dispose();
  }

  void _save() {
    final prefs = ref.read(whalePrefsProvider);
    prefs?.engineCommand = _command.text.trim();
    prefs?.engineWorkdir = _workdir.text.trim();
    prefs?.engineArgs = _args.text.trim();
    ScaffoldMessenger.maybeOf(context)
      ?..hideCurrentSnackBar()
      ..showSnackBar(const SnackBar(content: Text('引擎参数已保存')));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('引擎参数')),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 32),
        children: <Widget>[
          const WhalePageTitle(
            title: '引擎参数',
            subtitle: '这些参数只在你用 SSH 让远端托管 dsh 时才会被用到；本机直连不需要填。',
          ),
          WhaleCard(
            dividers: false,
            children: <Widget>[
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
                child: Column(
                  children: <Widget>[
                    TextField(
                      controller: _command,
                      autocorrect: false,
                      decoration: const InputDecoration(
                        labelText: '启动命令',
                        hintText: 'dsh web',
                      ),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: _workdir,
                      autocorrect: false,
                      decoration: const InputDecoration(
                        labelText: '工作目录（可选）',
                        hintText: '~/code',
                      ),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: _args,
                      autocorrect: false,
                      decoration: const InputDecoration(
                        labelText: '额外参数（空格分隔）',
                        hintText: '--port 3080',
                      ),
                    ),
                    const SizedBox(height: 14),
                    Row(
                      children: <Widget>[
                        Expanded(
                          child: Text(
                            '保存后，下次连接 SSH 主机时按这套参数托管启动。',
                            style: theme.textTheme.bodySmall?.copyWith(
                              fontSize: 12,
                              height: 1.5,
                              color: theme.colorScheme.onSurface.withValues(alpha: 0.45),
                            ),
                          ),
                        ),
                        FilledButton(onPressed: _save, child: const Text('保存')),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
          const WhaleGroupTitle('npm 安装提示'),
          WhaleCard(
            dividers: false,
            children: <Widget>[
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    SelectableText(
                      'npm i -g @deepseek-ai/dsh\ndsh web --port 3080',
                      style: theme.textTheme.bodySmall?.copyWith(
                        fontFamily: 'monospace',
                        fontSize: 12.5,
                        height: 1.7,
                        color: WhalePalette.accent,
                      ),
                    ),
                    const SizedBox(height: 10),
                    Text(
                      '远端没有 Node 时，先在那边装 Node 20+。装好后 `dsh web` 会打印一条带 token 的地址，'
                      '在鲸盒里打开一次，cookie 就记住了。',
                      style: theme.textTheme.bodySmall?.copyWith(
                        fontSize: 12,
                        height: 1.6,
                        color: theme.colorScheme.onSurface.withValues(alpha: 0.5),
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

/// 「帮助与关于 → 使用帮助」二级页。
class HelpPage extends StatelessWidget {
  const HelpPage({super.key});

  static const List<(String, String)> _items = <(String, String)>[
    ('网页一直白屏 / 转圈', '先确认 dsh web 在跑：主机 → 本机引擎 → 点一下地址做探测。'
        '开发机连真机时还需要 adb reverse tcp:3080 tcp:3080。'),
    ('相机点不动、附件发不出去', '系统权限 → 相机/相册。Android 13+ 的相册权限叫「照片和视频」，'
        '拒绝过两次之后系统不再弹窗，只能去系统设置里打开。'),
    ('通知不来', '通用 → 通知 → 发一条测试通知。发不出去就是系统权限没给。'),
    ('无障碍列表里没有鲸盒', '它叫「鲸盒手机操控」，在系统设置 → 无障碍 → 已下载的应用里。'
        '部分 ROM 需要先打开「无障碍快捷方式」。'),
    ('连不上远程主机', '局域网直连要求手机与电脑在同一网段；SSH 主机看端口与凭据；'
        'DSH Remote 需要电脑端显示配对码。'),
    ('酒馆回复乱码或报 402', '后者是余额不足，去 DeepSeek 平台充值；前者检查模型选择是否 deepseek 系列。'),
    ('怎么彻底卸载', '卸载应用会带走角色卡与对话历史。想保留就先在酒馆里导出 JSON 卡与 Markdown。'),
  ];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('使用帮助')),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 32),
        children: <Widget>[
          const WhalePageTitle(
            title: '使用帮助',
            subtitle: '按最常见的七个问题写。没覆盖到的，诊断页里能导出日志。',
          ),
          for (var i = 0; i < _items.length; i++)
            Padding(
              padding: EdgeInsets.only(bottom: 10, left: 20, right: 20),
              child: Theme(
                data: theme.copyWith(dividerColor: Colors.transparent),
                child: ExpansionTile(
                  tilePadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
                  childrenPadding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
                  collapsedShape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(20),
                    side: BorderSide(
                      color: theme.colorScheme.onSurface.withValues(alpha: 0.06),
                    ),
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(20),
                    side: BorderSide(color: WhalePalette.accent.withValues(alpha: 0.3)),
                  ),
                  backgroundColor: theme.colorScheme.surface,
                  collapsedBackgroundColor: theme.colorScheme.surface,
                  title: Text(
                    _items[i].$1,
                    style: theme.textTheme.bodyLarge?.copyWith(
                      fontSize: 15,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  children: <Widget>[
                    Align(
                      alignment: Alignment.centerLeft,
                      child: Text(
                        _items[i].$2,
                        style: theme.textTheme.bodySmall?.copyWith(
                          fontSize: 13,
                          height: 1.7,
                          color: theme.colorScheme.onSurface.withValues(alpha: 0.66),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 8, 24, 0),
            child: Text(
              '鲸盒是 dsh web 的外壳，不代替它。网页里的功能问题最终要看 dsh 自己的日志。',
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

/// 「帮助与关于 → 诊断」二级页：五个关键数字 + 导出诊断包。
class DiagnosticsPage extends ConsumerStatefulWidget {
  const DiagnosticsPage({super.key});

  @override
  ConsumerState<DiagnosticsPage> createState() => _DiagnosticsPageState();
}

class _DiagnosticsPageState extends ConsumerState<DiagnosticsPage> {
  bool _exporting = false;
  String? _exportPath;

  @override
  void initState() {
    super.initState();
    // 诊断页打开时读一次引擎版本：失败原因会写进下面的指标与诊断包。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(ref.read(engineVersionProvider).refreshIfStale());
    });
  }

  Future<void> _export() async {
    setState(() => _exporting = true);
    final prefs = ref.read(whalePrefsProvider);
    final session = ref.read(webSessionProvider);
    final engine = ref.read(engineVersionProvider);
    final clock = ref.read(bootClockProvider);
    final payload = <String, dynamic>{
      'app': 'whalebox',
      'version': kWhaleBoxVersion,
      'package': kWhaleBoxPackage,
      'exportedAt': DateTime.now().toIso8601String(),
      'boot': <String, dynamic>{
        'firstFrameMs': clock.firstFrameMs,
        'inputReadyMs': clock.inputReadyMs,
        'webVisibleMs': clock.webVisibleMs,
        'marks': clock.marks,
      },
      'web': <String, dynamic>{
        'port': prefs?.serverPort,
        'pageReady': session.pageReady,
        'failed': session.failed,
        'authRequired': session.authRequired,
        'authDetail': session.authDetail,
        'lastUrl': prefs?.lastUrl,
        'menuBound': session.menuBound,
      },
      'bridge': <String, dynamic>{
        'lastError': session.bridge?.lastError,
      },
      // 引擎版本是「读到的」而不是写死的：失败时这里保留未知 + 原因。
      'engine': <String, dynamic>{
        'label': engine.label,
        'version': engine.version,
        'detail': engine.detail,
        'reason': engine.reason,
        'checkedAt': engine.checkedAt?.toIso8601String(),
      },
      'prefs': <String, dynamic>{
        'startupTarget': prefs?.startupTarget,
        'theme': prefs?.themeMode.name,
        'locale': prefs?.locale,
        'performance': prefs?.performance,
        'backgroundRun': prefs?.backgroundRun,
        'stripHistory': prefs?.stripHistory,
      },
    };
    try {
      final dir = await getTemporaryDirectory();
      final stamp = DateTime.now()
          .toIso8601String()
          .replaceAll(RegExp(r'[:.]'), '-')
          .substring(0, 19);
      final file = File('${dir.path}/whalebox-diag-$stamp.json');
      await file.writeAsString(
        const JsonEncoder.withIndent('  ').convert(payload),
      );
      if (!mounted) return;
      setState(() => _exportPath = file.path);
      await SharePlus.instance.share(
        ShareParams(
          files: <XFile>[XFile(file.path)],
          subject: '鲸盒诊断包 $kWhaleBoxVersion',
          text: '鲸盒诊断包（不含对话内容）',
        ),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.maybeOf(context)
        ?..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text('导出失败：$error')));
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final prefs = ref.watch(whalePrefsProvider);
    final session = ref.watch(webSessionProvider);
    final engine = ref.read(engineVersionProvider);
    final clock = ref.watch(bootClockProvider);
    final theme = Theme.of(context);

    return Scaffold(
      appBar: AppBar(title: const Text('诊断')),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 32),
        children: <Widget>[
          const WhalePageTitle(
            title: '诊断',
            subtitle: '五个关键数字：首帧 / 可输入 / 网页可见 / 端口 / 桥错误。',
          ),
          WhaleCard(
            dividers: false,
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
            children: <Widget>[
              _Metric(theme, '首帧', '${clock.firstFrameMs ?? '-'} ms',
                  target: '目标 <150ms'),
              _Metric(theme, '可输入', '${clock.inputReadyMs ?? '-'} ms',
                  target: '目标 <150ms'),
              _Metric(theme, '网页可见', '${clock.webVisibleMs ?? '-'} ms',
                  target: '目标 <1.5s'),
              _Metric(theme, '服务端口', '${prefs?.serverPort ?? 3080}'),
              ListenableBuilder(
                listenable: engine,
                builder: (context, _) => _Metric(
                  theme,
                  '引擎版本',
                  // 读不到就是「未知」，target 里保留原因（401 未认证等）。
                  engine.label,
                  target: engine.detail,
                ),
              ),
              _Metric(theme, '桥最近错误', session.bridge?.lastError ?? '无'),
              const SizedBox(height: 6),
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: SelectableText(
                  '认证：${session.authRequired ? '未认证' : (session.pageReady ? '正常' : '连接中')}'
                  '${session.authDetail == null ? '' : ' · ${session.authDetail}'}',
                  style: theme.textTheme.bodySmall?.copyWith(
                    fontSize: 12,
                    height: 1.5,
                    color: theme.colorScheme.onSurface.withValues(alpha: 0.6),
                  ),
                ),
              ),
            ],
          ),
          const WhaleGroupTitle('导出'),
          WhaleCard(
            dividers: false,
            children: <Widget>[
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      '诊断包是一个 JSON 文件：版本、启动耗时、端口、认证状态、桥错误。'
                      '默认不含对话内容（可在隐私与分享里改）。',
                      style: theme.textTheme.bodySmall?.copyWith(
                        fontSize: 12.5,
                        height: 1.6,
                        color: theme.colorScheme.onSurface.withValues(alpha: 0.55),
                      ),
                    ),
                    if (_exportPath != null) ...<Widget>[
                      const SizedBox(height: 8),
                      SelectableText(
                        _exportPath!,
                        style: theme.textTheme.bodySmall?.copyWith(
                          fontSize: 11.5,
                          fontFamily: 'monospace',
                          color: theme.colorScheme.onSurface.withValues(alpha: 0.45),
                        ),
                      ),
                    ],
                    const SizedBox(height: 12),
                    Row(
                      children: <Widget>[
                        OutlinedButton.icon(
                          onPressed: _exporting ? null : _export,
                          icon: _exporting
                              ? const SizedBox(
                                  width: 14,
                                  height: 14,
                                  child: CircularProgressIndicator(strokeWidth: 2),
                                )
                              : const Icon(Icons.ios_share_outlined, size: 18),
                          label: const Text('导出诊断包'),
                        ),
                        const SizedBox(width: 10),
                        TextButton(
                          onPressed: () async {
                            await Clipboard.setData(
                              ClipboardData(
                                text: '鲸盒 $kWhaleBoxVersion · 首帧 ${clock.firstFrameMs ?? '-'}ms'
                                    ' · 可输入 ${clock.inputReadyMs ?? '-'}ms'
                                    ' · 网页可见 ${clock.webVisibleMs ?? '-'}ms'
                                    ' · 端口 ${prefs?.serverPort ?? 3080}'
                                    ' · 引擎 ${engine.label}'
                                    ' · 桥错误 ${session.bridge?.lastError ?? '无'}',
                              ),
                            );
                            if (!context.mounted) return;
                            ScaffoldMessenger.maybeOf(context)
                              ?..hideCurrentSnackBar()
                              ..showSnackBar(
                                const SnackBar(content: Text('诊断摘要已复制')),
                              );
                          },
                          child: const Text('复制摘要'),
                        ),
                      ],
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

  Widget _Metric(ThemeData theme, String label, String value, {String? target}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          SizedBox(
            width: 92,
            child: Text(
              label,
              style: theme.textTheme.bodySmall?.copyWith(
                fontSize: 12.5,
                color: theme.colorScheme.onSurface.withValues(alpha: 0.5),
              ),
            ),
          ),
          Expanded(
            child: SelectableText(
              value,
              style: theme.textTheme.bodySmall?.copyWith(
                fontSize: 12.5,
                height: 1.5,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
          if (target != null)
            Text(
              target,
              style: theme.textTheme.labelSmall?.copyWith(
                fontSize: 11,
                color: theme.colorScheme.onSurface.withValues(alpha: 0.35),
              ),
            ),
        ],
      ),
    );
  }
}

/// 「对话备份」二级页（主机页「更多」里的入口）。
class BackupPage extends ConsumerStatefulWidget {
  const BackupPage({super.key});

  @override
  ConsumerState<BackupPage> createState() => _BackupPageState();
}

class _BackupPageState extends ConsumerState<BackupPage> {
  bool _busy = false;
  String? _message;

  Future<void> _exportAll() async {
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      final dir = await getApplicationDocumentsDirectory();
      final tavernDir = Directory('${dir.path}/tavern');
      if (!await tavernDir.exists()) {
        if (!mounted) return;
        setState(() {
          _busy = false;
          _message = '还没有酒馆数据：角色卡目录不存在';
        });
        return;
      }
      final archiveName =
          'whalebox-backup-${DateTime.now().millisecondsSinceEpoch}.json';
      final buffer = <String, dynamic>{};
      await for (final entity in tavernDir.list(recursive: true)) {
        if (entity is! File) continue;
        if (!entity.path.endsWith('.json') && !entity.path.endsWith('.jsonl')) {
          continue;
        }
        try {
          buffer[entity.path.substring(tavernDir.path.length + 1)] =
              await entity.readAsString();
        } catch (_) {
          // 单个坏文件不该让整包失败。
        }
      }
      final out = File('${dir.path}/$archiveName');
      await out.writeAsString(const JsonEncoder.withIndent('  ').convert(buffer));
      if (!mounted) return;
      setState(() {
        _busy = false;
        _message = '已导出 ${buffer.length} 个文件 → ${out.path}';
      });
      await SharePlus.instance.share(
        ShareParams(files: <XFile>[XFile(out.path)], subject: '鲸盒对话备份'),
      );
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _message = '导出失败：$error';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('对话备份')),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 32),
        children: <Widget>[
          const WhalePageTitle(
            title: '对话备份',
            subtitle: '把酒馆的角色卡与聊天记录打成一个 JSON 包，分享出去或存到别处。',
          ),
          WhaleCard(
            dividers: false,
            children: <Widget>[
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      _message ?? '备份只包含酒馆数据（tavern 目录下的 json/jsonl）。'
                          '网页里的会话由 dsh 自己管，不在这里。',
                      style: theme.textTheme.bodySmall?.copyWith(
                        fontSize: 12.5,
                        height: 1.6,
                        color: theme.colorScheme.onSurface.withValues(alpha: 0.55),
                      ),
                    ),
                    const SizedBox(height: 12),
                    OutlinedButton.icon(
                      onPressed: _busy ? null : _exportAll,
                      icon: _busy
                          ? const SizedBox(
                              width: 14,
                              height: 14,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.archive_outlined, size: 18),
                      label: const Text('导出备份'),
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
