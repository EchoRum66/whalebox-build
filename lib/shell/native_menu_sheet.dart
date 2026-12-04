import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../pages/about/about_page.dart';
import '../pages/hosts/hosts_page.dart';
import '../pages/market/market_page.dart';
import '../pages/settings/settings_page.dart';
import '../pages/tavern/tavern_page.dart';
import '../theme/whale_theme.dart';

/// 原生功能面板（底部 sheet）。
///
/// 形态上的取舍：dsh-go 用左侧抽屉，鲸盒用底部面板。理由是手机单手可达的
/// 区域在屏幕下半，抽屉要伸到左上角；而且抽屉会和网页自己的侧栏视觉打架
/// （两个都从左边出来）。底部面板只在原生层存在，网页 DOM 一个节点都不多。
///
/// 四项的顺序按「常用 → 不常用」排：
///   1 App 设置（账号、能力授权、外观）
///   2 主机（本机 / 远程）
///   3 插件市场
///   4 酒馆
class NativeMenuSheet extends ConsumerWidget {
  const NativeMenuSheet({super.key});

  /// 弹出面板。返回后网页状态不变（不 reload、不丢会话）。
  static Future<void> show(BuildContext context) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      backgroundColor: Theme.of(context).scaffoldBackgroundColor,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (_) => const NativeMenuSheet(),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);

    void open(Widget page) {
      Navigator.of(context).pop(); // 先关面板
      Navigator.of(context).push(
        MaterialPageRoute<void>(builder: (_) => page),
      );
    }

    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 0, 14, 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.fromLTRB(6, 0, 6, 10),
              child: Row(
                children: <Widget>[
                  Container(
                    width: 34,
                    height: 34,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(10),
                      gradient: const LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: <Color>[WhalePalette.brand, WhalePalette.accent],
                      ),
                    ),
                    child: const Icon(Icons.water_outlined, color: Colors.white, size: 19),
                  ),
                  const SizedBox(width: 10),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        '鲸盒',
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                          letterSpacing: 1.2,
                        ),
                      ),
                      Text(
                        '原生能力 · 网页是主界面',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurface.withValues(alpha: 0.5),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            _Tile(
              icon: Icons.tune_outlined,
              title: 'App 设置',
              subtitle: '账号与余额 · 能力授权 · 外观与启动',
              onTap: () => open(const SettingsPage()),
            ),
            _Tile(
              icon: Icons.dns_outlined,
              title: '主机',
              subtitle: '本机 / 远程 · 局域网、SSH、DSH Remote',
              onTap: () => open(const HostsPage()),
            ),
            _Tile(
              icon: Icons.storefront_outlined,
              title: '插件市场',
              subtitle: '搜索、分类、安装与启用',
              onTap: () => open(const MarketPage()),
            ),
            _Tile(
              icon: Icons.local_bar_outlined,
              title: '酒馆',
              subtitle: '角色卡、世界书、与角色对话',
              onTap: () => open(const TavernPage()),
            ),
            const SizedBox(height: 4),
            Padding(
              padding: const EdgeInsets.fromLTRB(6, 4, 6, 0),
              child: Row(
                children: <Widget>[
                  Expanded(
                    child: Text(
                      '面板只在原生层，网页会话不受影响。',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurface.withValues(alpha: 0.42),
                      ),
                    ),
                  ),
                  TextButton(
                    onPressed: () => open(const AboutPage()),
                    child: const Text('关于'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 面板里的一行。最小高度 60，整行可点。
class _Tile extends StatelessWidget {
  const _Tile({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.45),
        borderRadius: BorderRadius.circular(16),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
            child: Row(
              children: <Widget>[
                Container(
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(
                    color: theme.colorScheme.primary.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(11),
                  ),
                  child: Icon(icon, size: 20, color: theme.colorScheme.primary),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        title,
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurface.withValues(alpha: 0.52),
                        ),
                      ),
                    ],
                  ),
                ),
                Icon(
                  Icons.chevron_right_outlined,
                  size: 20,
                  color: theme.colorScheme.onSurface.withValues(alpha: 0.3),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
