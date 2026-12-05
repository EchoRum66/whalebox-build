/// 引导里的「连到已有的 DSH 服务」：填地址 → 测试连接 → 认出 401 再补 token。
///
/// 为什么引导必须有这一屏：鲸盒连的是**外部 dsh web**，而 dsh web 没有登录页，
/// 它的认证只有一条路——用启动时打印的 `?token=…` 地址换一张 cookie。
/// 0.1.14 的引导只抄了 dsh-go 的「登录 DeepSeek 账号 / API Key」，那是账号体系；
/// 用户点「稍后设置」进网页必吃 401，第一次用就卡死。
///
/// 三态判定照 dsha 的 `DshAuthUrl` / `LanAuth` 口径：
///  * 200 → 服务在、已认证（地址可以直接用）
///  * 401 → 服务在，差一张票（展开 token 输入）
///  * 连不上 / 其它状态 → 地址或引擎的问题，给具体原因
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;

import '../core/whale_prefs.dart';
import '../web/web_session_provider.dart';
import 'onboarding_scaffold.dart';
import 'runtime_choice.dart' show WhaleFilled;

/// 测试连接的三种结论。
enum DshProbe { unknown, ok, needToken, unreachable }

class DshServicePage extends ConsumerStatefulWidget {
  const DshServicePage({super.key, required this.onDone});

  /// 地址（与 token）已经存好，引导可以直接收尾。
  final VoidCallback onDone;

  @override
  ConsumerState<DshServicePage> createState() => _DshServicePageState();
}

class _DshServicePageState extends ConsumerState<DshServicePage> {
  final TextEditingController _address = TextEditingController();
  final TextEditingController _token = TextEditingController();

  DshProbe _probe = DshProbe.unknown;
  String? _probeMessage;
  bool _probing = false;
  bool _entering = false;

  @override
  void initState() {
    super.initState();
    final prefs = ref.read(whalePrefsProvider);
    _address.text = prefs?.origin ?? 'http://127.0.0.1:3080';
    // 上次填过的整条带 token 地址：拆出来，省得用户再拼一次。
    final saved = prefs?.bootUrl ?? '';
    if (saved.isNotEmpty) {
      final uri = Uri.tryParse(saved);
      if (uri != null && uri.hasScheme) {
        _address.text = '${uri.scheme}://${uri.authority}';
        final token = uri.queryParameters['token'];
        if (token != null && token.isNotEmpty) _token.text = token;
      }
    }
  }

  @override
  void dispose() {
    _address.dispose();
    _token.dispose();
    super.dispose();
  }

  /// 地址归一化：补 scheme、去尾斜杠、保留端口。
  Uri? _parseAddress() {
    var text = _address.text.trim();
    if (text.isEmpty) return null;
    if (!text.startsWith('http://') && !text.startsWith('https://')) {
      text = 'http://$text';
    }
    final uri = Uri.tryParse(text);
    if (uri == null || uri.host.isEmpty) return null;
    return Uri(
      scheme: uri.scheme,
      host: uri.host,
      port: uri.hasPort ? uri.port : null,
      path: '/',
    );
  }

  Future<void> _paste() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = (data?.text ?? '').trim();
    if (text.isEmpty) return;
    final uri = Uri.tryParse(text);
    setState(() {
      if (uri != null && uri.hasScheme) {
        _address.text = '${uri.scheme}://${uri.authority}';
        final token = uri.queryParameters['token'];
        _token.text = token ?? _token.text;
        _probeMessage = token == null ? null : '已从剪贴板取到地址与 token';
      } else {
        _address.text = text;
      }
    });
  }

  /// GET 一次根路径，按状态码判三态。
  Future<void> _test() async {
    final base = _parseAddress();
    if (base == null) {
      setState(() {
        _probe = DshProbe.unreachable;
        _probeMessage = '地址格式不对，要形如 http://127.0.0.1:3080';
      });
      return;
    }
    setState(() {
      _probing = true;
      _probeMessage = null;
    });
    try {
      final response = await http
          .get(base, headers: <String, String>{'accept': 'text/html'})
          .timeout(const Duration(seconds: 8));
      if (!mounted) return;
      setState(() {
        _probing = false;
        switch (response.statusCode) {
          case 200:
            _probe = DshProbe.ok;
            _probeMessage = '服务在，而且已经认证过——这条地址可以直接用';
          case 401:
          case 403:
            _probe = DshProbe.needToken;
            _probeMessage = '服务在，差一次认证（HTTP ${response.statusCode}）。'
                '把 dsh web 启动时打印的 token 贴到下面';
          default:
            _probe = DshProbe.unreachable;
            _probeMessage = '这台机器回了 HTTP ${response.statusCode}，'
                '不像是 dsh web（正常要么 200，要么 401）';
        }
      });
    } on TimeoutException {
      if (!mounted) return;
      setState(() {
        _probing = false;
        _probe = DshProbe.unreachable;
        _probeMessage = '连接超时：地址是通不到的。开发机连真机还要 adb reverse tcp:3080 tcp:3080';
      });
    } on SocketException catch (error) {
      if (!mounted) return;
      setState(() {
        _probing = false;
        _probe = DshProbe.unreachable;
        _probeMessage = '连不上（${error.osError?.message ?? '连接被拒绝'}）。'
            '先确认 dsh web 在跑，再确认端口对得上';
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _probing = false;
        _probe = DshProbe.unreachable;
        _probeMessage = '连接失败：$error';
      });
    }
  }

  /// 存地址（带 token）并收尾。
  Future<void> _enter() async {
    final base = _parseAddress();
    if (base == null) {
      setState(() {
        _probe = DshProbe.unreachable;
        _probeMessage = '地址格式不对，要形如 http://127.0.0.1:3080';
      });
      return;
    }
    final token = _token.text.trim();
    if (token.isEmpty && _probe != DshProbe.ok) {
      // 没测过、也没 token：先测一次，别让用户带着必然 401 的地址走。
      await _test();
      if (!mounted || _probe != DshProbe.ok) return;
    }
    final url = token.isEmpty
        ? base.toString()
        : base.replace(queryParameters: <String, String>{'token': token}).toString();
    setState(() => _entering = true);
    final prefs = ref.read(whalePrefsProvider);
    if (prefs != null) {
      prefs.serverPort = base.port;
      prefs.bootUrl = url;
      prefs.lastUrl = url;
      prefs.setupMode = 'local';
      prefs.onboarded = true;
    }
    // 引导阶段 WebView 还没建：地址写进 prefs，`BootSnapshot.startUrl` 会读
    // lastUrl → 进主界面时直接加载它。若网页层已经在（重走引导的情况），
    // 顺手让它立刻加载。
    try {
      await ref.read(webSessionProvider).loadExternal(url);
    } catch (_) {
      // 网页层未挂载：正常，忽略。
    }
    if (!mounted) return;
    setState(() => _entering = false);
    Navigator.of(context).maybePop();
    widget.onDone();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final accepted = _probe == DshProbe.ok;
    return OnboardingScaffold(
      showProgress: false,
      leading: IconButton(
        tooltip: '返回',
        onPressed: () => Navigator.of(context).maybePop(),
        icon: const Icon(Icons.arrow_back, size: 20),
      ),
      children: <Widget>[
        const OnboardingHeader(
          icon: Icons.dns_outlined,
          title: '连到已有的 DSH',
          message: '这台手机外面已经有一个 dsh web 在跑？填它的地址就行',
        ),
        const SizedBox(height: 20),
        TextField(
          controller: _address,
          autocorrect: false,
          keyboardType: TextInputType.url,
          decoration: InputDecoration(
            labelText: '地址',
            hintText: 'http://127.0.0.1:3080',
            prefixIcon: const Icon(Icons.link, size: 18),
            suffixIcon: IconButton(
              tooltip: '从剪贴板粘贴',
              onPressed: _paste,
              icon: const Icon(Icons.content_paste_outlined, size: 18),
            ),
          ),
        ),
        const SizedBox(height: 10),
        Row(
          children: <Widget>[
            OutlinedButton.icon(
              onPressed: _probing ? null : _test,
              icon: _probing
                  ? const SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.wifi_tethering, size: 17),
              label: Text(_probing ? '测试中…' : '测试连接'),
            ),
            const SizedBox(width: 10),
            if (accepted)
              Row(
                children: <Widget>[
                  Icon(Icons.check_circle, size: 16, color: scheme.primary),
                  const SizedBox(width: 6),
                  Text('已连通', style: theme.textTheme.bodySmall?.copyWith(color: scheme.primary)),
                ],
              ),
          ],
        ),
        if (_probeMessage != null) ...<Widget>[
          const SizedBox(height: 12),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: (_probe == DshProbe.ok ? scheme.primary : scheme.error).withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Text(
              _probeMessage!,
              style: theme.textTheme.bodySmall?.copyWith(
                height: 1.6,
                color: _probe == DshProbe.ok ? scheme.primary : scheme.error,
              ),
            ),
          ),
        ],
        if (_probe == DshProbe.needToken || _token.text.isNotEmpty) ...<Widget>[
          const SizedBox(height: 14),
          TextField(
            controller: _token,
            autocorrect: false,
            obscureText: false,
            decoration: const InputDecoration(
              labelText: 'token',
              hintText: 'dsh web 启动时打印的那串（?token= 后面）',
              helperText: '只存这台手机；拼成 ?token=… 之后用一次就把 cookie 种下',
            ),
            onChanged: (_) => setState(() {}),
          ),
        ],
        const SizedBox(height: 8),
        Text(
          'dsh web 没有登录页：认证就是「带 token 的地址换 cookie」。'
          '401 表示服务在、只差这一张票；连不上才是地址或引擎的问题。',
          style: theme.textTheme.bodySmall?.copyWith(
            height: 1.6,
            color: scheme.onSurfaceVariant.withValues(alpha: 0.72),
          ),
        ),
        const Spacer(),
        const SizedBox(height: 16),
        WhaleFilled(
          label: _entering ? '正在进入…' : '用这条地址进入',
          onPressed: _entering ? null : _enter,
        ),
      ],
    );
  }
}
