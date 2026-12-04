/// 设置页顶部那张账号卡（照 dsh-go 与用户给的三张截图对齐）。
///
/// ```
/// ┌──────────────────────────────────────────┐
/// │ (头像)  305******08@qq.com            ›  │
/// │         余额 ¥16.14                      │
/// ├──────────────────────────────────────────┤
/// │ ● 本机引擎 · 运行中 · DSH 0.2.2-rc.1  ›  │
/// └──────────────────────────────────────────┘
/// ```
///
/// 上半进账号页（余额 / 赠送额度 / 去充值 / 用量明细 / API Key / 退出），
/// 下半进本机引擎页。引擎版本读 `/api/version`，读不到显示「未知」，不写死。
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../account/account_api.dart';
import '../../account/account_state.dart';
import '../../core/engine_version.dart';
import '../../theme/whale_theme.dart';
import '../../web/web_session_provider.dart';
import '../../widgets/settings_widgets.dart';
import '../account/account_page.dart';
import 'about_pages.dart';

class WhaleAccountCard extends ConsumerWidget {
  const WhaleAccountCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final state = ref.watch(accountProvider);
    final balance = ref.watch(accountBalanceProvider);
    final session = ref.watch(webSessionProvider);
    final engine = ref.read(engineVersionProvider);

    final card = state.profile;
    final title = state.signedIn
        ? ((card?.contact?.trim().isNotEmpty ?? false)
              ? card!.contact!
              : (card?.displayName ?? 'DeepSeek 账号'))
        : 'DeepSeek 账号';
    final balanceText = state.signedIn
        ? balance.when(
            data: (value) => value == null
                ? '余额 —'
                : '余额 ${_headline(walletLines(value.recharge))}',
            loading: () => '余额 …',
            error: (_, _) => '余额 —',
          )
        : '未登录 · 点这里登录';

    final online = session.pageReady && !session.failed && !session.authRequired;
    final engineLabel = online
        ? '运行中'
        : (session.authRequired ? '需要认证' : (session.failed ? '未响应' : '连接中'));

    return WhaleCard(
      dividers: false,
      padding: EdgeInsets.zero,
      children: <Widget>[
        _CardRow(
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute<void>(builder: (_) => const AccountPage()),
          ),
          child: Row(
            children: <Widget>[
              _Avatar(profile: state.signedIn ? card : null),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodyLarge?.copyWith(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Row(
                      children: <Widget>[
                        Text(
                          balanceText,
                          style: theme.textTheme.bodySmall?.copyWith(
                            fontSize: 12.5,
                            color: state.signedIn
                                ? WhalePalette.accent
                                : scheme.onSurface.withValues(alpha: 0.55),
                          ),
                        ),
                        if (state.signedIn) ...<Widget>[
                          const SizedBox(width: 8),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                            decoration: BoxDecoration(
                              color: const Color(0xFF3C9A82).withValues(alpha: 0.14),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: const Text(
                              '已登录',
                              style: TextStyle(fontSize: 10.5, color: Color(0xFF3C9A82)),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ],
                ),
              ),
              _Chevron(),
            ],
          ),
        ),
        Divider(
          height: 0.6,
          thickness: 0.6,
          color: scheme.onSurface.withValues(alpha: 0.08),
        ),
        _CardRow(
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute<void>(builder: (_) => const LocalEnginePage()),
          ),
          child: Row(
            children: <Widget>[
              Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: online ? const Color(0xFF3C9A82) : WhalePalette.warning,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: ListenableBuilder(
                  listenable: engine,
                  builder: (context, _) => Text(
                    // 引擎版本来自 WebView 内带 cookie 的同源 fetch（/api/version）。
                    // 读不到就是「未知」——不拿鲸盒自己的版本号冒充。
                    '本机引擎 · $engineLabel · DSH ${engine.label}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      fontSize: 12,
                      color: scheme.onSurface.withValues(alpha: 0.55),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 6),
              _Chevron(),
            ],
          ),
        ),
      ],
    );
  }

  /// 副标题里只放第一个金额（多币种时其余留给账号页）。
  static String _headline(List<String> lines) => lines.isEmpty ? '—' : lines.first;
}

class _CardRow extends StatelessWidget {
  const _CardRow({required this.child, required this.onTap});

  final Widget child;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 13, 10, 13),
        child: child,
      ),
    );
  }
}

class _Chevron extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return Icon(
      Icons.chevron_right_outlined,
      size: 21,
      color: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.28),
    );
  }
}

class _Avatar extends StatelessWidget {
  const _Avatar({this.profile});

  final AccountProfile? profile;

  @override
  Widget build(BuildContext context) {
    final name = profile?.name?.trim() ?? '';
    final url = profile?.avatarUrl;
    final fallback = Container(
      width: 44,
      height: 44,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: WhalePalette.accent.withValues(alpha: 0.14),
      ),
      alignment: Alignment.center,
      child: name.isNotEmpty
          ? Text(
              String.fromCharCodes(name.runes.take(1)),
              style: const TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w600,
                color: WhalePalette.accent,
                height: 1,
              ),
            )
          : const Icon(Icons.water_drop_outlined, size: 21, color: WhalePalette.accent),
    );
    if (url == null || url.isEmpty) return fallback;
    return ClipOval(
      child: Image.network(
        url,
        width: 44,
        height: 44,
        fit: BoxFit.cover,
        gaplessPlayback: true,
        errorBuilder: (_, _, _) => fallback,
        loadingBuilder: (context, child, progress) => progress == null ? child : fallback,
      ),
    );
  }
}
