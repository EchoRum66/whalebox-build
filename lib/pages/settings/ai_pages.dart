import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../account/account_api.dart' show maskApiKey;
import '../../core/engine_version.dart';
import '../../core/secrets.dart';
import '../../core/whale_prefs.dart';
import '../../theme/whale_theme.dart';
import '../../web/web_session_provider.dart';
import '../../widgets/settings_widgets.dart';
import '../tavern/chat/deepseek_client.dart';

/// 账号卡：设置页顶部那一块。
///
/// 结构照 dsh-go：头像 + 账号（邮箱/登录态）+ 余额 → 分隔线 → 引擎状态行。
/// 余额来自 DeepSeek 的 `/user/balance`（只在你填了 Key 的前提下才查）；
/// 没填 Key 时整张卡退回「网页登录」入口，不留假数据。
class AccountCard extends ConsumerStatefulWidget {
  const AccountCard({super.key});

  @override
  ConsumerState<AccountCard> createState() => _AccountCardState();
}

class _AccountCardState extends ConsumerState<AccountCard> {
  static const Secrets _secrets = Secrets();

  bool _loading = true;
  bool _hasKey = false;
  String _keyHint = '';
  String _balanceText = '—';
  bool _balanceOk = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(ref.read(engineVersionProvider).refreshIfStale());
      _load();
    });
  }

  Future<void> _load() async {
    final key = (await _secrets.readDeepSeekKey()).trim();
    final model = await _secrets.readDeepSeekModel();
    final baseUrl = await _secrets.readDeepSeekBaseUrl();
    if (!mounted) return;
    setState(() {
      _hasKey = key.isNotEmpty;
      _keyHint = key.isEmpty
          ? ''
          : 'sk-…${key.length <= 8 ? key.substring(key.length > 4 ? 3 : 0) : key.substring(key.length - 6)}';
      _loading = false;
    });
    if (key.isEmpty) return;
    final result = await DeepSeekClient(
      apiKey: key,
      baseUrl: baseUrl,
      model: model,
    ).balance();
    if (!mounted) return;
    setState(() {
      _balanceOk = result.ok;
      _balanceText = result.text;
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final session = ref.watch(webSessionProvider);
    final prefs = ref.watch(whalePrefsProvider);
    final engine = ref.read(engineVersionProvider);
    final webLoggedIn = session.pageReady && !session.authRequired;
    final engineOnline = session.pageReady && !session.failed && !session.authRequired;
    final engineLabel = engineOnline
        ? '运行中'
        : (session.authRequired
            ? '需要认证'
            : (session.failed ? '未响应' : '连接中'));

    return WhaleCard(
      dividers: false,
      padding: const EdgeInsets.fromLTRB(16, 16, 12, 12),
      children: <Widget>[
        Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: <Widget>[
            // 头像：鲸鱼轮廓（线性），不用照片。
            Container(
              width: 52,
              height: 52,
              decoration: BoxDecoration(
                color: WhalePalette.accent.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(16),
              ),
              child: const Icon(
                Icons.water_drop_outlined,
                size: 26,
                color: WhalePalette.accent,
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    webLoggedIn ? 'DeepSeek 账号' : (_hasKey ? 'API Key 登录' : '未登录'),
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontSize: 17,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    webLoggedIn
                        ? '网页会话有效 · 账号与邮箱在 dsh 里'
                        : (_hasKey
                            ? _keyHint
                            : '在下面任选一种登录：网页登录 / 填 API Key'),
                    style: theme.textTheme.bodySmall?.copyWith(
                      fontSize: 12.5,
                      height: 1.45,
                      color: theme.colorScheme.onSurface.withValues(alpha: 0.58),
                    ),
                  ),
                ],
              ),
            ),
            IconButton(
              tooltip: '刷新余额',
              onPressed: _loading ? null : _load,
              icon: _loading
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.refresh_outlined, size: 20),
            ),
          ],
        ),
        const SizedBox(height: 14),
        Row(
          children: <Widget>[
            Expanded(
              child: _AccountStat(
                label: '余额',
                value: _hasKey ? _balanceText : '未填 Key',
                highlight: _hasKey && _balanceOk,
              ),
            ),
            Expanded(
              child: _AccountStat(
                label: '模型',
                value: prefs == null ? '—' : 'DeepSeek',
                highlight: false,
              ),
            ),
            Expanded(
              child: _AccountStat(
                label: '登录方式',
                value: webLoggedIn ? '网页' : (_hasKey ? 'API Key' : '—'),
                highlight: webLoggedIn || _hasKey,
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Divider(
          height: 0.6,
          thickness: 0.6,
          color: theme.colorScheme.onSurface.withValues(alpha: 0.08),
        ),
        const SizedBox(height: 10),
        Row(
          children: <Widget>[
            Container(
              width: 7,
              height: 7,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: engineOnline ? const Color(0xFF3C9A82) : WhalePalette.warning,
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: ListenableBuilder(
                listenable: engine,
                builder: (context, _) => Text(
                  // 引擎版本来自 WebView 内带 cookie 的同源 fetch（/api/version），
                  // 读不到就是「未知」——不要拿鲸盒自己的版本号冒充。
                  '本机引擎 · $engineLabel · DSH ${engine.label}',
                  style: theme.textTheme.bodySmall?.copyWith(
                    fontSize: 12,
                    color: theme.colorScheme.onSurface.withValues(alpha: 0.5),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 6),
            // 用图标而不是文字：状态行文本长度会变（需要认证/运行中/未响应），
            // 文字按钮会被挤成一个小三角。
            IconButton(
              tooltip: '重新检测',
              onPressed: () {
                // 引擎版本与账号余额一起重查；版本走 WebView 同源 fetch。
                unawaited(engine.refresh(force: true));
                unawaited(_load());
              },
              visualDensity: VisualDensity.compact,
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints.tightFor(width: 32, height: 32),
              icon: const Icon(Icons.refresh_outlined, size: 17),
            ),
          ],
        ),
      ],
    );
  }
}

class _AccountStat extends StatelessWidget {
  const _AccountStat({
    required this.label,
    required this.value,
    required this.highlight,
  });

  final String label;
  final String value;
  final bool highlight;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          label,
          style: theme.textTheme.labelSmall?.copyWith(
            fontSize: 11,
            color: theme.colorScheme.onSurface.withValues(alpha: 0.42),
          ),
        ),
        const SizedBox(height: 3),
        Text(
          value,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.bodyMedium?.copyWith(
            fontSize: 14,
            fontWeight: FontWeight.w600,
            color: highlight
                ? WhalePalette.accent
                : theme.colorScheme.onSurface.withValues(alpha: 0.8),
          ),
        ),
      ],
    );
  }
}

/// 「AI → 模型」二级页：只列 deepseek 系列。
class ModelPage extends ConsumerStatefulWidget {
  const ModelPage({super.key});

  @override
  ConsumerState<ModelPage> createState() => _ModelPageState();
}

class _ModelPageState extends ConsumerState<ModelPage> {
  static const Secrets _secrets = Secrets();

  bool _loading = true;
  String _model = DeepSeekClient.availableModels.first;
  bool _testing = false;
  String? _testResult;
  bool _testOk = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final model = await _secrets.readDeepSeekModel();
    if (!mounted) return;
    setState(() {
      _model = DeepSeekClient.availableModels.contains(model)
          ? model
          : DeepSeekClient.availableModels.first;
      _loading = false;
    });
  }

  Future<void> _pick(String model) async {
    setState(() => _model = model);
    await _secrets.writeDeepSeekModel(model);
    if (mounted) _toast('已切到 $model');
  }

  Future<void> _test() async {
    setState(() {
      _testing = true;
      _testResult = null;
    });
    final key = await _secrets.readDeepSeekKey();
    final baseUrl = await _secrets.readDeepSeekBaseUrl();
    final error = await DeepSeekClient(
      apiKey: key,
      baseUrl: baseUrl,
      model: _model,
    ).verify();
    if (!mounted) return;
    setState(() {
      _testing = false;
      _testOk = error == null;
      _testResult = error ?? '$_model 可用（HTTP 200）';
    });
  }

  void _toast(String message) {
    ScaffoldMessenger.maybeOf(context)
      ?..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('模型')),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 32),
        children: <Widget>[
          const WhalePageTitle(
            title: '模型',
            subtitle: '只列 DeepSeek 系列。切换立即生效，酒馆与网页都读这个值。',
          ),
          WhaleCard(
            children: <Widget>[
              for (final model in DeepSeekClient.availableModels)
                WhaleRow(
                  icon: Icons.memory_outlined,
                  title: model,
                  subtitle: switch (model) {
                    'deepseek-chat' => '通用对话，快、便宜，日常首选',
                    'deepseek-reasoner' => '推理模型，慢一些，复杂任务更稳',
                    _ => 'DeepSeek 模型',
                  },
                  iconColor: model == 'deepseek-reasoner'
                      ? const Color(0xFF8A6FD0)
                      : WhalePalette.accent,
                  trailingText: _loading ? null : (model == _model ? '当前' : null),
                  showArrow: false,
                  onTap: _loading ? null : () => _pick(model),
                ),
            ],
          ),
          const WhaleGroupTitle('连通性'),
          WhaleCard(
            dividers: false,
            children: <Widget>[
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      _testResult ?? '用当前模型发一条 ping。返回 200 就说明 Key 与网络都通。',
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                            fontSize: 12.5,
                            height: 1.5,
                            color: _testResult == null
                                ? Theme.of(context)
                                    .colorScheme
                                    .onSurface
                                    .withValues(alpha: 0.55)
                                : (_testOk
                                    ? const Color(0xFF3C9A82)
                                    : Theme.of(context).colorScheme.error),
                          ),
                    ),
                    const SizedBox(height: 12),
                    OutlinedButton.icon(
                      onPressed: _testing ? null : _test,
                      icon: _testing
                          ? const SizedBox(
                              width: 14,
                              height: 14,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.bolt_outlined, size: 18),
                      label: const Text('测试连接'),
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

/// 「AI → 权限」二级页：内置工具授权。
class AiPermissionsPage extends ConsumerStatefulWidget {
  const AiPermissionsPage({super.key});

  @override
  ConsumerState<AiPermissionsPage> createState() => _AiPermissionsPageState();
}

class _AiPermissionsPageState extends ConsumerState<AiPermissionsPage> {
  static const List<(String key, String title, String subtitle, IconData icon)>
      _tools = <(String, String, String, IconData)>[
    ('webSearch', '联网搜索', '允许模型在回答里查网（走 DeepSeek 的搜索能力）', Icons.public_outlined),
    ('image', '图像与视频', '允许读取你贴进来的图片与视频帧', Icons.image_outlined),
    ('voice', '语音朗读', '允许把回答读出来（需要语音开关）', Icons.graphic_eq_outlined),
    ('zhThinking', '中文思考', '要求模型用中文写推理过程', Icons.translate_outlined),
    ('phoneControl', '手机操控', '允许网页让鲸盒代你点击界面（无障碍）', Icons.touch_app_outlined),
  ];

  @override
  Widget build(BuildContext context) {
    final prefs = ref.watch(whalePrefsProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('权限')),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 32),
        children: <Widget>[
          const WhalePageTitle(
            title: '权限',
            subtitle: '这些是给模型用的工具授权，和应用权限（相机/相册）分开。关闭后模型不会调用。',
          ),
          WhaleCard(
            children: <Widget>[
              for (final tool in _tools)
                WhaleRow(
                  icon: tool.$4,
                  title: tool.$2,
                  subtitle: tool.$3,
                  showArrow: false,
                  switchValue: prefs?.toolEnabled(tool.$1) ?? false,
                  onSwitchChanged: prefs == null
                      ? null
                      : (value) async {
                          await prefs.setToolEnabled(tool.$1, value);
                          if (mounted) setState(() {});
                        },
                ),
            ],
          ),
        ],
      ),
    );
  }
}

/// 「AI → 个性化」二级页：称呼与回复风格。
class PersonaPage extends ConsumerStatefulWidget {
  const PersonaPage({super.key});

  @override
  ConsumerState<PersonaPage> createState() => _PersonaPageState();
}

class _PersonaPageState extends ConsumerState<PersonaPage> {
  late final TextEditingController _name;

  static const Map<String, String> _styles = <String, String>{
    'concise': '简洁：一到三句话给结论',
    'balanced': '均衡：结论 + 必要的解释',
    'detailed': '详细：分步骤、带例子',
  };

  @override
  void initState() {
    super.initState();
    _name = TextEditingController(
      text: ref.read(whalePrefsProvider)?.personaName ?? '',
    );
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final prefs = ref.watch(whalePrefsProvider);
    final style = prefs?.replyStyle ?? 'balanced';
    return Scaffold(
      appBar: AppBar(title: const Text('个性化')),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 32),
        children: <Widget>[
          const WhalePageTitle(
            title: '个性化',
            subtitle: '称呼会写进酒馆的系统提示；回复风格影响所有对话的默认语气。',
          ),
          WhaleCard(
            dividers: false,
            children: <Widget>[
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    TextField(
                      controller: _name,
                      decoration: const InputDecoration(
                        labelText: '怎么称呼你',
                        hintText: '留空就不称呼',
                      ),
                      onSubmitted: (value) {
                        prefs?.personaName = value.trim();
                        _toast('已保存');
                      },
                    ),
                    const SizedBox(height: 8),
                    Align(
                      alignment: Alignment.centerRight,
                      child: FilledButton.tonal(
                        onPressed: () {
                          prefs?.personaName = _name.text.trim();
                          _toast('已保存称呼');
                        },
                        child: const Text('保存'),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const WhaleGroupTitle('回复风格'),
          WhaleCard(
            children: <Widget>[
              for (final entry in _styles.entries)
                WhaleRow(
                  icon: switch (entry.key) {
                    'concise' => Icons.short_text_outlined,
                    'detailed' => Icons.notes_outlined,
                    _ => Icons.subject_outlined,
                  },
                  title: entry.key == 'concise'
                      ? '简洁'
                      : (entry.key == 'detailed' ? '详细' : '均衡'),
                  subtitle: entry.value,
                  showArrow: false,
                  trailingText: style == entry.key ? '当前' : null,
                  onTap: () {
                    prefs?.replyStyle = entry.key;
                    setState(() {});
                  },
                ),
            ],
          ),
          const SizedBox(height: 14),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24),
            child: Text(
              '风格只写进系统提示，不改网页本身的设置。',
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    fontSize: 12,
                    height: 1.6,
                    color: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.45),
                  ),
            ),
          ),
        ],
      ),
    );
  }

  void _toast(String message) {
    ScaffoldMessenger.maybeOf(context)
      ?..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }
}

/// 能力（插件）二级页：一行插件点进去的通用设置页。
///
/// 没有原生设置项的插件也走这里：只显示一句「该插件无原生设置」+ 一句说明，
/// 不留白页。
class PluginSettingsPage extends StatelessWidget {
  const PluginSettingsPage({
    super.key,
    required this.title,
    required this.subtitle,
    this.switches = const <(String, String, String, bool)>[],
    this.emptyNote,
    this.onToggle,
    this.children = const <Widget>[],
  });

  final String title;
  final String subtitle;

  /// (key, 标题, 副标题, 当前值)
  final List<(String, String, String, bool)> switches;
  final String? emptyNote;
  final void Function(String key, bool value)? onToggle;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final empty = switches.isEmpty && children.isEmpty;
    return Scaffold(
      appBar: AppBar(title: Text(title)),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 32),
        children: <Widget>[
          WhalePageTitle(title: title, subtitle: subtitle),
          if (empty)
            WhaleCard(
              dividers: false,
              children: <Widget>[
                WhaleEmptyState(
                  message: emptyNote ?? '该插件无原生设置。\n它在网页里自己管配置，鲸盒不重复造一份。',
                ),
              ],
            )
          else ...<Widget>[
            if (switches.isNotEmpty)
              WhaleCard(
                children: <Widget>[
                  for (final item in switches)
                    WhaleRow(
                      icon: Icons.tune_outlined,
                      title: item.$2,
                      subtitle: item.$3,
                      showArrow: false,
                      switchValue: item.$4,
                      onSwitchChanged: onToggle == null
                          ? null
                          : (value) => onToggle!(item.$1, value),
                    ),
                ],
              ),
            ...children,
          ],
        ],
      ),
    );
  }
}

/// 「AI → 登录」里的 API Key 页。
///
/// 与网页登录并列的第二条路：Key 存 flutter_secure_storage（Android Keystore
/// 加密），不进普通偏好、不进云备份。
class ApiKeyPage extends ConsumerStatefulWidget {
  const ApiKeyPage({super.key});

  @override
  ConsumerState<ApiKeyPage> createState() => _ApiKeyPageState();
}

class _ApiKeyPageState extends ConsumerState<ApiKeyPage> {
  static const Secrets _secrets = Secrets();

  final TextEditingController _key = TextEditingController();
  bool _loading = true;
  bool _saving = false;
  bool _testing = false;
  bool _obscure = true;
  String? _result;
  bool _ok = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _key.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final key = await _secrets.readDeepSeekKey();
    if (!mounted) return;
    setState(() {
      _key.text = key;
      _loading = false;
    });
  }

  Future<void> _paste() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = (data?.text ?? '').trim();
    if (text.isEmpty) return;
    setState(() => _key.text = text);
  }

  Future<void> _save() async {
    final value = _key.text.trim();
    setState(() => _saving = true);
    try {
      await _secrets.writeDeepSeekKey(value);
      // 写完立刻回读：Key 存的是 Android Keystore 加密盘，写失败（密钥轮换、
      // 存储满、ROM 限制）也可能一声不响。不回读就会出现「提示已保存、实际还是旧值」。
      final readBack = (await _secrets.readDeepSeekKey()).trim();
      if (!mounted) return;
      setState(() => _saving = false);
      if (readBack != value) {
        _showResult('保存失败：写入后回读不一致（系统密钥库没有接受这次写入）', ok: false);
        return;
      }
      ref.invalidate(apiKeyProvider);
      _showResult(
        value.isEmpty ? '已清空 API Key' : '已保存并回读校验：$_masked(value)',
        ok: true,
      );
    } catch (error) {
      if (!mounted) return;
      setState(() => _saving = false);
      _showResult('保存失败：$error', ok: false);
    }
  }

  void _showResult(String message, {required bool ok}) {
    setState(() {
      _ok = ok;
      _result = message;
    });
    ScaffoldMessenger.maybeOf(context)
      ?..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  /// `sk-…bdc3`：与账号页同一个口径（`maskApiKey`）。
  static String _masked(String key) => maskApiKey(key);

  Future<void> _test() async {
    setState(() {
      _testing = true;
      _result = null;
    });
    final baseUrl = await _secrets.readDeepSeekBaseUrl();
    final model = await _secrets.readDeepSeekModel();
    final error = await DeepSeekClient(
      apiKey: _key.text.trim(),
      baseUrl: baseUrl,
      model: model,
    ).verify();
    if (!mounted) return;
    setState(() {
      _testing = false;
      _ok = error == null;
      _result = error ?? 'Key 可用（HTTP 200）';
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('API Key')),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 32),
        children: <Widget>[
          const WhalePageTitle(
            title: 'API Key',
            subtitle: '填 DeepSeek 的 Key 就能直接用酒馆与本地对话。网页登录是另一条路，两条可以只走一条。',
          ),
          WhaleCard(
            dividers: false,
            children: <Widget>[
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    if (_loading)
                      const Center(
                        child: Padding(
                          padding: EdgeInsets.all(12),
                          child: SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          ),
                        ),
                      )
                    else
                      TextField(
                        controller: _key,
                        obscureText: _obscure,
                        autocorrect: false,
                        decoration: InputDecoration(
                          labelText: 'sk-…',
                          helperText: '只存在这台手机上，Android Keystore 加密',
                          suffixIcon: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: <Widget>[
                              IconButton(
                                tooltip: '粘贴',
                                icon: const Icon(Icons.content_paste_outlined, size: 18),
                                onPressed: _paste,
                              ),
                              IconButton(
                                tooltip: _obscure ? '显示' : '隐藏',
                                icon: Icon(
                                  _obscure
                                      ? Icons.visibility_off_outlined
                                      : Icons.visibility_outlined,
                                  size: 18,
                                ),
                                onPressed: () => setState(() => _obscure = !_obscure),
                              ),
                            ],
                          ),
                        ),
                      ),
                    if (_result != null) ...<Widget>[
                      const SizedBox(height: 10),
                      Text(
                        _result!,
                        style: theme.textTheme.bodySmall?.copyWith(
                          fontSize: 12.5,
                          height: 1.5,
                          color: _ok ? const Color(0xFF3C9A82) : theme.colorScheme.error,
                        ),
                      ),
                    ],
                    const SizedBox(height: 14),
                    Row(
                      children: <Widget>[
                        OutlinedButton(
                          onPressed: _testing ? null : _test,
                          child: _testing
                              ? const SizedBox(
                                  width: 14,
                                  height: 14,
                                  child: CircularProgressIndicator(strokeWidth: 2),
                                )
                              : const Text('测试'),
                        ),
                        const Spacer(),
                        FilledButton(
                          onPressed: _saving ? null : _save,
                          child: Text(_saving ? '保存中…' : '保存'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
          const WhaleGroupTitle('优先级'),
          WhaleCard(
            dividers: false,
            children: <Widget>[
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
                child: Text(
                  '网页里的对话只用 dsh 自己的登录态（cookie）。API Key 只给原生页用：'
                  '酒馆对话、余额显示、模型连通性测试。两边互不覆盖。',
                  style: theme.textTheme.bodySmall?.copyWith(
                    fontSize: 12.5,
                    height: 1.6,
                    color: theme.colorScheme.onSurface.withValues(alpha: 0.55),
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
