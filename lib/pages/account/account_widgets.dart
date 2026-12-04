/// 账号页用的小件：头像、登录中的状态、失败卡、三条事实。
///
/// 结构照 dsh-go `ui/account/account_widgets.dart`，配色与圆角用鲸盒的那套
/// （WhaleMetrics / WhalePalette），不另起一套视觉。
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../account/account_api.dart';
import '../../account/account_state.dart';
import '../../theme/whale_theme.dart';
import '../../widgets/settings_widgets.dart';

/// 圆形头像：有头像地址就用图，否则用名字首字，再否则用水滴轮廓。
class WhaleAccountAvatar extends StatelessWidget {
  const WhaleAccountAvatar({super.key, this.profile, this.size = 52});

  final AccountProfile? profile;
  final double size;

  @override
  Widget build(BuildContext context) {
    final name = profile?.name?.trim() ?? '';
    final url = profile?.avatarUrl;
    final fallback = Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: WhalePalette.accent.withValues(alpha: 0.14),
      ),
      alignment: Alignment.center,
      child: name.isNotEmpty
          ? Text(
              String.fromCharCodes(name.runes.take(1)),
              style: TextStyle(
                fontSize: size * 0.42,
                fontWeight: FontWeight.w600,
                color: WhalePalette.accent,
                height: 1,
              ),
            )
          : Icon(Icons.water_drop_outlined, size: size * 0.46, color: WhalePalette.accent),
    );
    if (url == null || url.isEmpty) return fallback;
    return ClipOval(
      child: Image.network(
        url,
        width: size,
        height: size,
        fit: BoxFit.cover,
        gaplessPlayback: true,
        errorBuilder: (_, _, _) => fallback,
        loadingBuilder: (context, child, progress) => progress == null ? child : fallback,
      ),
    );
  }
}

/// 登录进行中的一屏：一圈进度 + 一句当前在哪一步。
class SignInProgressPane extends ConsumerWidget {
  const SignInProgressPane({super.key, required this.state});

  final AccountState state;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final (String title, String body) = switch (state.stage) {
      SignInStage.waitingBrowser => ('在浏览器里完成登录', '授权完回到鲸盒，这里会自动接上。'),
      SignInStage.finishing => ('正在保存登录态', '凭据写进引擎，马上就好。'),
      _ => ('正在准备登录', '马上会打开 DeepSeek 的授权页。'),
    };
    return Column(
      children: <Widget>[
        const SizedBox(height: 28),
        SizedBox(
          width: 96,
          height: 96,
          child: Stack(
            alignment: Alignment.center,
            children: <Widget>[
              SizedBox(
                width: 96,
                height: 96,
                child: CircularProgressIndicator(strokeWidth: 3, color: scheme.primary),
              ),
              Icon(Icons.link_outlined, size: 30, color: scheme.primary),
            ],
          ),
        ),
        const SizedBox(height: 24),
        Text(title, textAlign: TextAlign.center, style: theme.textTheme.titleMedium),
        const SizedBox(height: 6),
        Text(
          body,
          textAlign: TextAlign.center,
          style: theme.textTheme.bodySmall?.copyWith(
            fontSize: 13,
            height: 1.55,
            color: scheme.onSurface.withValues(alpha: 0.6),
          ),
        ),
        if (state.browserHint == BrowserHint.notOpened) ...<Widget>[
          const SizedBox(height: 14),
          Text(
            '授权页没能打开。可以复制链接到浏览器里继续，回来这里一样会接上。',
            textAlign: TextAlign.center,
            style: theme.textTheme.bodySmall?.copyWith(color: WhalePalette.warning),
          ),
        ],
        const SizedBox(height: 18),
        TextButton(
          onPressed: () => ref.read(accountProvider.notifier).cancel(),
          child: const Text('取消这次登录'),
        ),
      ],
    );
  }
}

/// 一条失败原因，带关闭钮（不挡住页面其余部分）。
class SignInFailureCard extends ConsumerWidget {
  const SignInFailureCard({super.key, required this.failure});

  final SignInFailure failure;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return WhaleCard(
      dividers: false,
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 8, 14),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Padding(
                padding: const EdgeInsets.only(top: 1),
                child: Icon(Icons.error_outline, size: 20, color: WhalePalette.danger),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      failure.title,
                      style: theme.textTheme.bodyLarge?.copyWith(fontSize: 15, fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      failure.message,
                      style: theme.textTheme.bodySmall?.copyWith(
                        fontSize: 12.5,
                        height: 1.55,
                        color: scheme.onSurface.withValues(alpha: 0.62),
                      ),
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: '关闭',
                visualDensity: VisualDensity.compact,
                icon: const Icon(Icons.close_outlined, size: 18),
                onPressed: ref.read(accountProvider.notifier).dismissFailure,
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// 三条事实：扣费、浏览器、凭据在哪。账号页与引导的「连接 DeepSeek」共用。
class AccountFacts extends StatelessWidget {
  const AccountFacts({super.key});

  static const List<(IconData, String)> _facts = <(IconData, String)>[
    (Icons.account_balance_wallet_outlined, '账号模型的费用从余额里扣，余额为空时模型不可用'),
    (Icons.open_in_browser_outlined, '登录在浏览器/授权页里完成，不经过鲸盒'),
    (Icons.phonelink_lock_outlined, '授权凭据留在本机引擎的凭据库里，App 不保存 token'),
  ];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      children: <Widget>[
        for (final (icon, text) in _facts)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Icon(icon, size: 20, color: theme.colorScheme.onSurfaceVariant),
                const SizedBox(width: 14),
                Expanded(
                  child: Text(
                    text,
                    style: theme.textTheme.bodyMedium?.copyWith(fontSize: 13.5, height: 1.5),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}
