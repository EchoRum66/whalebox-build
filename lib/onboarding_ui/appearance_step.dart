/// 引导第三步「选择外观」（照 dsh-go `appearance_step.dart`）。
///
/// dsh-go 给的是「浅色 / 深色 / 跟随系统 + 六套调色板」，鲸盒的调色板是固定的
/// 深海蓝（0.1.7 起一屏只准一种蓝），所以这一屏只有三段式明暗选择，位置与
/// 措辞照 dsh-go：页头一块方形图标 + 标题 + 一行说明，卡片里是三选，底部
/// 「继续」。每个选择立刻生效，所以这一页本身就是预览；什么都不碰点继续就是
/// 默认值，因此没有单独的「跳过」。
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/whale_prefs.dart';
import '../theme/whale_theme.dart';
import '../widgets/settings_widgets.dart';
import 'onboarding_scaffold.dart';
import 'runtime_choice.dart' show WhaleFilled;

class AppearanceStepPage extends ConsumerWidget {
  const AppearanceStepPage({super.key, required this.onDone});

  final VoidCallback onDone;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final mode = ref.watch(themeModeProvider);
    final theme = Theme.of(context);
    return OnboardingScaffold(
      children: <Widget>[
        const Spacer(),
        const OnboardingHeader(
          icon: Icons.palette_outlined,
          title: '选择外观',
          message: '随时可以在设置里更改',
        ),
        const SizedBox(height: 28),
        WhaleCard(
          dividers: false,
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 14, 14, 14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  Row(
                    children: <Widget>[
                      for (final option in const <(ThemeMode, String, IconData)>[
                        (ThemeMode.light, '浅色', Icons.light_mode_outlined),
                        (ThemeMode.dark, '深色', Icons.dark_mode_outlined),
                        (ThemeMode.system, '跟随系统', Icons.brightness_auto_outlined),
                      ])
                        Expanded(
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 3),
                            child: _ModeChip(
                              label: option.$2,
                              icon: option.$3,
                              selected: mode == option.$1,
                              onTap: () => ref.read(themeModeProvider.notifier).select(option.$1),
                            ),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Text(
                    '深海蓝与线性图标是鲸盒固定的品牌色，这里只调明暗。',
                    style: theme.textTheme.bodySmall?.copyWith(
                      fontSize: 12,
                      height: 1.5,
                      color: theme.colorScheme.onSurface.withValues(alpha: 0.45),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        const Spacer(flex: 2),
        const SizedBox(height: 24),
        WhaleFilled(label: '继续', onPressed: onDone),
      ],
    );
  }
}

class _ModeChip extends StatelessWidget {
  const _ModeChip({required this.label, required this.icon, required this.selected, required this.onTap});

  final String label;
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          padding: const EdgeInsets.symmetric(vertical: 12),
          decoration: BoxDecoration(
            color: selected ? WhalePalette.accent.withValues(alpha: 0.12) : scheme.onSurface.withValues(alpha: 0.04),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: selected ? WhalePalette.accent : scheme.onSurface.withValues(alpha: 0.10),
              width: selected ? 1.6 : 1,
            ),
          ),
          child: Column(
            children: <Widget>[
              Icon(
                icon,
                size: 21,
                color: selected ? WhalePalette.accent : scheme.onSurface.withValues(alpha: 0.6),
              ),
              const SizedBox(height: 6),
              Text(
                label,
                style: theme.textTheme.bodySmall?.copyWith(
                  fontSize: 12.5,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                  color: selected ? WhalePalette.accent : scheme.onSurface.withValues(alpha: 0.7),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
