import 'package:flutter/material.dart';

import '../onboarding_ui/backdrop.dart';
import '../onboarding_ui/onboarding_scaffold.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:permission_handler/permission_handler.dart';

import '../core/capabilities.dart';
import '../core/whale_prefs.dart';
import '../theme/whale_theme.dart';
import '../widgets/settings_widgets.dart';

/// 启动方式。引导第二屏选的就是这个（三项照 dsh-go：本机 / 远程主机 / 和角色聊天）。
enum SetupMode {
  /// 本机跑 dsh（手机上的 Termux，或开发机 adb reverse 过来的）。
  local,

  /// 连远程主机（局域网 / SSH / DSH Remote）。
  remote,

  /// 主要用来和角色聊天：冷启动直接进酒馆。
  tavern,
}

/// 首次配置流程，三屏。
///
/// 设计上和设置页共用 [WhaleCard] / [WhaleRow] 那套排版，避免"引导里一个样、
/// 设置里另一个样"。三屏的顺序是刻意的：先建立信任（这是什么），再让人选
/// 运行方式（决定后面要什么），最后才要权限（有上下文才愿意给）。
class OnboardingFlow extends ConsumerStatefulWidget {
  const OnboardingFlow({super.key, required this.onFinished});

  final VoidCallback onFinished;

  @override
  ConsumerState<OnboardingFlow> createState() => _OnboardingFlowState();
}

class _OnboardingFlowState extends ConsumerState<OnboardingFlow> {
  final PageController _pages = PageController();
  int _index = 0;
  static const int _stepCount = 3;

  /// 本屏开始时间：步骤条只在刚进来那次填动画。
  DateTime? _since = DateTime.now();

  SetupMode? _mode;

  /// 第三屏里"勾了但还没申请"的能力。
  final Set<WhaleCapability> _selected = <WhaleCapability>{};
  final Map<WhaleCapability, CapabilityStatus> _status =
      <WhaleCapability, CapabilityStatus>{};
  bool _applying = false;

  static const List<WhaleCapability> _capabilities = <WhaleCapability>[
    WhaleCapability.camera,
    WhaleCapability.photos,
    WhaleCapability.files,
    WhaleCapability.microphone,
    WhaleCapability.notifications,
    WhaleCapability.overlay,
    WhaleCapability.accessibility,
  ];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _refreshStatus());
  }

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  Future<void> _refreshStatus() async {
    final service = ref.read(capabilityServiceProvider);
    for (final cap in _capabilities) {
      final status = await service.read(cap);
      if (!mounted) return;
      setState(() => _status[cap] = status);
    }
  }

  /// 把勾选的项一次性申请。跳设置类的能力（悬浮窗/无障碍）只能引导过去。
  ///
  /// 被拒绝的项必须做两件事：把开关弹回去（从 [_selected] 摘掉，值绑的是它），
  /// 以及给一条「去系统设置」的出口——只说「没权限」等于把用户留在原地。
  Future<void> _applySelected() async {
    if (_selected.isEmpty || _applying) {
      setState(() => _applying = true);
      try {
        await _refreshStatus();
      } finally {
        if (mounted) setState(() => _applying = false);
      }
      return;
    }
    setState(() => _applying = true);
    final service = ref.read(capabilityServiceProvider);
    final denied = <WhaleCapability>[];
    try {
      for (final cap in _capabilities) {
        if (!_selected.contains(cap)) continue;
        final status = await service.request(cap);
        if (!mounted) return;
        setState(() {
          _status[cap] = status;
          // 被拒了就把它从「勾选」里摘掉——开关绑的是这个集合，
          // 不摘的话用户看到的还是「开」，和真实状态对不上。
          if (!status.granted) _selected.remove(cap);
        });
        if (!status.granted && status.supported) denied.add(cap);
      }
    } finally {
      if (mounted) setState(() => _applying = false);
    }
    if (denied.isNotEmpty && mounted) _noticeDenied(denied);
  }

  void _noticeDenied(List<WhaleCapability> denied) {
    final names = denied
        .map((cap) => CapabilityService.describe(cap).title)
        .join('、');
    ScaffoldMessenger.maybeOf(context)
      ?..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text('$names 没开成。用到的时候会失败，可以现在去系统设置打开。'),
          action: SnackBarAction(
            label: '去系统设置',
            onPressed: () => openAppSettings(),
          ),
        ),
      );
  }

  void _next() {
    if (_index >= _stepCount - 1) {
      _finish();
      return;
    }
    _pages.nextPage(
      duration: const Duration(milliseconds: 260),
      curve: Curves.easeOutCubic,
    );
  }

  Future<void> _finish() async {
    final prefs = ref.read(whalePrefsProvider);
    if (prefs != null) {
      final mode = _mode ?? SetupMode.local;
      prefs.setupMode = mode.name;
      prefs.onboarded = true;
      // 选「和角色聊天」就把冷启动落点一起定好；之后可在设置里改。
      if (mode == SetupMode.tavern) prefs.startupTarget = 'tavern';
    }
    widget.onFinished();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    // 外框照 dsh-go 的 OnboardingScaffold：竖渐变背景 + 顶栏 56dp 里居中的分段步骤条。
    // 内容仍是鲸盒自己的三屏（欢迎 / 选方式 / 权限），底部按钮仍用 Positioned 锚住
    // ——那条注释里写过原因：放进 Column 或套 SafeArea 都会出现「看得见点不动」。
    return AppBackdrop(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        body: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: Column(
                children: <Widget>[
                  SizedBox(
                    height: 56,
                    width: double.infinity,
                    child: Center(
                      child: OnboardingStepBar(
                        step: _index + 1,
                        steps: _stepCount,
                        animate: _since != null &&
                            DateTime.now().difference(_since!) < const Duration(milliseconds: 400),
                      ),
                    ),
                  ),
                  Expanded(
                    child: PageView(
                      controller: _pages,
                      physics: const NeverScrollableScrollPhysics(),
                      onPageChanged: (index) => setState(() {
                        _index = index;
                        _since = DateTime.now();
                      }),
                      children: <Widget>[
                        _WelcomeStep(onStart: _next),
                        _ModeStep(
                          selected: _mode,
                          onSelect: (mode) => setState(() => _mode = mode),
                        ),
                        _PermissionStep(
                          capabilities: _capabilities,
                          status: _status,
                          selected: _selected,
                          onToggle: (cap, value) {
                            setState(() {
                              if (value) {
                                _selected.add(cap);
                              } else {
                                _selected.remove(cap);
                              }
                            });
                          },
                        ),
                      ],
                    ),
                  ),
                  // 底部按钮留在流里（不是 Positioned 浮层）：外框已经给了 440 列与安全区，
                  // 这里只补 12 的底距。之前那版 Positioned 是为了绕开 PageView 的命中问题，
                  // 现在按钮在 Column 末尾、不在 PageView 里，不存在那个坑。
                  Padding(
                    padding: const EdgeInsets.fromLTRB(24, 0, 24, 12),
                    child: _bottomActions(theme),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _bottomActions(ThemeData theme) {
    switch (_index) {
      case 1:
        return WhalePrimaryButton(
          label: '继续',
          enabled: _mode != null,
          onPressed: _next,
        );
      case 2:
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            WhalePrimaryButton(
              label: _applying ? '正在申请…' : '开启所选',
              enabled: !_applying,
              onPressed: _applySelected,
            ),
            const SizedBox(height: 8),
            // 用 TextButton 的自然高度，不再套 SizedBox：
            // 固定 44 高会把它的点击区压掉，出现「看得见点不动」。
            TextButton(
              onPressed: _applying ? null : _finish,
              style: TextButton.styleFrom(
                minimumSize: const Size.fromHeight(44),
                padding: const EdgeInsets.symmetric(vertical: 10),
              ),
              child: Text(
                '跳过',
                style: TextStyle(
                  fontSize: 15,
                  color: theme.colorScheme.onSurface.withValues(alpha: 0.55),
                ),
              ),
            ),
          ],
        );
      default:
        return const SizedBox.shrink();
    }
  }
}

// ─────────────────────────── 第一屏：欢迎 ───────────────────────────

class _WelcomeStep extends StatelessWidget {
  const _WelcomeStep({required this.onStart});

  final VoidCallback onStart;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: WhaleMetrics.gutter + 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          const Spacer(flex: 3),
          Center(
            child: Container(
              width: 132,
              height: 132,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(40),
                gradient: const LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: <Color>[WhalePalette.brand, WhalePalette.accent],
                ),
                boxShadow: <BoxShadow>[
                  BoxShadow(
                    color: WhalePalette.brand.withValues(alpha: 0.28),
                    blurRadius: 32,
                    offset: const Offset(0, 12),
                  ),
                ],
              ),
              child: const Icon(Icons.water_outlined, color: Colors.white, size: 66),
            ),
          ),
          const SizedBox(height: 32),
          Text(
            '鲸盒',
            textAlign: TextAlign.center,
            style: theme.textTheme.displaySmall?.copyWith(
              fontSize: 40,
              fontWeight: FontWeight.w600,
              letterSpacing: 4,
            ),
          ),
          const SizedBox(height: 12),
          Text(
            '把 DeepSeek Harness 装进口袋',
            textAlign: TextAlign.center,
            style: theme.textTheme.bodyLarge?.copyWith(
              fontSize: 17,
              height: 1.5,
              color: theme.colorScheme.onSurface.withValues(alpha: 0.66),
            ),
          ),
          const Spacer(flex: 4),
          WhalePrimaryButton(label: '开始', onPressed: onStart),
          const SizedBox(height: 16),
          Text(
            '鲸盒不会上传你的对话内容。网页、角色卡与会话历史都留在这台设备上，'
            '只有你在设置里主动配置的服务地址会收到请求。',
            textAlign: TextAlign.center,
            style: theme.textTheme.bodySmall?.copyWith(
              fontSize: 12,
              height: 1.6,
              color: theme.colorScheme.onSurface.withValues(alpha: 0.42),
            ),
          ),
          const SizedBox(height: 8),
        ],
      ),
    );
  }
}

// ─────────────────────────── 第二屏：选择方式 ───────────────────────────

class _ModeStep extends StatelessWidget {
  const _ModeStep({required this.selected, required this.onSelect});

  final SetupMode? selected;
  final ValueChanged<SetupMode> onSelect;

  static const Map<SetupMode, (String, String, String, IconData)> _specs =
      <SetupMode, (String, String, String, IconData)>{
    SetupMode.local: (
      '本机',
      '这台手机上已经在跑的 dsh',
      '不占额外空间 · 需要 dsh web 已在运行',
      Icons.phone_android_outlined,
    ),
    SetupMode.remote: (
      '远程主机',
      '局域网或 SSH 连到电脑上跑着的 dsh',
      '几乎不占存储 · 需要能连到那台机器',
      Icons.dns_outlined,
    ),
    SetupMode.tavern: (
      '和角色聊天',
      '冷启动直接进酒馆，网页随时可回',
      '角色卡与对话都存在这台手机上',
      Icons.local_bar_outlined,
    ),
  };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListView(
      padding: const EdgeInsets.fromLTRB(
        WhaleMetrics.gutter,
        20,
        WhaleMetrics.gutter,
        8,
      ),
      children: <Widget>[
        Text(
          '怎么用鲸盒',
          style: theme.textTheme.headlineSmall?.copyWith(
            fontSize: 22,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 8),
        Text(
          '随时可以在设置里改，这里只是选一个默认。',
          style: theme.textTheme.bodyMedium?.copyWith(
            fontSize: 14,
            height: 1.5,
            color: theme.colorScheme.onSurface.withValues(alpha: 0.6),
          ),
        ),
        const SizedBox(height: 20),
        ...SetupMode.values.map((mode) {
          final spec = _specs[mode]!;
          return Padding(
            padding: const EdgeInsets.only(bottom: WhaleMetrics.cardGap),
            child: _ModeCard(
              title: spec.$1,
              subtitle: spec.$2,
              hint: spec.$3,
              icon: spec.$4,
              selected: selected == mode,
              onTap: () => onSelect(mode),
            ),
          );
        }),
      ],
    );
  }
}

class _ModeCard extends StatelessWidget {
  const _ModeCard({
    required this.title,
    required this.subtitle,
    required this.hint,
    required this.icon,
    required this.selected,
    required this.onTap,
  });

  final String title;
  final String subtitle;
  final String hint;
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Material(
      color: scheme.surface,
      borderRadius: BorderRadius.circular(WhaleMetrics.heroCardRadius),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(WhaleMetrics.heroCardRadius),
            border: Border.all(
              color: selected ? scheme.primary : scheme.outlineVariant,
              width: selected ? 2 : 1,
            ),
          ),
          padding: const EdgeInsets.fromLTRB(14, 16, 14, 16),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: selected ? scheme.primary : scheme.primary.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(13),
                ),
                child: Icon(
                  icon,
                  size: 23,
                  color: selected ? Colors.white : scheme.primary,
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      title,
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontSize: 18,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      subtitle,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontSize: 13.5,
                        height: 1.5,
                        color: scheme.onSurface.withValues(alpha: 0.66),
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      hint,
                      style: theme.textTheme.bodySmall?.copyWith(
                        fontSize: 12,
                        height: 1.5,
                        color: scheme.onSurface.withValues(alpha: 0.45),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: _RadioDot(selected: selected),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _RadioDot extends StatelessWidget {
  const _RadioDot({required this.selected});

  final bool selected;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      width: 22,
      height: 22,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(
          color: selected ? scheme.primary : scheme.onSurface.withValues(alpha: 0.28),
          width: 2,
        ),
      ),
      child: selected
          ? Center(
              child: Container(
                width: 11,
                height: 11,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: scheme.primary,
                ),
              ),
            )
          : null,
    );
  }
}

// ─────────────────────────── 第三屏：权限 ───────────────────────────

class _PermissionStep extends StatelessWidget {
  const _PermissionStep({
    required this.capabilities,
    required this.status,
    required this.selected,
    required this.onToggle,
  });

  final List<WhaleCapability> capabilities;
  final Map<WhaleCapability, CapabilityStatus> status;
  final Set<WhaleCapability> selected;
  final void Function(WhaleCapability, bool) onToggle;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final already = status.values.where((s) => s.granted).length;
    return ListView(
      // 底部留出浮层按钮的高度，最后一项不会被盖住。
      padding: const EdgeInsets.fromLTRB(0, 20, 0, 180),
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: WhaleMetrics.gutter),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                '给鲸盒哪些能力',
                style: theme.textTheme.headlineSmall?.copyWith(
                  fontSize: 22,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                '勾选后点「开启所选」才会弹系统授权窗。现在跳过也行，'
                '用到的时候会再问你，没授权的能力会有明确提示。',
                style: theme.textTheme.bodyMedium?.copyWith(
                  fontSize: 14,
                  height: 1.55,
                  color: theme.colorScheme.onSurface.withValues(alpha: 0.65),
                ),
              ),
              if (already > 0) ...<Widget>[
                const SizedBox(height: 10),
                Text(
                  '已有 $already 项授权',
                  style: theme.textTheme.bodySmall?.copyWith(
                    fontSize: 12,
                    color: WhalePalette.accent,
                  ),
                ),
              ],
            ],
          ),
        ),
        const WhaleGroupTitle('按需开启', topGap: 20),
        WhaleCard(
          children: <Widget>[
            for (final cap in capabilities)
              WhaleRow(
                icon: CapabilityService.describe(cap).icon,
                title: CapabilityService.describe(cap).title,
                subtitle: <String>[
                  CapabilityService.describe(cap).purpose,
                  if (status[cap]?.supported == false) '（本机不支持）'
                  else if (status[cap]?.granted == true) '（已授权）',
                ].join(),
                switchValue: selected.contains(cap) || (status[cap]?.granted ?? false),
                switchEnabled: status[cap]?.supported ?? true,
                showArrow: false,
                onSwitchChanged: (value) => onToggle(cap, value),
              ),
          ],
        ),
      ],
    );
  }
}
