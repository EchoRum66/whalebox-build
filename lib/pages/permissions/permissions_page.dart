import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/capabilities.dart';

/// 手机权限与能力页。
///
/// 设计上的三条硬要求：
/// 1. 一进页面就查七项，但**不**弹任何系统弹窗——申请只发生在拨开关时。
/// 2. 从系统设置返回后必须立刻看到变化，所以监听 `resumed` 再全量刷新。
/// 3. 刷新不许整页白屏：首帧只有对应行的右侧在转圈，已有的数据保持可见。
///
/// 「关闭」开关是个谎言：Android 不允许应用自己收回已授出的权限。这里刻意
/// 不让开关拨过去（值始终跟真实状态走），而是弹一句解释 + 去设置的按钮。
class PermissionsPage extends ConsumerStatefulWidget {
  const PermissionsPage({super.key});

  @override
  ConsumerState<PermissionsPage> createState() => _PermissionsPageState();
}

class _PermissionsPageState extends ConsumerState<PermissionsPage>
    with WidgetsBindingObserver {
  final Map<WhaleCapability, CapabilityStatus> _status =
      <WhaleCapability, CapabilityStatus>{};

  /// 正在申请/跳转的能力，用于局部 loading。
  final Set<WhaleCapability> _pending = <WhaleCapability>{};

  /// 全量刷新中（顶部总览转圈），不清空 [_status]。
  bool _refreshing = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // 放到首帧之后：initState 里同步开通道会拖慢页面推入动画。
    WidgetsBinding.instance.addPostFrameCallback((_) => _refreshAll());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // 用户从系统设置回来：状态可能已经变了，立刻回读。
    if (state == AppLifecycleState.resumed) {
      _refreshAll();
    }
  }

  Future<void> _refreshAll() async {
    if (!mounted) return;
    setState(() => _refreshing = true);
    final service = ref.read(capabilityServiceProvider);
    final capabilities = WhaleCapability.values;
    final results = await Future.wait(
      capabilities.map((capability) => service.read(capability)),
    );
    if (!mounted) return;
    setState(() {
      for (var i = 0; i < capabilities.length; i++) {
        _status[capabilities[i]] = results[i];
      }
      _refreshing = false;
    });
  }

  /// 申请单项能力：只把这一行置忙，其余行不动。
  Future<void> _request(WhaleCapability capability) async {
    if (_pending.contains(capability)) return;
    setState(() => _pending.add(capability));
    final service = ref.read(capabilityServiceProvider);
    CapabilityStatus? result;
    try {
      result = await service.request(capability);
    } catch (error) {
      // 服务层理论上不抛，真抛了也只让这一行保持原样，不牵连整页。
      result = null;
      debugPrint('申请 ${capability.name} 失败：$error');
    }
    if (!mounted) return;
    setState(() {
      _pending.remove(capability);
      if (result != null) _status[capability] = result;
    });
    if (result != null && !result.granted) {
      _notice(capability, result);
    }
  }

  Future<void> _openSettings(WhaleCapability capability) async {
    await ref.read(capabilityServiceProvider).openSystemSettings(capability);
  }

  /// 拨到「关」：不撤销权限，解释原因并给出口。
  void _explainRevoke(WhaleCapability capability) {
    // Switch 是受控的，值没变会被拖回「开」；这里 setState 一次让回弹立刻发生。
    setState(() {});
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null) return;
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: const Text('系统不允许应用自己收回权限，请到设置里关闭'),
          action: SnackBarAction(
            label: '去系统设置',
            onPressed: () => _openSettings(capability),
          ),
        ),
      );
  }

  void _notice(WhaleCapability capability, CapabilityStatus status) {
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null) return;
    final title = CapabilityService.describe(capability).title;
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(
            status.permanent ? '$title被永久拒绝，只能到系统设置里打开' : '$title：${status.detail}',
          ),
          action: SnackBarAction(
            label: '去系统设置',
            onPressed: () => _openSettings(capability),
          ),
        ),
      );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final capabilities = WhaleCapability.values;
    final authorized = capabilities
        .where((capability) => _status[capability]?.granted ?? false)
        .length;

    return Scaffold(
      appBar: AppBar(title: const Text('手机权限与能力')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: <Widget>[
          _Summary(
            authorized: authorized,
            total: capabilities.length,
            refreshing: _refreshing,
          ),
          const SizedBox(height: 14),
          for (final capability in capabilities)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: _buildCard(theme, scheme, capability),
            ),
          const SizedBox(height: 6),
          Text(
            'Android 不允许应用自己收回权限；关闭开关只能去系统设置。'
            '深色/浅色主题切换后若状态没变，下拉或重进本页即可。',
            style: theme.textTheme.bodySmall?.copyWith(
              color: scheme.onSurfaceVariant.withValues(alpha: 0.8),
              height: 1.5,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCard(
    ThemeData theme,
    ColorScheme scheme,
    WhaleCapability capability,
  ) {
    final info = CapabilityService.describe(capability);
    final status = _status[capability];
    final busy = _pending.contains(capability);
    final granted = status?.granted ?? false;
    final supported = status?.supported ?? true;
    // 未授权的项整块降不透明度，让人一眼看出「这行还不能用」。
    final dimmed = status != null && !granted;

    return Card(
      margin: EdgeInsets.zero,
      elevation: 0,
      color: scheme.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: scheme.outlineVariant),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 8, 12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Opacity(
              opacity: dimmed ? 0.45 : 1,
              child: Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  color: scheme.primary.withValues(alpha: granted ? 0.14 : 0.08),
                  borderRadius: BorderRadius.circular(13),
                ),
                child: Icon(
                  info.icon,
                  size: 22,
                  color: scheme.primary,
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Row(
                    children: <Widget>[
                      Flexible(
                        child: Opacity(
                          opacity: dimmed ? 0.6 : 1,
                          child: Text(
                            info.title,
                            style: theme.textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ),
                      if (status != null && !granted) ...<Widget>[
                        const SizedBox(width: 8),
                        _StatusBadge(
                          label: supported ? '未授权' : '不支持',
                          color: scheme.error,
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 3),
                  Text(
                    info.purpose,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                      height: 1.4,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    info.hasBridge
                        ? '对应 WhaleNative.${info.bridgeMethod}'
                        : '无 WhaleNative 方法（系统能力）',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant.withValues(alpha: 0.72),
                      fontSize: 11.5,
                    ),
                  ),
                  if (status != null) ...<Widget>[
                    const SizedBox(height: 5),
                    Text(
                      status.detail,
                      style: theme.textTheme.bodySmall?.copyWith(
                        fontSize: 11.5,
                        height: 1.4,
                        color: granted
                            ? scheme.primary
                            : scheme.error.withValues(alpha: 0.9),
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 6),
            Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                if (status == null)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 10),
                    child: SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  )
                else
                  Switch(
                    value: granted,
                    onChanged: supported && !busy
                        ? (next) => next ? _request(capability) : _explainRevoke(capability)
                        : null,
                  ),
                TextButton(
                  onPressed: busy ? null : () => _openSettings(capability),
                  style: TextButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    minimumSize: const Size(0, 32),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    visualDensity: VisualDensity.compact,
                  ),
                  child: Text(
                    '去系统设置',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: scheme.primary,
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// 顶部总览：已授权 N/M。
class _Summary extends StatelessWidget {
  const _Summary({
    required this.authorized,
    required this.total,
    required this.refreshing,
  });

  final int authorized;
  final int total;
  final bool refreshing;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final allGranted = authorized == total;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: scheme.primary.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        children: <Widget>[
          Icon(
            allGranted ? Icons.verified_outlined : Icons.shield_outlined,
            size: 20,
            color: scheme.primary,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  '已授权 $authorized/$total',
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                    color: scheme.primary,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  allGranted
                      ? '七项能力全部可用'
                      : '没授权的能力在用到时会直接失败，拨开关申请或去系统设置',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          if (refreshing)
            const Padding(
              padding: EdgeInsets.only(left: 8),
              child: SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            ),
        ],
      ),
    );
  }
}

/// 「未授权 / 不支持」小标签：浅底 + 同色字。
class _StatusBadge extends StatelessWidget {
  const _StatusBadge({required this.label, required this.color});

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 11,
          height: 1.2,
          fontWeight: FontWeight.w600,
          color: color,
        ),
      ),
    );
  }
}
