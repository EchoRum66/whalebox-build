/// 引导最后一步「连接 DeepSeek」（照 dsh-go `connect_page.dart` 的三段式）。
///
/// ```
///   ▣  连接 DeepSeek
///      不需要 API Key，登录一次就好
///   •  账号模型的费用从余额里扣…
///   •  登录在浏览器/授权页里完成…
///   •  授权凭据留在本机引擎…
///   (        登录 DeepSeek 账号        )
///   (           用 API Key             )
///      其他服务商        稍后设置
/// ```
///
/// 登录中的那一屏（进度圈 + 「在浏览器里完成登录」+ 取消）与 dsh-go 的
/// `_SigningIn` 同形；这里没有 dsh-go 的 `_AwaitRuntime`（它等的是 App 内
/// PRoot 解包，鲸盒不内置运行时，本机引擎必须已经在跑）。
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../account/account_state.dart';
import '../core/whale_prefs.dart';
import '../pages/account/account_widgets.dart';
import '../pages/account/deepseek_login_page.dart';
import '../pages/settings/ai_pages.dart' show ApiKeyPage;
import 'dsh_service_page.dart';
import 'onboarding_scaffold.dart';
import 'runtime_choice.dart' show WhaleFilled;

class ConnectPage extends ConsumerStatefulWidget {
  const ConnectPage({super.key, required this.onDone});

  /// 登录成功、存了 Key，或者「稍后设置」。
  final VoidCallback onDone;

  @override
  ConsumerState<ConnectPage> createState() => _ConnectPageState();
}

class _ConnectPageState extends ConsumerState<ConnectPage> {
  bool _signingIn = false;

  Future<void> _signIn() async {
    final origin = ref.read(whalePrefsProvider)?.origin ?? 'http://127.0.0.1:3080';
    setState(() => _signingIn = true);
    final result = await ref.read(accountProvider.notifier).signIn(
      openAuthorizeUrl: (url) async {
        if (!mounted) return false;
        Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => DeepSeekLoginPage(
              authorizeUrl: url,
              callbackOrigin: origin,
              onFinished: () => ref.read(accountProvider.notifier).noteBrowserReturned(),
            ),
          ),
        );
        return true;
      },
    );
    if (!mounted) return;
    setState(() => _signingIn = false);
    if (result == SignInResult.success) widget.onDone();
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(accountProvider);
    if (_signingIn || state.signingIn) {
      return OnboardingSwitcher(
        child: KeyedSubtree(
          key: const ValueKey<String>('signing'),
          child: OnboardingScaffold(
            children: <Widget>[
              const Spacer(flex: 3),
              SignInProgressPane(state: state),
              const Spacer(flex: 3),
              const SizedBox(height: 24),
              TextButton(
                onPressed: () {
                  setState(() => _signingIn = false);
                  unawaited(ref.read(accountProvider.notifier).cancel());
                },
                style: TextButton.styleFrom(
                  foregroundColor: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
                child: const Text('取消'),
              ),
            ],
          ),
        ),
      );
    }
    final theme = Theme.of(context);
    return OnboardingScaffold(
      children: <Widget>[
        const Spacer(),
        const OnboardingHeader(
          icon: Icons.person_outline,
          title: '连接 DeepSeek',
          message: '用账号登录一次，不需要 API Key',
        ),
        const SizedBox(height: 24),
        const AccountFacts(),
        if (state.failure case final failure?) ...<Widget>[
          const SizedBox(height: 14),
          SignInFailureCard(failure: failure),
        ],
        const Spacer(flex: 2),
        const SizedBox(height: 24),
        WhaleFilled(label: '登录 DeepSeek 账号', onPressed: _signIn),
        const SizedBox(height: 10),
        OutlinedButton(
          onPressed: () => Navigator.of(context).push(
            MaterialPageRoute<void>(builder: (_) => const ApiKeyPage()),
          ),
          style: OutlinedButton.styleFrom(
            minimumSize: const Size.fromHeight(48),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
          ),
          child: const Text('用 API Key'),
        ),
        const SizedBox(height: 10),
        // 第三个选项：连已有的 dsh web。上面两个只解决「账号」（余额 / API Key），
        // 不解决 dsh web 的 401——那是「带 token 的地址换 cookie」，必须单独一条路。
        OutlinedButton.icon(
          onPressed: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => DshServicePage(onDone: widget.onDone),
            ),
          ),
          icon: const Icon(Icons.dns_outlined, size: 18),
          label: const Text('连到已有的 DSH 服务'),
          style: OutlinedButton.styleFrom(
            minimumSize: const Size.fromHeight(48),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
          ),
        ),
        const SizedBox(height: 6),
        Row(
          children: <Widget>[
            Expanded(
              child: TextButton(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(builder: (_) => const ApiKeyPage()),
                ),
                style: TextButton.styleFrom(foregroundColor: theme.colorScheme.onSurfaceVariant),
                child: const Text('其他服务商'),
              ),
            ),
            Expanded(
              child: TextButton(
                onPressed: widget.onDone,
                style: TextButton.styleFrom(foregroundColor: theme.colorScheme.onSurfaceVariant),
                child: const Text('跳过（稍后在 设置 › 主机 里填）'),
              ),
            ),
          ],
        ),
      ],
    );
  }
}
