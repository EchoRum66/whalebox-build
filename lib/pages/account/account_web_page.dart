/// 账号相关的 App 内网页：DeepSeek 授权、充值、用量明细。
///
/// 为什么必须在 App 内（不跳外部浏览器）：授权回来的地址是
/// `http://127.0.0.1:<port>/oauth/callback`，由本机引擎接；充值页在截图里
/// 也是 App 内开的（带 ✕ / ⌄ / 分享 / ⋮ 工具条）。
///
/// 三条纪律（支付类页面的底线）：
///  1. 不注入任何脚本（没有 mobile_boot.js、没有返回键脚本）；
///  2. 不记录任何输入（不挂 JavaScriptChannel，不读 DOM）；
///  3. 不接管导航之外的任何行为——拦下来的地址只记 debugPrint。
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';
import 'package:webview_flutter/webview_flutter.dart';

/// 一页白名单内的网页。命中 [isAllowed] 之外的目标一律拦下，不静默放行。
class AccountWebPage extends StatefulWidget {
  const AccountWebPage({
    super.key,
    required this.title,
    required this.initialUrl,
    required this.isAllowed,
    this.isCallback,
    this.onCallback,
    this.onProgress,
    this.showShare = true,
  });

  final String title;
  final String initialUrl;

  /// 允许导航到的目标。返回 false 的请求被拒绝并记录。
  final bool Function(Uri uri) isAllowed;

  /// 授权回调地址的判定（本机引擎的 `/oauth/callback`）。
  final bool Function(Uri uri)? isCallback;

  /// 命中回调时的动作（通常是关掉这一页并让账号页去轮询）。
  final FutureOr<void> Function(Uri uri)? onCallback;

  /// 页面进度回调（0–100）。
  final ValueChanged<int>? onProgress;

  final bool showShare;

  @override
  State<AccountWebPage> createState() => _AccountWebPageState();
}

class _AccountWebPageState extends State<AccountWebPage> {
  late final WebViewController _controller;
  int _progress = 0;
  bool _failed = false;
  String? _errorText;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setBackgroundColor(Colors.transparent)
      ..setNavigationDelegate(
        NavigationDelegate(
          onProgress: (value) {
            if (!mounted) return;
            setState(() => _progress = value);
            widget.onProgress?.call(value);
          },
          onPageStarted: (_) {
            if (!mounted) return;
            setState(() {
              _loading = true;
              _failed = false;
              _errorText = null;
            });
          },
          onPageFinished: (_) {
            if (!mounted) return;
            setState(() => _loading = false);
          },
          onWebResourceError: (error) {
            // 主框架才当页面错误；子资源失败（图标、埋点）不打断。
            if (!error.isForMainFrame.orTrue) return;
            if (!mounted) return;
            setState(() {
              _failed = true;
              _loading = false;
              _errorText = error.description;
            });
          },
          onNavigationRequest: (request) {
            final uri = Uri.tryParse(request.url);
            if (uri == null) return NavigationDecision.prevent;
            final callback = widget.onCallback;
            if (callback != null && (widget.isCallback?.call(uri) ?? false)) {
              unawaited(Future<void>.sync(() => callback(uri)));
              return NavigationDecision.navigate;
            }
            if (widget.isAllowed(uri)) return NavigationDecision.navigate;
            debugPrint('AccountWeb: 拦下白名单外的导航 ${uri.scheme}://${uri.host}${uri.path}');
            return NavigationDecision.prevent;
          },
        ),
      )
      ..loadRequest(Uri.parse(widget.initialUrl));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      backgroundColor: theme.colorScheme.surface,
      body: SafeArea(
        child: Column(
          children: <Widget>[
            _Toolbar(
              title: widget.title,
              host: Uri.tryParse(widget.initialUrl)?.host ?? '',
              loading: _loading,
              progress: _progress,
              onClose: () => Navigator.of(context).maybePop(),
              onMinimize: () => Navigator.of(context).maybePop(),
              onReload: () => _controller.reload(),
              onShare: widget.showShare
                  ? () => _share(context)
                  : null,
            ),
            Expanded(
              child: _failed
                  ? _WebError(
                      text: _errorText ?? '页面没打开',
                      onRetry: () {
                        setState(() {
                          _failed = false;
                          _errorText = null;
                        });
                        _controller.reload();
                      },
                    )
                  : WebViewWidget(controller: _controller),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _share(BuildContext context) async {
    final url = await _controller.currentUrl();
    if (url == null || url.isEmpty) return;
    await SharePlus.instance.share(ShareParams(text: url));
  }
}

/// 顶部工具条：✕ / 标题 / ⌄ / 分享 / ⋮。
class _Toolbar extends StatelessWidget {
  const _Toolbar({
    required this.title,
    required this.host,
    required this.loading,
    required this.progress,
    required this.onClose,
    required this.onMinimize,
    required this.onReload,
    this.onShare,
  });

  final String title;
  final String host;
  final bool loading;
  final int progress;
  final VoidCallback onClose;
  final VoidCallback onMinimize;
  final VoidCallback onReload;
  final VoidCallback? onShare;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Column(
      children: <Widget>[
        SizedBox(
          height: 52,
          child: Row(
            children: <Widget>[
              IconButton(
                tooltip: '关闭',
                onPressed: onClose,
                icon: const Icon(Icons.close_outlined, size: 21),
              ),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600),
                    ),
                    if (host.isNotEmpty)
                      Text(
                        host,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: scheme.onSurface.withValues(alpha: 0.5),
                        ),
                      ),
                  ],
                ),
              ),
              IconButton(
                tooltip: '收起',
                onPressed: onMinimize,
                icon: const Icon(Icons.keyboard_arrow_down, size: 22),
              ),
              if (onShare != null)
                IconButton(
                  tooltip: '分享',
                  onPressed: onShare,
                  icon: const Icon(Icons.ios_share_outlined, size: 20),
                ),
              PopupMenuButton<String>(
                tooltip: '更多',
                icon: const Icon(Icons.more_vert, size: 20),
                onSelected: (value) {
                  if (value == 'reload') onReload();
                },
                itemBuilder: (context) => const <PopupMenuEntry<String>>[
                  PopupMenuItem<String>(value: 'reload', child: Text('刷新')),
                ],
              ),
            ],
          ),
        ),
        // 进度条只在加载时显示，2px，不占位。
        SizedBox(
          height: 2,
          child: loading
              ? LinearProgressIndicator(
                  value: progress <= 0 ? null : progress / 100,
                  minHeight: 2,
                  backgroundColor: Colors.transparent,
                )
              : const SizedBox.shrink(),
        ),
      ],
    );
  }
}

class _WebError extends StatelessWidget {
  const _WebError({required this.text, required this.onRetry});

  final String text;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(Icons.cloud_off_outlined, size: 40, color: theme.colorScheme.onSurface.withValues(alpha: 0.4)),
            const SizedBox(height: 12),
            Text(
              text,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurface.withValues(alpha: 0.6)),
            ),
            const SizedBox(height: 12),
            OutlinedButton(onPressed: onRetry, child: const Text('重新加载')),
          ],
        ),
      ),
    );
  }
}

extension _BoolOrTrue on bool? {
  bool get orTrue => this ?? true;
}
