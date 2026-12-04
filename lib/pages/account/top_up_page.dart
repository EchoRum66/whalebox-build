/// 充值与用量明细：在 App 内打开 Host 给的那个 Platform 地址。
///
/// 任务单 §二：点「去充值」新建全屏 WebView 打开 form.deepseek.com（充值页），
/// 不跳外部浏览器；支付动作本身用户自己完成，鲸盒只负责打开和关闭。
///
/// 白名单只管两件事：http(s) 才放行，地址里不许带 userinfo；真正付钱是在
/// Platform 自己的域名里转，不替他判断哪一页是支付。
library;

import 'package:flutter/material.dart';

import 'account_web_page.dart';

class AccountPlatformPage extends StatelessWidget {
  const AccountPlatformPage({super.key, required this.title, required this.url, required this.onClosed});

  final String title;
  final String url;

  /// 关掉这一页时的回调（账号页据此重读余额）。
  final VoidCallback onClosed;

  @override
  Widget build(BuildContext context) {
    return PopScope<void>(
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) onClosed();
      },
      child: AccountWebPage(
        title: title,
        initialUrl: url,
        isAllowed: (uri) {
          if (uri.userInfo.isNotEmpty) return false;
          return uri.scheme == 'https' || uri.scheme == 'http';
        },
      ),
    );
  }
}
