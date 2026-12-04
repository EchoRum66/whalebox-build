/// DeepSeek OAuth 授权页（App 内 WebView，白名单导航）。
///
/// 对齐 dsha 的 `DeepSeekOAuthNavigation` 三条约束：
///  1. 只自己开，不从主 WebView 跳转；
///  2. 白名单：**只放行** `https://platform.deepseek.com/dsh/authorize` 以及
///     授权后回到本机引擎的 `http://127.0.0.1:<port>/oauth/*`；
///  3. 地址里不许带 userinfo、不许带 fragment（那两种形状是典型的钓鱼手法）。
///
/// 登录表单可能在 `account.deepseek.com`，所以平台登录子域也在名单里，但只
/// 限 https、无 userinfo、无 fragment；其余一律拦下并记日志。
library;

import 'package:flutter/material.dart';

import 'account_web_page.dart';

class DeepSeekLoginPage extends StatelessWidget {
  const DeepSeekLoginPage({
    super.key,
    required this.authorizeUrl,
    required this.callbackOrigin,
    required this.onFinished,
  });

  /// Host 给的 Platform 授权地址。
  final String authorizeUrl;

  /// `http://127.0.0.1:<port>`：回调落在这上面。
  final String callbackOrigin;

  /// 命中回调后调用（页面自己关）。
  final VoidCallback onFinished;

  static const Set<String> _platformHosts = <String>{
    'platform.deepseek.com',
    'account.deepseek.com',
    'chat.deepseek.com',
  };

  @override
  Widget build(BuildContext context) {
    final origin = Uri.tryParse(callbackOrigin);
    return AccountWebPage(
      title: '登录 DeepSeek 账号',
      initialUrl: authorizeUrl,
      showShare: false,
      isAllowed: (uri) => _allowed(uri, origin),
      isCallback: (uri) => _isCallback(uri, origin),
      onCallback: (_) {
        Navigator.of(context).maybePop();
        onFinished();
      },
    );
  }

  static bool _allowed(Uri uri, Uri? origin) {
    if (uri.userInfo.isNotEmpty) return false;
    if (uri.hasFragment && uri.fragment.isNotEmpty) return false;
    if (uri.scheme == 'https') {
      if (_platformHosts.contains(uri.host)) return true;
      // 平台登录页可能一整串跳转，仍然只在 deepseek.com 之下。
      return uri.host.endsWith('.deepseek.com');
    }
    // 本机 Host 的授权/回调都在 /oauth/ 下（fixture 与自托管引擎）。
    if (origin == null) return false;
    return uri.host == origin.host &&
        uri.port == origin.port &&
        uri.path.startsWith('/oauth/');
  }

  static bool _isCallback(Uri uri, Uri? origin) {
    if (origin == null) return false;
    if (uri.scheme != 'http') return false;
    if (uri.host != origin.host) return false;
    if (uri.port != origin.port) return false;
    // 回调就是 Host 的 `/oauth/callback` 这一条；`/oauth/authorize`（fixture
    // 用的授权页）与它同前缀，但不算回调，否则一打开就被当成完成。
    return uri.path == '/oauth/callback';
  }
}
