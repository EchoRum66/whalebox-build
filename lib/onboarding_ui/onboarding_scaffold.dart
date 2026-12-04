import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../tavern_ui/theme/motion.dart' show AppMotion;
import '../tavern_ui/theme/shapes.dart' show AppShape;
import '../tavern_ui/theme/squircle.dart' show Squircle;
import 'backdrop.dart';

/// 一页在流程里的位置；[OnboardingScaffold] 把它画成顶栏那条细步骤条。
///
/// 照 dsh-go `ui/onboarding/onboarding_scaffold.dart` 的 `OnboardingProgress`：
/// 由 `OnboardingFlow` 提供，单独打开的页面（设置里改 API Key）没有它。
class OnboardingProgress extends InheritedWidget {
  const OnboardingProgress({
    super.key,
    required this.step,
    required this.steps,
    this.since,
    this.pending = false,
    this.onRemote,
    required super.child,
  });

  /// 1 起的当前步。
  final int step;
  final int steps;

  /// 这一步开始的时间：只在刚进来那次动画，页内换子页不再重播。
  final DateTime? since;

  /// 本机运行环境正在后台准备（首启时）：底部留一行进度胶囊。
  final bool pending;

  /// 准备失败时去远程主机的路。
  final VoidCallback? onRemote;

  static OnboardingProgress? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<OnboardingProgress>();

  @override
  bool updateShouldNotify(OnboardingProgress oldWidget) =>
      step != oldWidget.step ||
      steps != oldWidget.steps ||
      pending != oldWidget.pending ||
      onRemote != oldWidget.onRemote;
}

/// 首启各页共用的外框：背景、安全区、440dp 阅读栏、顶栏 56dp（返回键 12 进 + 居中步骤条）、
/// 底部可选的进度胶囊位。与 dsh-go 的同名件一致（`maxWidth: 440`、`EdgeInsets.fromLTRB(24,0,24,20)`、
/// `SizedBox(height: 56)`、`capsuleBottom = 12`）。
class OnboardingScaffold extends StatelessWidget {
  const OnboardingScaffold({super.key, required this.children, this.leading, this.showProgress = true});

  final List<Widget> children;

  /// 左上角常驻件（返回键）。
  final Widget? leading;

  /// 自己画安装进度的页（大光晕那种）关掉底部的胶囊。
  final bool showProgress;

  static const capsuleBottom = 12.0;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final progress = OnboardingProgress.maybeOf(context);
    final keyboardUp = MediaQuery.viewInsetsOf(context).bottom > 0;
    final capsule = showProgress && (progress?.pending ?? false) && !keyboardUp;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness:
            theme.brightness == Brightness.dark ? Brightness.light : Brightness.dark,
      ),
      child: AppBackdrop(
        child: Scaffold(
          backgroundColor: Colors.transparent,
          body: SafeArea(
            // 宽度上限放在 IntrinsicHeight 外面：固有高度按传入宽度量，
            // 拿平板全宽去量换行文本会低估高度、把列撑破（dsh-go 同款注释）。
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 440),
                child: Column(
                  children: <Widget>[
                    SizedBox(
                      height: 56,
                      width: double.infinity,
                      child: Stack(
                        alignment: Alignment.center,
                        children: <Widget>[
                          if (progress != null)
                            OnboardingStepBar(
                              step: progress.step,
                              steps: progress.steps,
                              animate: progress.since != null &&
                                  DateTime.now().difference(progress.since!) <
                                      const Duration(milliseconds: 400),
                            ),
                          if (leading case final Widget w) Positioned(left: 12, child: w),
                        ],
                      ),
                    ),
                    Expanded(
                      child: LayoutBuilder(
                        builder: (context, constraints) => SingleChildScrollView(
                          child: ConstrainedBox(
                            constraints: BoxConstraints(minHeight: constraints.maxHeight),
                            child: IntrinsicHeight(
                              child: Padding(
                                padding: const EdgeInsets.fromLTRB(24, 0, 24, 20),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.stretch,
                                  children: children,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                    if (capsule)
                      Padding(
                        key: const ValueKey<String>('setup-capsule-slot'),
                        padding: const EdgeInsets.only(bottom: capsuleBottom),
                        child: Center(child: SetupProgressCapsule(onRemote: progress!.onRemote)),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 顶栏那条分段进度条：一格一步，走过的填满，当前那格进场时填进来，其余是淡轨。
class OnboardingStepBar extends StatelessWidget {
  const OnboardingStepBar({super.key, required this.step, required this.steps, this.animate = true});

  final int step;
  final int steps;
  final bool animate;

  static const width = 120.0;
  static const height = 3.0;
  static const gap = 6.0;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final track = scheme.onSurface.withValues(alpha: scheme.brightness == Brightness.dark ? 0.14 : 0.10);
    Widget segment(double fill) => ClipRRect(
          borderRadius: BorderRadius.circular(height),
          child: SizedBox(
            height: height,
            child: Stack(
              fit: StackFit.expand,
              children: <Widget>[
                ColoredBox(color: track),
                FractionallySizedBox(
                  alignment: AlignmentDirectional.centerStart,
                  widthFactor: fill,
                  child: ColoredBox(color: scheme.primary),
                ),
              ],
            ),
          ),
        );
    final reduced = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    return Semantics(
      label: '第 $step 步，共 $steps 步',
      child: SizedBox(
        width: width,
        child: Row(
          children: <Widget>[
            for (var i = 1; i <= steps; i++) ...<Widget>[
              if (i > 1) const SizedBox(width: gap),
              Expanded(
                child: i < step
                    ? segment(1)
                    : i > step
                        ? segment(0)
                        : TweenAnimationBuilder<double>(
                            tween: Tween<double>(begin: animate && !reduced ? 0 : 1, end: 1),
                            duration: AppMotion.slow,
                            curve: AppMotion.enter,
                            builder: (context, t, _) => segment(t),
                          ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// 页与页之间横向淡入淡出（前进从右来，后退从左来），每个 child 要带自己的 key。
class OnboardingSwitcher extends StatelessWidget {
  const OnboardingSwitcher({super.key, required this.child, this.forward = true});

  final Widget child;
  final bool forward;

  static const _drift = 24.0;

  @override
  Widget build(BuildContext context) {
    final current = child.key;
    final reduced = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    if (reduced) return child;
    return AnimatedSwitcher(
      duration: AppMotion.standard,
      switchInCurve: AppMotion.enter,
      switchOutCurve: AppMotion.exit,
      transitionBuilder: (child, animation) {
        final incoming = child.key == current;
        final from = (incoming == forward ? 1 : -1) * _drift;
        return AnimatedBuilder(
          animation: animation,
          builder: (context, inner) => Transform.translate(
            offset: Offset(from * (1 - animation.value), 0),
            child: Opacity(opacity: animation.value, alwaysIncludeSemantics: incoming, child: inner),
          ),
          child: child,
        );
      },
      child: child,
    );
  }
}

/// 表单步骤的页头：一块方形图标底、标题、一行说明。
class OnboardingHeader extends StatelessWidget {
  const OnboardingHeader({super.key, required this.icon, required this.title, this.message});

  final IconData icon;
  final String title;
  final String? message;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        DecoratedBox(
          decoration: ShapeDecoration(color: scheme.primaryContainer, shape: Squircle.border(AppShape.md)),
          child: SizedBox.square(
            dimension: 52,
            child: Icon(icon, size: 26, color: scheme.onPrimaryContainer),
          ),
        ),
        const SizedBox(height: 22),
        Text(title, style: theme.textTheme.headlineMedium),
        if (message case final String m) ...<Widget>[
          const SizedBox(height: 6),
          Text(m, style: theme.textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant)),
        ],
      ],
    );
  }
}

/// 一条事实行：20dp 线图标 + 一行字。
class OnboardingFact extends StatelessWidget {
  const OnboardingFact({super.key, required this.icon, required this.text, this.color});

  final IconData icon;
  final String text;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        children: <Widget>[
          Icon(icon, size: 20, color: color ?? theme.colorScheme.onSurfaceVariant),
          const SizedBox(width: 14),
          Expanded(
            child: Text(text, style: theme.textTheme.bodyMedium?.copyWith(color: color)),
          ),
        ],
      ),
    );
  }
}

/// 底部那条「正在准备本机运行环境」的胶囊。
///
/// dsh-go 的这一个是 `setup_progress.dart` 里的完整件（依赖 runtime_state / runtime_bridge /
/// progress_halo，百余行）。鲸盒的本机引擎是外部 `dsh web`，App 内不跑安装流程，
/// 所以这里只保留它的形状与语义：一句状态 + 失败时去远程主机的出口。
class SetupProgressCapsule extends StatelessWidget {
  const SetupProgressCapsule({super.key, this.onRemote});

  final VoidCallback? onRemote;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 8, 8, 8),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest.withValues(alpha: 0.72),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: scheme.outlineVariant.withValues(alpha: 0.5)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          SizedBox(
            width: 14,
            height: 14,
            child: CircularProgressIndicator(strokeWidth: 2, color: scheme.primary),
          ),
          const SizedBox(width: 10),
          Text('正在准备本机运行环境', style: theme.textTheme.labelLarge),
          if (onRemote != null) ...<Widget>[
            const SizedBox(width: 6),
            TextButton(onPressed: onRemote, child: const Text('用远程主机')),
          ],
        ],
      ),
    );
  }
}
