/// 「填入口地址」：dsh web 401 的正解，和 DeepSeek 账号登录是两件事。
///
/// dsh web 的认证只有一条路——用启动时打印的 `?token=…` 地址换一张 cookie。
/// 没有「登录页」可言，所以这里不叫「网页登录」，只做一件事：把那条地址
/// 打开一次，cookie 接管之后就不用再来了。
///
/// 设置页与 401 页共用这一页，避免两处各写一套话说。
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/whale_prefs.dart';
import '../../web/web_session_provider.dart';
import '../../widgets/settings_widgets.dart';

class EntryUrlPage extends ConsumerStatefulWidget {
  const EntryUrlPage({super.key, this.reason, this.onOpened});

  /// 打开这一页时已知的失败原因（401 页带过来），空则不显示。
  final String? reason;

  /// 地址打开之后（默认关掉本页，回 401 页或首页）。
  final VoidCallback? onOpened;

  @override
  ConsumerState<EntryUrlPage> createState() => _EntryUrlPageState();
}

class _EntryUrlPageState extends ConsumerState<EntryUrlPage> {
  final TextEditingController _url = TextEditingController();
  bool _opening = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final prefs = ref.read(whalePrefsProvider);
    _url.text = prefs?.bootUrl ?? '';
  }

  @override
  void dispose() {
    _url.dispose();
    super.dispose();
  }

  Future<void> _paste() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = (data?.text ?? '').trim();
    if (!mounted) return;
    if (!text.startsWith('http')) {
      setState(() => _error = '剪贴板里这条不是 http 地址');
      return;
    }
    setState(() {
      _url.text = text;
      _error = null;
    });
  }

  Future<void> _open() async {
    final text = _url.text.trim();
    final uri = Uri.tryParse(text);
    if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https') || uri.host.isEmpty) {
      setState(() => _error = '地址要形如 http://127.0.0.1:3080/?token=xxxx');
      return;
    }
    setState(() {
      _opening = true;
      _error = null;
    });
    final prefs = ref.read(whalePrefsProvider);
    prefs?.bootUrl = text;
    if (prefs != null && prefs.lastUrl.isEmpty) prefs.lastUrl = text;
    await ref.read(webSessionProvider).loadExternal(text);
    if (!mounted) return;
    setState(() => _opening = false);
    final opened = widget.onOpened;
    if (opened != null) {
      opened();
    } else {
      Navigator.of(context).maybePop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('填入口地址')),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 32),
        children: <Widget>[
          const WhalePageTitle(
            title: '填入口地址',
            subtitle: 'dsh web 启动时会打印一条带 token 的地址。打开一次，cookie 会接管，之后冷启动直接进。',
          ),
          WhaleCard(
            dividers: false,
            children: <Widget>[
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    TextField(
                      controller: _url,
                      minLines: 2,
                      maxLines: 4,
                      autocorrect: false,
                      keyboardType: TextInputType.url,
                      decoration: InputDecoration(
                        hintText: 'http://127.0.0.1:3080/?token=xxxx',
                        errorText: _error,
                        suffixIcon: IconButton(
                          tooltip: '从剪贴板粘贴',
                          onPressed: _paste,
                          icon: const Icon(Icons.content_paste_outlined, size: 18),
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    WhalePrimaryButton(
                      label: _opening ? '打开中…' : '打开这条地址',
                      enabled: !_opening,
                      onPressed: _open,
                    ),
                  ],
                ),
              ),
            ],
          ),
          if ((widget.reason ?? '').isNotEmpty) ...<Widget>[
            const WhaleGroupTitle('当前的失败原因'),
            WhaleCard(
              dividers: false,
              children: <Widget>[
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
                  child: Text(
                    widget.reason!,
                    style: theme.textTheme.bodySmall?.copyWith(
                      fontSize: 12.5,
                      height: 1.6,
                      color: theme.colorScheme.onSurface.withValues(alpha: 0.62),
                    ),
                  ),
                ),
              ],
            ),
          ],
          const WhaleGroupTitle('为什么不是「网页登录」'),
          WhaleCard(
            dividers: false,
            children: <Widget>[
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
                child: Text(
                  'dsh web 没有登录页：它的认证就是「带 token 的地址换 cookie」。'
                  'DeepSeek 账号是另一件事——那是余额、赠送额度和 API Key，'
                  '在「账号」里登录，与这里的 401 无关。',
                  style: theme.textTheme.bodySmall?.copyWith(
                    fontSize: 12.5,
                    height: 1.65,
                    color: theme.colorScheme.onSurface.withValues(alpha: 0.58),
                  ),
                ),
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 14, 24, 0),
            child: Text(
              '开发机连真机时还需要 adb reverse tcp:3080 tcp:3080。'
              '失败提示是 401 表示服务在、只差认证；连不上才是地址或引擎的问题。',
              style: theme.textTheme.bodySmall?.copyWith(
                fontSize: 12,
                height: 1.6,
                color: theme.colorScheme.onSurface.withValues(alpha: 0.42),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
