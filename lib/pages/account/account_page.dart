/// 账号页：DeepSeek 账号（头像 / 余额两组 / 去充值 / 用量明细 / API Key / 退出）。
///
/// 结构与文案照 dsh-go `ui/account/account_page.dart`（截图对齐的那一页）：
///
/// ```
/// 顶部      返回圆钮 + 右侧刷新圆钮 + 大标题「账号」
/// 账号卡    圆形头像 + 邮箱 + 「已登录」
/// 分组「余额」
///           左右两列：充值余额 / 赠送余额
///           大号金额 ¥16.23
///           两个按钮：「去充值」+「用量明细」
///           小字「账号模型的费用从余额中扣除」
/// 分组「API Key」
///           钥匙图标 + DeepSeek API Key + sk-…bdc3 + 箭头
/// 底部      「退出登录」（红色，居中）
/// ```
///
/// 数据来源是引擎的 `account/*`（见 `lib/account/`）。读不到一律显示「—」，
/// 不显示 0——0 是一个具体结论，没有依据时不能画出来。
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../account/account_api.dart';
import '../../account/account_state.dart';
import '../../core/secrets.dart';
import '../../core/whale_prefs.dart';
import '../../theme/whale_theme.dart';
import '../../widgets/settings_widgets.dart';
import '../settings/ai_pages.dart' show ApiKeyPage;
import 'account_widgets.dart';
import 'deepseek_login_page.dart';
import 'top_up_page.dart';

class AccountPage extends ConsumerStatefulWidget {
  const AccountPage({super.key});

  @override
  ConsumerState<AccountPage> createState() => _AccountPageState();
}

class _AccountPageState extends ConsumerState<AccountPage> {
  static const Secrets _secrets = Secrets();
  late final AppLifecycleListener _lifecycle;
  String _apiKey = '';
  bool _keyLoaded = false;

  /// 从 Platform 页（充值/用量）回来时要重读余额。
  bool _awaitingReturn = false;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onResume: _onResume);
    unawaited(_loadKey());
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final controller = ref.read(accountProvider.notifier);
      final state = ref.read(accountProvider);
      if (!state.connected) unawaited(controller.refreshState());
    });
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  Future<void> _loadKey() async {
    final key = await _secrets.readDeepSeekKey();
    if (!mounted) return;
    setState(() {
      _apiKey = key.trim();
      _keyLoaded = true;
    });
  }

  void _onResume() {
    ref.read(accountProvider.notifier).noteAppResumed();
    if (_awaitingReturn) {
      _awaitingReturn = false;
      _refresh();
    }
  }

  void _refresh() {
    ref.invalidate(accountBalanceProvider);
    unawaited(ref.read(accountProvider.notifier).refreshState());
    unawaited(ref.read(accountProvider.notifier).refreshProfile());
  }

  Future<void> _signIn() async {
    final origin = ref.read(whalePrefsProvider)?.origin ?? 'http://127.0.0.1:3080';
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
    switch (result) {
      case SignInResult.success:
        _toast('已登录 DeepSeek 账号');
        _refresh();
      case SignInResult.cancelled:
      case SignInResult.failed:
        break;
    }
  }

  Future<void> _openPlatform(String? url, {required String title}) async {
    if (url == null || url.isEmpty) {
      _toast('引擎没有给出这个地址');
      return;
    }
    _awaitingReturn = true;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => AccountPlatformPage(title: title, url: url, onClosed: _refresh),
      ),
    );
  }

  Future<void> _signOut() async {
    final running = await ref.read(accountProvider.notifier).hasRunningAccountTasks();
    if (!mounted) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('退出登录'),
        content: Text(
          switch (running) {
            true => '还有在跑的账号任务，退出会把它们取消。继续吗？',
            false => '退出会删掉这台引擎里的 DeepSeek 授权。API Key 不受影响，随时可以再登录。',
            null => '读不到在跑的任务。退出会删掉这台引擎里的 DeepSeek 授权。',
          },
        ),
        actions: <Widget>[
          TextButton(onPressed: () => Navigator.pop(dialog, false), child: const Text('取消')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: WhalePalette.danger),
            onPressed: () => Navigator.pop(dialog, true),
            child: const Text('退出'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      await ref.read(accountProvider.notifier).signOut();
      if (!mounted) return;
      _toast('已退出登录');
    } catch (error) {
      if (!mounted) return;
      _toast('退出失败：$error');
    }
  }

  void _toast(String text) {
    ScaffoldMessenger.maybeOf(context)
      ?..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final state = ref.watch(accountProvider);
    final balance = ref.watch(accountBalanceProvider);
    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          tooltip: '返回',
          onPressed: () => Navigator.of(context).maybePop(),
          icon: const Icon(Icons.arrow_back_outlined),
        ),
        title: Text(
          '账号',
          style: theme.textTheme.headlineSmall?.copyWith(fontSize: 24, fontWeight: FontWeight.w600),
        ),
        actions: <Widget>[
          IconButton(
            tooltip: '刷新',
            onPressed: _refresh,
            icon: const Icon(Icons.refresh_outlined, size: 21),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 32),
        children: <Widget>[
          const SizedBox(height: 6),
          if (!state.connected) ...<Widget>[
            Padding(
              padding: const EdgeInsets.fromLTRB(WhaleMetrics.gutter, 4, WhaleMetrics.gutter, 0),
              child: _EngineHint(
                signedIn: state.signedIn,
                failure: state.failure,
                phase: state.phase,
                onRefresh: _refresh,
              ),
            ),
            const SizedBox(height: 12),
          ],
          if (state.signingIn)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: WhaleMetrics.gutter),
              child: SignInProgressPane(state: state),
            )
          else ...<Widget>[
            // ── 账号卡 ──────────────────────────────────────
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: WhaleMetrics.gutter),
              child: WhaleCard(
                dividers: false,
                children: <Widget>[
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
                    child: Row(
                      children: <Widget>[
                        WhaleAccountAvatar(profile: state.profile, size: 52),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              Text(
                                state.signedIn
                                    ? (state.profile?.displayName ?? 'DeepSeek 账号')
                                    : 'DeepSeek 账号',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.titleMedium?.copyWith(
                                  fontSize: 17,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              const SizedBox(height: 3),
                              Text(
                                state.signedIn
                                    ? ((state.profile?.contact ?? '').trim().isEmpty
                                          ? '已登录'
                                          : state.profile!.contact!)
                                    : (state.profileFailed ? '账号信息暂时读不到' : '未登录'),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.bodySmall?.copyWith(
                                  fontSize: 12.5,
                                  color: scheme.onSurface.withValues(alpha: 0.58),
                                ),
                              ),
                            ],
                          ),
                        ),
                        if (state.signedIn)
                          IconButton(
                            tooltip: '刷新',
                            onPressed: _refresh,
                            icon: const Icon(Icons.refresh_outlined, size: 20),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),

            // ── 余额 ────────────────────────────────────────
            const WhaleGroupTitle('余额'),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: WhaleMetrics.gutter),
              child: WhaleCard(
                dividers: false,
                children: <Widget>[
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
                    child: balance.when(
                      data: (value) => _Wallets(balance: value),
                      loading: () => const _Wallets(balance: null),
                      error: (_, _) => _WalletUnavailable(
                        onRetry: () => ref.invalidate(accountBalanceProvider),
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 14),
                    child: Row(
                      children: <Widget>[
                        Expanded(
                          child: FilledButton(
                            onPressed: state.signedIn ? () => _openPlatform(state.links?.topUpUrl, title: '充值') : null,
                            style: FilledButton.styleFrom(
                              minimumSize: const Size.fromHeight(44),
                              backgroundColor: WhalePalette.accent,
                            ),
                            child: const Text('去充值'),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: OutlinedButton(
                            onPressed: state.signedIn ? () => _openPlatform(state.links?.usageUrl, title: '用量明细') : null,
                            style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(44)),
                            child: const Text('用量明细'),
                          ),
                        ),
                      ],
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
                    child: Text(
                      '账号模型的费用从余额中扣除',
                      style: theme.textTheme.bodySmall?.copyWith(
                        fontSize: 12,
                        color: scheme.onSurface.withValues(alpha: 0.45),
                      ),
                    ),
                  ),
                ],
              ),
            ),

            // ── API Key ─────────────────────────────────────
            const WhaleGroupTitle('API Key'),
            WhaleCard(
              children: <Widget>[
                WhaleRow(
                  icon: Icons.key_outlined,
                  iconColor: const Color(0xFFC08A3E),
                  title: 'DeepSeek API Key',
                  subtitle: _keyLoaded
                      ? (_apiKey.isEmpty ? '未设置' : '只给原生页用，网页不读它')
                      : '读取中…',
                  trailingText: _keyLoaded && _apiKey.isNotEmpty ? maskApiKey(_apiKey) : null,
                  onTap: () async {
                    await Navigator.of(context).push(
                      MaterialPageRoute<void>(builder: (_) => const ApiKeyPage()),
                    );
                    unawaited(_loadKey());
                  },
                ),
              ],
            ),

            if (state.failure case final failure?) ...<Widget>[
              const SizedBox(height: 12),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: WhaleMetrics.gutter),
                child: SignInFailureCard(failure: failure),
              ),
            ],

            // ── 未登录：登录入口；已登录：退出 ─────────────────
            const SizedBox(height: 18),
            if (!state.signedIn)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: WhaleMetrics.gutter),
                child: Column(
                  children: <Widget>[
                    WhalePrimaryButton(label: '登录 DeepSeek 账号', onPressed: _signIn),
                    const SizedBox(height: 8),
                    Text(
                      '登录后余额、赠送额度和 API Key 都在这里显示。',
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodySmall?.copyWith(
                        fontSize: 12,
                        color: scheme.onSurface.withValues(alpha: 0.45),
                      ),
                    ),
                  ],
                ),
              )
            else
              Center(
                child: TextButton.icon(
                  onPressed: _signOut,
                  style: TextButton.styleFrom(foregroundColor: WhalePalette.danger),
                  icon: const Icon(Icons.logout_outlined, size: 19),
                  label: const Text('退出登录'),
                ),
              ),
          ],
        ],
      ),
    );
  }
}

/// 引擎不可用时的说明：账号页不能假装「未登录」，要说清热在哪。
class _EngineHint extends StatelessWidget {
  const _EngineHint({required this.signedIn, required this.failure, required this.phase, required this.onRefresh});

  final bool signedIn;
  final SignInFailure? failure;
  final AccountPhase phase;
  final VoidCallback onRefresh;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final text = switch (phase) {
      AccountPhase.unsupported => '这个引擎版本没有账号接口，先用 API Key。',
      _ => failure?.message ?? '还没连上引擎。本机 dsh web 起来后这里会自动读。',
    };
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
                child: Icon(Icons.info_outline, size: 20, color: WhalePalette.warning),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  text,
                  style: theme.textTheme.bodySmall?.copyWith(
                    fontSize: 12.5,
                    height: 1.55,
                    color: theme.colorScheme.onSurface.withValues(alpha: 0.7),
                  ),
                ),
              ),
              TextButton(onPressed: onRefresh, child: const Text('重试')),
            ],
          ),
        ),
      ],
    );
  }
}

/// 充值余额 / 赠送余额两列；[balance] 为 null 时画「—」。
class _Wallets extends StatelessWidget {
  const _Wallets({required this.balance});

  final AccountBalance? balance;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final amountStyle = theme.textTheme.headlineSmall?.copyWith(
      fontSize: 26,
      fontWeight: FontWeight.w600,
      height: 1.25,
      fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
    );
    Widget stat(String label, List<String>? lines) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          label,
          style: theme.textTheme.bodySmall?.copyWith(
            fontSize: 12,
            color: scheme.onSurface.withValues(alpha: 0.55),
          ),
        ),
        const SizedBox(height: 4),
        if (lines == null)
          Text('—', style: amountStyle?.copyWith(color: scheme.onSurface.withValues(alpha: 0.35)))
        else
          for (final line in lines)
            Text(line, maxLines: 1, overflow: TextOverflow.ellipsis, style: amountStyle),
      ],
    );
    final b = balance;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Expanded(child: stat('充值余额', b == null ? null : walletLines(b.recharge))),
        const SizedBox(width: 16),
        Expanded(child: stat('赠送余额', b == null ? null : walletLines(b.bonus))),
      ],
    );
  }
}

class _WalletUnavailable extends StatelessWidget {
  const _WalletUnavailable({required this.onRetry});

  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      children: <Widget>[
        Expanded(
          child: Text(
            '余额读不到（Platform 没回应，或者还没登录）',
            style: theme.textTheme.bodySmall?.copyWith(
              fontSize: 12.5,
              color: theme.colorScheme.onSurface.withValues(alpha: 0.6),
            ),
          ),
        ),
        TextButton(onPressed: onRetry, child: const Text('重试')),
      ],
    );
  }
}
