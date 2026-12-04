/// 引导第四步「想让鲸盒帮你做哪些事」（照 dsh-go `access_step.dart` +
/// `access_pick_page` / `access_walk` / `access_summary_page` 的三段式）。
///
/// 三段与 dsh-go 一致：
/// ```
///  pick      ▣ 想让鲸盒帮你做哪些事 → 勾选 → 「开启所选」/「跳过」
///  walk      一项一屏：计数「2 / 5」、为什么需要、去哪儿开、回来后自动回读
///  summary  「还有 1 项没开」+ 每项最终状态 + 「继续」
/// ```
///
/// 能力本身用鲸盒自己的 `CapabilityService`（read / request /
/// openSystemSettings）：dsh-go 那套 AccessItem/AccessDriver 绑的是它的
/// PhoneA11yService 与 vendor 判断，鲸盒的能力层已经等价。
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/capabilities.dart';
import '../theme/whale_theme.dart';
import '../widgets/settings_widgets.dart';
import 'onboarding_scaffold.dart';
import 'runtime_choice.dart' show WhaleFilled;

class AccessStepPage extends ConsumerStatefulWidget {
  const AccessStepPage({super.key, required this.onDone});

  final VoidCallback onDone;

  @override
  ConsumerState<AccessStepPage> createState() => _AccessStepPageState();
}

/// 三段的当前位置。
enum _Phase { pick, walk, summary }

class _AccessStepPageState extends ConsumerState<AccessStepPage> {
  static const List<WhaleCapability> _catalogue = <WhaleCapability>[
    WhaleCapability.camera,
    WhaleCapability.photos,
    WhaleCapability.files,
    WhaleCapability.microphone,
    WhaleCapability.notifications,
    WhaleCapability.overlay,
    WhaleCapability.accessibility,
  ];

  _Phase _phase = _Phase.pick;
  final Set<WhaleCapability> _picked = <WhaleCapability>{};
  final Set<WhaleCapability> _skipped = <WhaleCapability>{};
  final Map<WhaleCapability, CapabilityStatus> _status = <WhaleCapability, CapabilityStatus>{};
  List<WhaleCapability> _order = const <WhaleCapability>[];
  int _index = 0;
  bool _busy = false;
  bool _reading = true;

  /// 刚去系统设置回来、还没回读到「已开启」的项：显示「在那一页打开了吗？」。
  bool _awaitedTrip = false;

  late final _lifecycle = AppLifecycleListener(onResume: _onResume);

  CapabilityService get _service => ref.read(capabilityServiceProvider);

  @override
  void initState() {
    super.initState();
    unawaited(_readAll());
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  Future<void> _readAll() async {
    final next = <WhaleCapability, CapabilityStatus>{};
    for (final cap in _catalogue) {
      next[cap] = await _service.read(cap);
    }
    if (!mounted) return;
    setState(() {
      _status
        ..clear()
        ..addAll(next);
      // 已经授权的项不再出现在 walk 里：不能让人对着「已允许」再点一次。
      _picked.removeWhere((cap) => next[cap]?.granted == true);
      _reading = false;
    });
  }

  Future<void> _onResume() async {
    if (_phase != _Phase.walk) return;
    final cap = _order.isEmpty ? null : _order[_index.clamp(0, _order.length - 1)];
    if (cap == null) return;
    final status = await _service.read(cap);
    if (!mounted) return;
    setState(() {
      _status[cap] = status;
      if (status.granted) {
        _awaitedTrip = false;
      }
    });
    if (status.granted) {
      // 给一眼「已开启」再走下一项。
      await Future<void>.delayed(const Duration(milliseconds: 550));
      if (mounted) _advance();
    }
  }

  void _startWalk() {
    final order = _catalogue.where(_picked.contains).toList(growable: false);
    setState(() {
      _order = order.isEmpty ? const <WhaleCapability>[] : order;
      _index = 0;
      _phase = order.isEmpty ? _Phase.summary : _Phase.walk;
    });
  }

  void _advance() {
    if (_index + 1 >= _order.length) {
      setState(() => _phase = _Phase.summary);
      return;
    }
    setState(() {
      _index += 1;
      _awaitedTrip = false;
    });
  }

  Future<void> _open(WhaleCapability cap) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final status = await _service.request(cap);
      if (!mounted) return;
      setState(() {
        _status[cap] = status;
        // 悬浮窗/无障碍只能跳系统设置，request 不会立刻给结果。
        _awaitedTrip = !status.granted && (cap == WhaleCapability.overlay || cap == WhaleCapability.accessibility);
      });
      if (status.granted) {
        await Future<void>.delayed(const Duration(milliseconds: 550));
        if (mounted) _advance();
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _openSettings(WhaleCapability cap) async {
    await _service.openSystemSettings(cap);
    if (mounted) setState(() => _awaitedTrip = true);
  }

  @override
  Widget build(BuildContext context) {
    final page = switch (_phase) {
      _Phase.pick => _pick(context),
      _Phase.walk => _walk(context),
      _Phase.summary => _summary(context),
    };
    return OnboardingSwitcher(child: KeyedSubtree(key: ValueKey<_Phase>(_phase), child: page));
  }

  // ── pick ─────────────────────────────────────────────────────────────────

  Widget _pick(BuildContext context) {
    final theme = Theme.of(context);
    return OnboardingScaffold(
      children: <Widget>[
        const Spacer(),
        const OnboardingHeader(
          icon: Icons.shield_outlined,
          title: '想让鲸盒帮你做哪些事',
          message: '选好后逐项开启，现在跳过也行',
        ),
        const SizedBox(height: 28),
        if (_reading)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 24),
            child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
          )
        else
          WhaleCard(
            children: <Widget>[
              for (final cap in _catalogue)
                _FeatureRow(
                  capability: cap,
                  selected: _picked.contains(cap),
                  granted: _status[cap]?.granted ?? false,
                  supported: _status[cap]?.supported ?? true,
                  onTap: () => setState(() {
                    if (_picked.contains(cap)) {
                      _picked.remove(cap);
                    } else {
                      _picked.add(cap);
                    }
                  }),
                ),
            ],
          ),
        const Spacer(flex: 2),
        const SizedBox(height: 24),
        WhaleFilled(label: '开启所选', onPressed: _picked.isEmpty ? null : _startWalk),
        const SizedBox(height: 6),
        TextButton(
          onPressed: widget.onDone,
          style: TextButton.styleFrom(
            foregroundColor: theme.colorScheme.onSurface.withValues(alpha: 0.55),
          ),
          child: const Text('跳过'),
        ),
      ],
    );
  }

  // ── walk ─────────────────────────────────────────────────────────────────

  Widget _walk(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final cap = _order[_index.clamp(0, _order.length - 1)];
    final info = CapabilityService.describe(cap);
    final status = _status[cap];
    final done = status?.granted ?? false;
    final needsSettings = cap == WhaleCapability.overlay || cap == WhaleCapability.accessibility;
    final skipped = _skipped.contains(cap);

    final String? note;
    Color? noteColor;
    if (done) {
      note = '已开启';
      noteColor = WhalePalette.accent;
    } else if (_awaitedTrip) {
      note = needsSettings ? '在那一页打开了吗？回来后这里会自动重读' : '在系统弹窗里允许了吗？';
    } else if (status?.permanent == true) {
      note = '已经被拒绝且不再询问，只能到系统设置里打开';
      noteColor = WhalePalette.warning;
    } else {
      note = null;
    }

    return OnboardingScaffold(
      children: <Widget>[
        const Spacer(),
        AccessHeader(
          icon: info.icon,
          title: info.title,
          message: info.purpose,
          counter: '${_index + 1} / ${_order.length}',
          done: done,
        ),
        const SizedBox(height: 6),
        Text(
          needsSettings
              ? (cap == WhaleCapability.overlay ? '在哪开：设置 › 应用 › 显示在其他应用上层' : '在哪开：设置 › 无障碍 › 鲸盒')
              : (status?.detail ?? ''),
          style: theme.textTheme.bodySmall?.copyWith(
            fontSize: 12.5,
            height: 1.5,
            color: scheme.onSurface.withValues(alpha: 0.45),
          ),
        ),
        const SizedBox(height: 14),
        // 这一行有位置，没有内容时也不跳。
        ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 21),
          child: note == null
              ? const SizedBox.shrink()
              : Text(
                  note,
                  style: theme.textTheme.bodyMedium?.copyWith(fontSize: 13.5, color: noteColor),
                ),
        ),
        const Spacer(flex: 2),
        const SizedBox(height: 24),
        if (!done) ...<Widget>[
          WhaleFilled(
            label: _busy ? '请稍候…' : (status?.permanent == true || needsSettings ? '去系统设置' : '去开启'),
            loading: _busy,
            onPressed: () {
              if (status?.permanent == true || needsSettings) {
                unawaited(_openSettings(cap));
              } else {
                unawaited(_open(cap));
              }
            },
          ),
          const SizedBox(height: 6),
          Row(
            children: <Widget>[
              Expanded(
                child: TextButton(
                  onPressed: () => unawaited(_open(cap)),
                  style: TextButton.styleFrom(foregroundColor: scheme.onSurfaceVariant),
                  child: const Text('已经开了，重新检测'),
                ),
              ),
              Expanded(
                child: TextButton(
                  onPressed: () {
                    setState(() {
                      _skipped.add(cap);
                      _awaitedTrip = false;
                    });
                    _advance();
                  },
                  style: TextButton.styleFrom(foregroundColor: scheme.onSurfaceVariant),
                  child: const Text('跳过'),
                ),
              ),
            ],
          ),
        ] else
          WhaleFilled(label: '继续', onPressed: _advance),
        if (skipped) const SizedBox(height: 4),
      ],
    );
  }

  // ── summary ──────────────────────────────────────────────────────────────

  Widget _summary(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final items = _order.isEmpty ? const <WhaleCapability>[] : _order;
    final left = items.where((cap) => !(_status[cap]?.granted ?? false)).length;
    return OnboardingScaffold(
      children: <Widget>[
        const Spacer(),
        OnboardingHeader(
          icon: left == 0 ? Icons.check_circle_outline : Icons.shield_outlined,
          title: left == 0 ? '都开好了' : '还有 $left 项没开',
          message: '随时可以在「设置 › 系统权限」补开',
        ),
        const SizedBox(height: 28),
        if (items.isEmpty)
          Text(
            '这一轮没有选任何能力。用到的时候鲸盒会再问你。',
            style: theme.textTheme.bodyMedium?.copyWith(
              fontSize: 13.5,
              height: 1.6,
              color: scheme.onSurface.withValues(alpha: 0.6),
            ),
          )
        else
          WhaleCard(
            children: <Widget>[
              for (final cap in items)
                WhaleRow(
                  icon: CapabilityService.describe(cap).icon,
                  title: CapabilityService.describe(cap).title,
                  subtitle: _skipped.contains(cap) ? '这次跳过了' : null,
                  trailingText: (_status[cap]?.granted ?? false) ? '已开启' : '未开启',
                  showArrow: false,
                  onTap: (_status[cap]?.granted ?? false)
                      ? null
                      : () => unawaited(_openSettings(cap)),
                ),
            ],
          ),
        const Spacer(flex: 2),
        const SizedBox(height: 24),
        WhaleFilled(label: '继续', onPressed: widget.onDone),
      ],
    );
  }
}

/// 页头：52 的图标块（开了就变对勾）、可选计数、标题、一句为什么。
class AccessHeader extends StatelessWidget {
  const AccessHeader({
    super.key,
    required this.icon,
    required this.title,
    this.message,
    this.counter,
    this.done = false,
  });

  final IconData icon;
  final String title;
  final String? message;
  final String? counter;
  final bool done;

  static const double tile = 52;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Row(
          children: <Widget>[
            Container(
              width: tile,
              height: tile,
              decoration: BoxDecoration(
                color: scheme.primary.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(14),
              ),
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 200),
                child: Icon(
                  done ? Icons.check : icon,
                  key: ValueKey<bool>(done),
                  size: 26,
                  color: WhalePalette.accent,
                ),
              ),
            ),
            const Spacer(),
            if (counter != null)
              Text(
                counter!,
                style: theme.textTheme.labelLarge?.copyWith(
                  fontSize: 12.5,
                  fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
                  color: scheme.onSurface.withValues(alpha: 0.45),
                ),
              ),
          ],
        ),
        const SizedBox(height: 22),
        Text(
          title,
          style: theme.textTheme.headlineMedium?.copyWith(fontSize: 24, fontWeight: FontWeight.w600),
        ),
        if (message != null) ...<Widget>[
          const SizedBox(height: 6),
          Text(
            message!,
            style: theme.textTheme.bodyMedium?.copyWith(
              fontSize: 13.5,
              height: 1.55,
              color: scheme.onSurfaceVariant,
            ),
          ),
        ],
      ],
    );
  }
}

/// 一项能力：图标 + 标题 + 需求 + 勾选框。
class _FeatureRow extends StatelessWidget {
  const _FeatureRow({
    required this.capability,
    required this.selected,
    required this.granted,
    required this.supported,
    required this.onTap,
  });

  final WhaleCapability capability;
  final bool selected;
  final bool granted;
  final bool supported;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final info = CapabilityService.describe(capability);
    return MergeSemantics(
      child: Semantics(
        checked: selected || granted,
        child: InkWell(
          onTap: supported ? onTap : null,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
            child: Row(
              children: <Widget>[
                Container(
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(
                    color: scheme.onSurface.withValues(alpha: 0.05),
                    borderRadius: BorderRadius.circular(11),
                  ),
                  child: Icon(info.icon, size: 19, color: scheme.onSurfaceVariant),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        info.title,
                        style: theme.textTheme.bodyLarge?.copyWith(
                          fontSize: 15,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                      const SizedBox(height: 1),
                      Text(
                        supported ? info.purpose : '本机不支持',
                        style: theme.textTheme.bodySmall?.copyWith(
                          fontSize: 12,
                          height: 1.4,
                          color: scheme.onSurface.withValues(alpha: 0.5),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                AnimatedSwitcher(
                  duration: const Duration(milliseconds: 140),
                  child: Icon(
                    (selected || granted) ? Icons.check_box : Icons.check_box_outline_blank,
                    key: ValueKey<bool>(selected || granted),
                    size: 22,
                    color: (selected || granted) ? WhalePalette.accent : scheme.onSurface.withValues(alpha: 0.35),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
