/// 引导第四步「想让鲸盒帮你做哪些事」——照 dsh-go 的
/// `onboarding/access_step.dart` + `access/access_pick_page.dart` +
/// `access/access_walk.dart` + `access/access_summary_page.dart` 三段式整套搬。
///
/// ```
///   pick      ▣ 想让鲸盒帮你做哪些事
///             读写手机里的文件 / 桌宠与悬浮窗 / 手机操控 / 后台持续运行 / 语音输入
///             「开启所选」/「跳过」
///   walk      逐项开启：标题 · 为什么 · 当前状态 · 「去开启」·「跳过」
///             项数由「功能 → 权限」映射算出来，不写死
///   summary   「还有 N 项没开」+ 每项最终状态 + 「继续」
/// ```
///
/// 勾「手机操控」先过披露再选确认方式，勾「读写手机里的文件」先过风险提示；
/// 拒绝则勾选框保持空（dsh-go `access_pick_page.dart:65-111`）。
///
/// 相机与相册不在这里单独出现——它们是被「读写手机里的文件」覆盖的权限。
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/capabilities.dart';
import '../core/whale_prefs.dart';
import '../theme/whale_theme.dart';
import '../widgets/settings_widgets.dart';
import '../onboarding/access_model.dart';
import 'access_sheets.dart';
import 'onboarding_scaffold.dart';
import 'runtime_choice.dart' show WhaleFilled;

class AccessStepPage extends ConsumerStatefulWidget {
  const AccessStepPage({super.key, required this.onDone});

  final VoidCallback onDone;

  @override
  ConsumerState<AccessStepPage> createState() => _AccessStepPageState();
}

enum _Phase { pick, walk, summary }

class _AccessStepPageState extends ConsumerState<AccessStepPage>
    with WidgetsBindingObserver {
  static final CapabilityService _caps = CapabilityService();
  static final WhaleAccessDriver _driver = WhaleAccessDriver(_caps);

  _Phase _phase = _Phase.pick;

  final Set<AccessFeature> _picked = <AccessFeature>{};

  /// 勾手机操控时选的确认方式（`each` / `always`）。
  String? _phoneMode;

  /// 用户按「跳过」的项。
  final Set<AccessItem> _skipped = <AccessItem>{};

  /// 厂商开关里「去过并说设好了」的项——系统读不到，只能记着。
  final Set<AccessItem> _visited = <AccessItem>{};

  AccessReadings _readings = const AccessReadings();
  List<AccessItem> _items = const <AccessItem>[];
  int _index = 0;
  bool _busy = false;

  /// 每次「去开启」都 +1，回来后按次数判断「又失败了一次」。
  final Map<AccessItem, int> _tries = <AccessItem, int>{};

  /// 去过本应用的系统信息页（「允许受限制的设置」那一趟）。
  bool _appInfoVisited = false;

  /// 第一次去无障碍时空开关是灰的（被「受限制的设置」挡着）。
  bool _wasRestricted = false;

  /// 无障碍那一项现在该提示到第几步；不该提示时为 null。
  int? get _restrictedStepHere => restrictedStep(
        mayNeed: mayNeedRestrictedSettings(_readings.sdk),
        tried: (_tries[AccessItem.accessibility] ?? 0) > 0,
        wasRestricted: _wasRestricted,
        appInfoVisited: _appInfoVisited,
      );

  Future<void> _openAppInfo() async {
    setState(() => _busy = true);
    final ok = await _driver.openAppInfo();
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (ok) _appInfoVisited = true;
    });
    if (!ok) _toast('没能打开应用信息，请在系统设置 › 应用里找「鲸盒」');
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_refresh());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // 从系统设置回来：重新读一遍，开好了就自动往前走（dsh-go 同一套）。
    if (state == AppLifecycleState.resumed && _phase != _Phase.pick) {
      unawaited(_refresh(thenAdvance: true));
    }
  }

  Future<void> _refresh({bool thenAdvance = false}) async {
    try {
      final readings = await _driver.read();
      if (!mounted) return;
      setState(() {
        _readings = readings;
        final picked = _picked;
        if (picked.isNotEmpty) _items = accessWalk(picked, readings.vendor);
      });
      if (thenAdvance && _phase == _Phase.walk) _advanceIfSettled();
    } catch (_) {
      // 读不到就保持上一次的读数：宁可显示旧状态，也不把界面清空。
    }
  }

  // ── pick ─────────────────────────────────────────────────────────────────

  Future<void> _toggle(AccessFeature feature) async {
    if (_busy) return;
    if (_picked.contains(feature)) {
      if (feature == AccessFeature.phone) _phoneMode = null;
      setState(() => _picked.remove(feature));
      return;
    }
    setState(() => _busy = true);
    try {
      final bool ok;
      if (feature == AccessFeature.phone) {
        // 显著披露 → 确认方式。任一步被关掉，勾选框保持空。
        ok = await showPhoneDisclosure(context) &&
            await _choosePhoneMode();
      } else if (feature == AccessFeature.files) {
        ok = await confirmFilesRisk(context);
      } else {
        ok = true;
      }
      if (ok && mounted) {
        setState(() => _picked.add(feature));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<bool> _choosePhoneMode() async {
    if (!mounted) return false;
    final mode = await showPhoneModeSheet(context);
    if (mode == null) return false;
    _phoneMode = mode;
    return true;
  }

  void _startWalk() {
    final items = accessWalk(_picked, _readings.vendor);
    setState(() {
      _items = items;
      _index = 0;
      _phase = items.isEmpty ? _Phase.summary : _Phase.walk;
    });
    // 确认方式落进偏好：设置页的「确认方式」读的就是这个键。
    final prefs = ref.read(whalePrefsProvider);
    if (prefs != null && _phoneMode != null) prefs.a11yConfirm = _phoneMode!;
  }

  // ── walk ─────────────────────────────────────────────────────────────────

  AccessItem? get _current =>
      _items.isEmpty ? null : _items[_index.clamp(0, _items.length - 1)];

  String _stateOf(AccessItem item) {
    final state = accessStateOf(item, _readings, _visited);
    return switch (state) {
      AccessState.on => 'on',
      AccessState.off => 'off',
      AccessState.visited => 'visited',
      AccessState.unknown => 'unknown',
      null => 'unknown',
    };
  }

  bool _settled(AccessItem item) => _stateOf(item) == 'on' || _stateOf(item) == 'visited';

  Future<void> _openCurrent() async {
    final item = _current;
    if (item == null) return;
    final again = (_tries[item] ?? 0) > 0;
    setState(() => _busy = true);
    final ok = await _driver.open(item, again: again);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _tries[item] = (_tries[item] ?? 0) + 1;
      // 去了无障碍还是没开：多半就是被「受限制的设置」挡着。
      if (item == AccessItem.accessibility && _stateOf(item) != 'on') {
        _wasRestricted = true;
      }
      // 厂商开关没有 API 可读：去过一次就记成「已去设置」，由用户自己确认。
      if (item.vendor) _visited.add(item);
    });
    if (!ok) {
      _toast('没能打开系统设置，请在系统设置里手动打开');
    }
  }

  void _skipCurrent() {
    final item = _current;
    if (item == null) return;
    setState(() {
      _skipped.add(item);
      _advance();
    });
  }

  void _advance() {
    if (_index + 1 >= _items.length) {
      setState(() => _phase = _Phase.summary);
      return;
    }
    setState(() => _index += 1);
  }

  void _advanceIfSettled() {
    final item = _current;
    if (item == null) return;
    if (_settled(item)) _advance();
  }

  void _toast(String message) {
    ScaffoldMessenger.maybeOf(context)
      ?..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  // ── summary ──────────────────────────────────────────────────────────────

  List<AccessItem> get _visibleItems => <AccessItem>[
        for (final item in _items)
          if (accessStateOf(item, _readings, _visited) != null) item,
      ];

  // ── build ────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final page = switch (_phase) {
      _Phase.pick => _pick(context),
      _Phase.walk => _walk(context),
      _Phase.summary => _summary(context),
    };
    return OnboardingSwitcher(
      child: KeyedSubtree(key: ValueKey<_Phase>(_phase), child: page),
    );
  }

  Widget _pick(BuildContext context) {
    final theme = Theme.of(context);
    final features = accessFeaturesFor();
    return OnboardingScaffold(
      children: <Widget>[
        const Spacer(),
        const OnboardingHeader(
          icon: Icons.shield_outlined,
          title: '想让鲸盒帮你做哪些事',
          message: '选好后逐项开启',
        ),
        const SizedBox(height: 28),
        WhaleCard(
          children: <Widget>[
            for (final feature in features)
              _FeatureRow(
                feature: feature,
                selected: _picked.contains(feature),
                busy: _busy,
                onTap: () => unawaited(_toggle(feature)),
                extra: feature == AccessFeature.voice && _readings.metered == true
                    ? '当前是移动数据，下载会消耗流量'
                    : null,
              ),
          ],
        ),
        const Spacer(flex: 2),
        const SizedBox(height: 24),
        WhaleFilled(
          label: '开启所选',
          onPressed: _picked.isEmpty ? null : _startWalk,
        ),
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

  Widget _walk(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final item = _current;
    final total = _items.length;
    final state = item == null ? 'unknown' : _stateOf(item);
    final settled = item != null && _settled(item);
    return OnboardingScaffold(
      children: <Widget>[
        const Spacer(),
        if (item != null)
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Row(
                children: <Widget>[
                  Container(
                    width: 52,
                    height: 52,
                    decoration: BoxDecoration(
                      color: settled
                          ? const Color(0xFF3C9A82).withValues(alpha: 0.14)
                          : scheme.primary.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: Icon(
                      settled ? Icons.check : accessItemIcon(item.name),
                      size: 26,
                      color: settled ? const Color(0xFF3C9A82) : scheme.primary,
                    ),
                  ),
                  const Spacer(),
                  Text(
                    '${_index + 1} / $total',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: scheme.onSurface.withValues(alpha: 0.5),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 18),
              Text(
                _itemTitle(item, _readings.vendor),
                style: theme.textTheme.headlineSmall?.copyWith(fontSize: 24, height: 1.3),
              ),
              const SizedBox(height: 8),
              Text(
                _itemWhy(item),
                style: theme.textTheme.bodyMedium?.copyWith(
                  height: 1.6,
                  color: scheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 18),
              Container(
                padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
                decoration: BoxDecoration(
                  color: accessStateColor(state, scheme).withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Row(
                  children: <Widget>[
                    Icon(
                      settled ? Icons.check_circle : Icons.info_outline,
                      size: 18,
                      color: accessStateColor(state, scheme),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        _walkHint(item, state),
                        style: theme.textTheme.bodySmall?.copyWith(
                          height: 1.5,
                          color: accessStateColor(state, scheme),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              // Android 13+ 侧载：无障碍开关是灰的，得先放行「受限制的设置」。
              // 三步照 dsh-go `access_walk.dart` 的 RestrictedSettingsGuide。
              if (item == AccessItem.accessibility && !settled)
                if (_restrictedStepHere case final step?) ...<Widget>[
                  const SizedBox(height: 14),
                  Container(
                    padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
                    decoration: BoxDecoration(
                      color: scheme.primary.withValues(alpha: 0.06),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Row(
                          children: <Widget>[
                            Icon(Icons.lock_outline, size: 16, color: scheme.primary),
                            const SizedBox(width: 8),
                            Text(
                              '先允许受限制的设置',
                              style: theme.textTheme.titleSmall?.copyWith(fontSize: 14),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        for (final (index, text) in <(int, String)>[
                          (1, '在无障碍里点一下「鲸盒手机操控」，出现「受限制的设置」时点确定'),
                          (2, '在应用信息里点右上角的三个点，选「允许受限制的设置」'),
                          (3, '回到无障碍，打开「鲸盒手机操控」'),
                        ])
                          Padding(
                            padding: const EdgeInsets.only(bottom: 4),
                            child: Text(
                              '${index == step ? '→ ' : ''}$index. $text',
                              style: theme.textTheme.bodySmall?.copyWith(
                                height: 1.55,
                                color: index == step
                                    ? scheme.primary
                                    : scheme.onSurface.withValues(alpha: 0.55),
                                fontWeight: index == step ? FontWeight.w600 : null,
                              ),
                            ),
                          ),
                        if (step < 3) ...<Widget>[
                          const SizedBox(height: 6),
                          Align(
                            alignment: Alignment.centerLeft,
                            child: OutlinedButton(
                              onPressed: _busy ? null : () => unawaited(_openAppInfo()),
                              style: OutlinedButton.styleFrom(
                                minimumSize: const Size.fromHeight(40),
                              ),
                              child: const Text('去应用信息'),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
            ],
          ),
        const Spacer(flex: 2),
        const SizedBox(height: 24),
        WhaleFilled(
          label: settled ? '已开启，继续' : ((_tries[item] ?? 0) > 0 ? '再去一次' : '去开启'),
          loading: _busy,
          onPressed: _busy
              ? null
              : (settled ? _advance : () => unawaited(_openCurrent())),
        ),
        const SizedBox(height: 6),
        Row(
          children: <Widget>[
            Expanded(
              child: TextButton(
                onPressed: _busy ? null : _skipCurrent,
                style: TextButton.styleFrom(foregroundColor: scheme.onSurfaceVariant),
                child: const Text('跳过'),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _summary(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final items = _visibleItems;
    final left = items.where((item) => !_settled(item)).length;
    return OnboardingScaffold(
      children: <Widget>[
        const Spacer(),
        OnboardingHeader(
          icon: left == 0 ? Icons.check_circle_outline : Icons.shield_outlined,
          title: left == 0 ? '都开好了' : '还有 $left 项没开',
          message: '随时可在「设置 › 系统权限」补开',
        ),
        const SizedBox(height: 28),
        if (items.isEmpty)
          Text(
            '这一轮没有需要开的权限。用到的时候鲸盒会再问你。',
            style: theme.textTheme.bodyMedium?.copyWith(
              height: 1.6,
              color: scheme.onSurface.withValues(alpha: 0.6),
            ),
          )
        else
          WhaleCard(
            children: <Widget>[
              for (final item in items)
                WhaleRow(
                  icon: accessItemIcon(item.name),
                  title: _itemTitle(item, _readings.vendor),
                  subtitle: _skipped.contains(item) ? '这次跳过了' : null,
                  showArrow: false,
                  trailingText: accessStateLabel(_stateOf(item)),
                  onTap: _settled(item)
                      ? null
                      : () => unawaited(_driver.open(item, again: true)),
                ),
            ],
          ),
        const Spacer(flex: 2),
        const SizedBox(height: 24),
        WhaleFilled(label: '继续', onPressed: widget.onDone),
      ],
    );
  }

  // ── 文案（取 dsh-go 的中文原文）─────────────────────────────────────────

  static String _featureTitle(AccessFeature feature) => switch (feature) {
        AccessFeature.files => '读写手机里的文件',
        AccessFeature.pet => '桌宠与悬浮窗',
        AccessFeature.phone => '手机操控',
        AccessFeature.background => '后台持续运行',
        AccessFeature.voice => '语音输入',
      };

  static String _featureNeeds(AccessFeature feature) => switch (feature) {
        AccessFeature.files => '需要文件访问权限',
        AccessFeature.pet => '需要悬浮窗权限',
        AccessFeature.phone => '需要无障碍和通知权限',
        AccessFeature.background => '任务跑完通知你，需要通知和后台权限',
        AccessFeature.voice => '需要麦克风权限',
      };

  static IconData _featureIcon(AccessFeature feature) => switch (feature) {
        AccessFeature.files => Icons.folder_open_outlined,
        AccessFeature.pet => Icons.pets_outlined,
        AccessFeature.phone => Icons.touch_app_outlined,
        AccessFeature.background => Icons.battery_charging_full_outlined,
        AccessFeature.voice => Icons.mic_none_outlined,
      };

  static String _itemTitle(AccessItem item, String? vendor) => switch (item) {
        AccessItem.mic => '允许使用麦克风',
        AccessItem.storage => '允许访问文件',
        AccessItem.notifications => '允许通知',
        AccessItem.battery => '允许在后台运行',
        AccessItem.vendorBackground => switch (vendor) {
            'vivo' => '允许后台高耗电',
            'xiaomi' => '省电策略 · 无限制',
            'oppo' => '允许后台运行',
            _ => '应用启动管理',
          },
        AccessItem.autostart => '允许自启动',
        AccessItem.accessibility => '打开无障碍',
        AccessItem.popup => '允许后台弹出界面',
        AccessItem.overlay => '允许显示在其他应用上层',
      };

  static String _itemWhy(AccessItem item) => switch (item) {
        AccessItem.mic => '语音输入要用到',
        AccessItem.storage => '让 AI 读写相册、下载和文档',
        AccessItem.notifications => '任务跑完、需要确认时提醒你',
        AccessItem.battery => '切到别的 App 时任务照常跑',
        AccessItem.vendorBackground => '锁屏或切走后，不被系统断网、清理',
        AccessItem.autostart => '被系统清理后能自己恢复',
        AccessItem.accessibility => '手机操控靠它看屏幕、点按',
        AccessItem.popup => '手机操控做完能回到鲸盒',
        AccessItem.overlay => '宠物才能出现在别的 App 上',
      };

  /// walk 页那一行状态：厂商开关没有 API 可读，只按「去过」说话。
  String _walkHint(AccessItem item, String state) => switch (state) {
        'on' => '已开启',
        'visited' => '已去过设置页。设好了就点「已开启，继续」',
        'off' => (_tries[item] ?? 0) > 0 ? '还没开启。在那一页打开了吗？' : '还没开启',
        _ => item.vendor ? '这个开关系统读不到，去那一页设好后回来' : '去系统设置里打开它',
      };
}

/// pick 页的一行功能。
class _FeatureRow extends StatelessWidget {
  const _FeatureRow({
    required this.feature,
    required this.selected,
    required this.busy,
    required this.onTap,
    this.extra,
  });

  final AccessFeature feature;
  final bool selected;
  final bool busy;
  final VoidCallback onTap;
  final String? extra;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return InkWell(
      onTap: busy ? null : onTap,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
        child: Row(
          children: <Widget>[
            Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(
                color: scheme.primary.withValues(alpha: 0.10),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(
                _AccessStepPageState._featureIcon(feature),
                size: 20,
                color: scheme.primary,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    _AccessStepPageState._featureTitle(feature),
                    style: theme.textTheme.titleSmall?.copyWith(fontSize: 15),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    _AccessStepPageState._featureNeeds(feature),
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                      height: 1.45,
                    ),
                  ),
                  if (extra != null) ...<Widget>[
                    const SizedBox(height: 2),
                    Text(
                      extra!,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: WhalePalette.warning,
                        height: 1.45,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            Icon(
              selected ? Icons.check_box : Icons.check_box_outline_blank,
              size: 22,
              color: selected ? scheme.primary : scheme.onSurface.withValues(alpha: 0.35),
            ),
          ],
        ),
      ),
    );
  }
}

/// `_FeatureRow` 在同一个库里，直接借 state 的私有静态文案方法。
