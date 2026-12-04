import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../pages/hosts/hosts_page.dart';
import '../pages/settings/settings_page.dart';
import '../theme/whale_theme.dart';
import '../web/web_session_provider.dart';
import '../widgets/settings_widgets.dart';

/// 网页加载失败时的原生页。
///
/// 为什么必须有：dsh web 没跑起来时 WebView 只是一块空白，而鲸盒的原生入口
/// （设置、主机）此前都挂在网页里——用户会被困在白屏上，连「去设置里改端口」
/// 都做不到。这一页把三条出口直接摆出来：重试、设置、主机。
///
/// 与 401 的 [AuthErrorView] 分开：那是「服务在，但要认证」，这是「压根连不上」，
/// 两件事的修法完全不同。
class ConnectionErrorView extends ConsumerWidget {
  const ConnectionErrorView({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final session = ref.watch(webSessionProvider);
    final reason = session.errorText ?? '没有响应';

    return Material(
      color: theme.scaffoldBackgroundColor,
      child: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              const SizedBox(height: 16),
              Center(
                child: Container(
                  width: 72,
                  height: 72,
                  decoration: BoxDecoration(
                    color: WhalePalette.warning.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: const Icon(
                    Icons.cloud_off_outlined,
                    size: 32,
                    color: WhalePalette.warning,
                  ),
                ),
              ),
              const SizedBox(height: 18),
              Text(
                '连不上 dsh web',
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
              const SizedBox(height: 18),
              WhaleCard(
                dividers: false,
                children: <Widget>[
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
                    child: Text(
                      '鲸盒不内置 Linux 运行时。这台机器上要先有 dsh web 在跑：\n'
                      '· 电脑上执行 dsh web，再用「主机」连过去\n'
                      '· 开发机连真机：adb reverse tcp:3080 tcp:3080\n'
                      '· 手机本地：dsh 装在 Termux 里并保持运行',
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontSize: 13,
                        height: 1.7,
                        color: theme.colorScheme.onSurface.withValues(alpha: 0.68),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              WhalePrimaryButton(
                label: '重试',
                onPressed: () => session.reload(),
              ),
              const SizedBox(height: 10),
              Row(
                children: <Widget>[
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: () => Navigator.of(context).push(
                        MaterialPageRoute<void>(builder: (_) => const SettingsPage()),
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
}
