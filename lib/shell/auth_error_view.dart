import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/whale_prefs.dart';
import '../pages/hosts/hosts_page.dart';
import '../pages/settings/settings_page.dart';
import '../theme/whale_theme.dart';
import '../web/web_session_provider.dart';
import '../widgets/settings_widgets.dart';

/// 网页 401/403 时的原生兜底页。
///
/// 主路径不是「粘 token」：dsh web 的认证靠一张签名 cookie，第一次在 App 内
/// 网页里登录（deepseek-account）或打开一次带 token 的地址之后就持久化了，
/// 以后冷启动直接进。所以这一页只在「自动获取失败」时出现，且必须先说清
/// 失败原因，再给三条出口：重试自动获取 / 网页登录 / 手动填写（高级）。
class AuthErrorView extends ConsumerWidget {
  const AuthErrorView({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final session = ref.watch(webSessionProvider);
    final reason = session.authDetail ?? session.errorText ?? '本地服务要求重新认证';

    return Material(
      color: theme.scaffoldBackgroundColor,
      child: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              const SizedBox(height: 24),
              Center(
                child: Container(
                  width: 72,
                  height: 72,
                  decoration: BoxDecoration(
                    color: WhalePalette.accent.withValues(alpha: 0.10),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: const Icon(
                    Icons.key_off_outlined,
                    size: 32,
                    color: WhalePalette.accent,
                  ),
                ),
              ),
              const SizedBox(height: 20),
              Text(
                // 401 不等于「获取失败」：服务已经就绪，只差认证一次（dsh-go 从来不会
                // 把这一状态说成失败，它自己拉起 dsh web 并抓 token，用户全程无感）。
                '服务已就绪，需要认证一次',
                textAlign: TextAlign.center,
                style: theme.textTheme.headlineSmall?.copyWith(
                  fontSize: 22,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 1.6,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                reason,
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall?.copyWith(
                  fontSize: 12.5,
                  height: 1.5,
                  fontFamily: 'monospace',
                  color: theme.colorScheme.onSurface.withValues(alpha: 0.5),
                ),
              ),
              const SizedBox(height: 20),
              WhaleCard(
                dividers: false,
                children: <Widget>[
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
                    child: Text(
                      '鲸盒先试着用上次的会话直接进。失败常见于：服务刚重启、'
                      '端口变了、cookie 被清掉。第一次只需要在这里认证一次，'
                      '之后冷启动不会再来这一页。',
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontSize: 13.5,
                        height: 1.6,
                        color: theme.colorScheme.onSurface.withValues(alpha: 0.66),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 18),
              WhalePrimaryButton(
                label: '重试自动获取',
                onPressed: () => session.reload(),
              ),
              const SizedBox(height: 10),
              OutlinedButton.icon(
                onPressed: () => _webLogin(context, ref),
                icon: const Icon(Icons.login_outlined, size: 18),
                label: const Text('网页登录'),
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size.fromHeight(48),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(24),
                  ),
                ),
              ),
              const SizedBox(height: 6),
              TextButton(
                onPressed: () => _manualEntry(context, ref, reason),
                child: Text(
                  '高级：手动填写入口地址',
                  style: TextStyle(
                    fontSize: 13,
                    color: theme.colorScheme.onSurface.withValues(alpha: 0.45),
                  ),
                ),
              ),
              const SizedBox(height: 6),
              // 认证页也要能进设置与主机：否则服务地址写错时，用户连改端口的地方都没有。
              Row(
                children: <Widget>[
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: () => Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => const SettingsPage(),
                        ),
                      ),
                      icon: const Icon(Icons.tune_outlined, size: 18),
                      label: const Text('设置'),
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size.fromHeight(46),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(24),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: () => Navigator.of(context).push(
                        MaterialPageRoute<void>(builder: (_) => const HostsPage()),
                      ),
                      icon: const Icon(Icons.lan_outlined, size: 18),
                      label: const Text('主机'),
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size.fromHeight(46),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(24),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _webLogin(BuildContext context, WidgetRef ref) async {
    final prefs = ref.read(whalePrefsProvider);
    if (prefs == null) return;
    await ref.read(webSessionProvider).loadExternal('${prefs.origin}/?login=1');
  }

  /// 高级：粘贴或手填一次性入口地址。留在最后，不做主路径。
  Future<void> _manualEntry(
    BuildContext context,
    WidgetRef ref,
    String reason,
  ) async {
    final controller = TextEditingController();
    final result = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('入口地址'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Text(
              'dsh web 启动时会打印一条带 token 的完整地址。粘进来打开一次即可，'
              '之后 cookie 会接管。',
              style: Theme.of(dialogContext).textTheme.bodySmall?.copyWith(height: 1.5),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: controller,
              minLines: 2,
              maxLines: 4,
              autocorrect: false,
              decoration: const InputDecoration(
                hintText: 'http://127.0.0.1:3080/?token=…',
              ),
            ),
            if (reason.isNotEmpty) ...<Widget>[
              const SizedBox(height: 8),
              Text(
                '当前失败原因：$reason',
                style: Theme.of(dialogContext).textTheme.bodySmall?.copyWith(
                      fontSize: 11.5,
                      color: Theme.of(dialogContext).colorScheme.error,
                    ),
              ),
            ],
          ],
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () async {
              final data = await Clipboard.getData(Clipboard.kTextPlain);
              final text = (data?.text ?? '').trim();
              if (text.startsWith('http')) controller.text = text;
            },
            child: const Text('从剪贴板粘贴'),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('打开'),
          ),
        ],
      ),
    );

    if (result != true) return;
    final text = controller.text.trim();
    if (!text.startsWith('http://') && !text.startsWith('https://')) return;
    final prefs = ref.read(whalePrefsProvider);
    prefs?.bootUrl = text;
    if (prefs != null && prefs.lastUrl.isEmpty) prefs.lastUrl = text;
    await ref.read(webSessionProvider).loadExternal(text);
    if (context.mounted) {
      // 手动入口之后，若还是 401，用户可以直接去设置里看诊断。
      Navigator.of(context).push(
        MaterialPageRoute<void>(builder: (_) => const SettingsPage()),
      );
    }
  }
}

/// 一个小徽标：显示「当前是 401 状态」。
class AuthBadge extends StatelessWidget {
  const AuthBadge({super.key});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: WhalePalette.warning.withValues(alpha: 0.16),
        borderRadius: BorderRadius.circular(8),
      ),
      child: const Text(
        '未认证',
        style: TextStyle(fontSize: 11, color: WhalePalette.warning),
      ),
    );
  }
}
