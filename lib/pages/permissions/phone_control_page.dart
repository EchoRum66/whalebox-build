import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/app_info.dart';
import '../../core/capabilities.dart';
import '../../core/whale_prefs.dart';
import '../../native/phone_control.dart';
import '../../theme/whale_theme.dart';
import '../../widgets/settings_widgets.dart';

/// 手机操控设置（照 dsh-go 的主项 + 更多设置结构，界面是鲸盒的）。
///
/// 这一页把「开了又关」讲清楚：系统会在省电、划掉应用、休眠时把无障碍关掉。
/// 鲸盒能做的三档手段（root 写回 / Shizuku 或 ADB 授权一次 / 只提示）都在这里，
/// 不假装能自己拿到 Shell 权限。
class PhoneControlPage extends ConsumerStatefulWidget {
  const PhoneControlPage({super.key});

  @override
  ConsumerState<PhoneControlPage> createState() => _PhoneControlPageState();
}

class _PhoneControlPageState extends ConsumerState<PhoneControlPage>
    with WidgetsBindingObserver {
  bool _loading = true;

  /// 无障碍三态（照 dsh-go `PhoneControl.a11yState()`）：
  /// connected / enabled_not_connected / disabled。
  String _a11yState = 'disabled';
  bool _root = false;
  String _lastResult = '';
  String _command = '';
  bool _busy = false;
  String _overlayState = 'hidden';

  /// 上一次开关失败的原因（service-not-connected / no-overlay-permission /
  /// overlay-failed）。显示在悬浮条那一行的副标题里，用户不用猜。
  String? _overlayReason;

  String _overlayLabel() => switch (_overlayState) {
        'running' => '运行中',
        'paused' => '已暂停',
        'stopped' => '已停止',
        _ => '未显示',
      };

  /// 悬浮条是否真的在屏幕上。读原生 state，不读偏好里的布尔值。
  bool get _overlayVisible => _overlayState != 'hidden' && _overlayState != 'stopped';

  String _overlaySubtitle() {
    final base = '悬浮条上也能暂停或停止 · 当前：${_overlayLabel()}';
    return switch (_overlayReason) {
      'no-overlay-permission' => '$base\n上次失败：缺少「显示在其他应用上层」权限',
      'service-not-connected' => '$base\n上次失败：无障碍服务未连接',
      'overlay-failed' => '$base\n上次失败：系统拒绝了加窗请求',
      _ => base,
    };
  }

  Future<void> _toggleOverlay(bool value) async {
    final prefs = ref.read(whalePrefsProvider);
    final control = ref.read(phoneControlProvider);
    setState(() => _busy = true);

    // 开关点下去之前先把「能不能」问清楚：没有 SYSTEM_ALERT_WINDOW 的机型上
    // addView 必抛 BadToken，以前这里一声不响地把状态留在「未显示」。
    if (value) {
      final can = await control.canDrawOverlays();
      if (!mounted) return;
      if (!can) {
        setState(() => _busy = false);
        prefs?.a11yOverlay = false;
        _toastAction(
          '悬浮条要「显示在其他应用上层」权限',
          '去开启',
          control.openOverlaySettings,
        );
        return;
      }
    }

    final result = await control.overlayShow(value);
    if (!mounted) return;
    final state = result['state']?.toString() ?? 'hidden';
    final reason = result['reason']?.toString();
    final detail = result['detail']?.toString();
    setState(() {
      _busy = false;
      _overlayState = state;
      _overlayReason = reason;
    });

    if (value && state == 'hidden') {
      switch (reason) {
        case 'no-overlay-permission':
          _toastAction('没有「显示在其他应用上层」权限', '去开启', control.openOverlaySettings);
        case 'service-not-connected':
          _toast('无障碍服务还没连上，先在系统设置里开启「鲸盒手机操控」');
        case 'overlay-failed':
          _toast('悬浮条没能显示：${detail ?? '系统拒绝了这次加窗'}');
        default:
          _toast('悬浮条没能显示（原因未知），读到状态仍是「未显示」');
      }
      prefs?.a11yOverlay = false;
      return;
    }

    // 只有真的挂上（running / paused）才记偏好；hide 之后一律回落。
    prefs?.a11yOverlay = value && state != 'hidden';
    if (!value) _toast('悬浮条已收起');
    if (mounted) setState(() {});
  }

  /// 带动作按钮的提示（「去开启」跳系统设置）。
  void _toastAction(String message, String label, Future<void> Function() action) {
    ScaffoldMessenger.maybeOf(context)
      ?..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(message),
          duration: const Duration(seconds: 6),
          action: SnackBarAction(label: label, onPressed: () => unawaited(action())),
        ),
      );
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) => _refresh(applyPrefs: true));
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // 从系统设置回来：真实状态可能变了，立刻回读。
    if (state == AppLifecycleState.resumed) _refresh();
  }

  Future<void> _refresh({bool applyPrefs = false}) async {
    final control = ref.read(phoneControlProvider);
    final status = await control.status();
    final keeper = await control.keeperStatus();
    final overlay = await control.overlayStatus();
    // 首次进页面：把偏好里的自动恢复/授权方式同步给原生守夜人。
    if (applyPrefs) {
      final prefs = ref.read(whalePrefsProvider);
      if (prefs != null) {
        await control.keeperSet(
          expected: prefs.a11yAutoRestore,
          mode: prefs.a11yGrantMode == 'self' ? 'self' : prefs.a11yGrantMode,
        );
      }
    }
    if (!mounted) return;
    setState(() {
      _a11yState = status.state;
      _root = keeper['root'] == true;
      _lastResult = keeper['lastResult']?.toString() ?? '';
      _command = keeper['command']?.toString() ?? '';
      _overlayState = overlay['state']?.toString() ?? 'hidden';
      _loading = false;
    });
  }

  Future<void> _setAutoRestore(bool value) async {
    final prefs = ref.read(whalePrefsProvider);
    prefs?.a11yAutoRestore = value;
    setState(() => _busy = true);
    await ref.read(phoneControlProvider).keeperSet(
          expected: value,
          mode: prefs?.a11yGrantMode ?? 'self',
        );
    if (!mounted) return;
    setState(() => _busy = false);
    _toast(value ? '已开启自动恢复（方式：${_modeLabel(prefs?.a11yGrantMode ?? 'self')}）' : '已关闭自动恢复');
  }

  Future<void> _setMode(String mode) async {
    final prefs = ref.read(whalePrefsProvider);
    prefs?.a11yGrantMode = mode;
    setState(() => _busy = true);
    await ref.read(phoneControlProvider).keeperSet(
          expected: prefs?.a11yAutoRestore ?? false,
          mode: mode,
        );
    if (!mounted) return;
    setState(() => _busy = false);
    if (mode == 'shizuku') _toast('请在 Shizuku 中允许授权，然后回到这里');
  }

  void _toast(String message) {
    ScaffoldMessenger.maybeOf(context)
      ?..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  String _modeLabel(String mode) => switch (mode) {
        'root' => 'root',
        'shizuku' => 'Shizuku',
        'adb' => '自连 ADB',
        _ => '仅提示',
      };

  @override
  Widget build(BuildContext context) {
    final prefs = ref.watch(whalePrefsProvider);
    final theme = Theme.of(context);
    // 以 Settings.Secure 的三态为准（AccessibilityManager 那条路可能比设置慢半拍，
    // 之前的「开了显示未开」就是只看连接态造成的）。
    final bool a11yOn = _a11yState != 'disabled';
    final String statusText = _loading
        ? '读取中…'
        : switch (_a11yState) {
            'connected' => '已开启',
            'enabled_not_connected' => '已开启，等待系统绑定',
            _ => '未开启',
          };

    return Scaffold(
      appBar: AppBar(title: const Text('手机操控')),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 32),
        children: <Widget>[
          const WhalePageTitle(
            title: '手机操控',
            subtitle: '看屏幕、帮你点按，随时可以停',
          ),
          WhaleCard(
            children: <Widget>[
              WhaleRow(
                icon: Icons.touch_app_outlined,
                title: '手机操控',
                subtitle: statusText,
                showArrow: false,
                iconColor: a11yOn ? const Color(0xFF3C9A82) : WhalePalette.warning,
                switchValue: a11yOn,
                switchEnabled: !_busy,
                onSwitchChanged: (value) async {
                  if (value) {
                    // 设置里已经开着、只是没绑上：这里当成「重试」——重读一次状态，
                    // 别把用户甩到系统设置里再找一遍（dsh-go 的 ENABLED_NOT_CONNECTED 同样语义）。
                    if (_a11yState == 'enabled_not_connected') {
                      await _refresh();
                      _toast('已重新读取：${statusText == '已开启' ? '已绑定' : '仍在等待系统绑定'}');
                      return;
                    }
                    await ref.read(capabilityServiceProvider).request(WhaleCapability.accessibility);
                  } else {
                    await ref.read(capabilityServiceProvider).openSystemSettings(WhaleCapability.accessibility);
                    _toast('要关闭请到系统设置里取消勾选「鲸盒手机操控」');
                  }
                  await _refresh();
                },
              ),
              WhaleRow(
                icon: Icons.open_in_new_outlined,
                title: '打开系统无障碍设置',
                subtitle: '鲸盒在「无障碍 → 已下载的应用」里',
                onTap: () async {
                  await ref.read(capabilityServiceProvider).openSystemSettings(WhaleCapability.accessibility);
                },
              ),
            ],
          ),

          const WhaleGroupTitle('更多设置'),
          WhaleCard(
            children: <Widget>[
              WhaleRow(
                icon: Icons.restart_alt_outlined,
                title: '自动恢复无障碍',
                subtitle: '开启后，在系统设置里关掉无障碍会被自动打开；要关闭手机操控，请在鲸盒里关',
                showArrow: false,
                switchValue: prefs?.a11yAutoRestore ?? false,
                switchEnabled: !_busy,
                onSwitchChanged: _setAutoRestore,
              ),
              WhaleRow(
                icon: Icons.verified_user_outlined,
                title: '授权方式',
                subtitle: '当前：${_modeLabel(prefs?.a11yGrantMode ?? 'self')}'
                    '${_root ? '（检测到 root）' : ''}',
                trailingText: (prefs?.a11yGrantMode ?? 'self') == 'self' ? '需授权' : null,
                onTap: () => _pickMode(context, prefs),
              ),
              WhaleRow(
                icon: Icons.shield_outlined,
                title: '防止系统关掉无障碍',
                subtitle: _lastResult.isEmpty
                    ? '常驻检查每 8 秒一次；被强停后需要重新打开鲸盒'
                    : _lastResult,
                trailingText: switch (_a11yState) {
                  'connected' => '已绑定',
                  'enabled_not_connected' => '未绑定',
                  _ => '未开启',
                },
                showArrow: false,
              ),
              WhaleRow(
                icon: Icons.picture_in_picture_alt_outlined,
                title: '悬浮条',
                subtitle: _overlaySubtitle(),
                showArrow: false,
                switchValue: _overlayVisible,
                switchEnabled: !_busy,
                onSwitchChanged: _toggleOverlay,
              ),
              WhaleRow(
                icon: Icons.check_circle_outline,
                title: '确认方式',
                subtitle: switch (prefs?.a11yConfirm ?? 'each') {
                  'always' => '始终免确认',
                  'task' => '本任务免确认',
                  _ => '每次确认',
                },
                onTap: () => _pickConfirm(context, prefs),
              ),
              WhaleRow(
                icon: Icons.monitor_heart_outlined,
                title: '诊断',
                subtitle: '导出诊断包（版本、设备、日志、最近一次崩溃，不含 Key 与令牌）',
                onTap: _exportDiagnostics,
              ),
            ],
          ),

          if (_command.isNotEmpty) ...<Widget>[
            const WhaleGroupTitle('自连 ADB / Shizuku'),
            WhaleCard(
              dividers: false,
              children: <Widget>[
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        '也可以连接电脑，执行一次：',
                        style: theme.textTheme.bodySmall?.copyWith(
                          fontSize: 12.5,
                          color: theme.colorScheme.onSurface.withValues(alpha: 0.55),
                        ),
                      ),
                      const SizedBox(height: 8),
                      SelectableText(
                        _command,
                        style: const TextStyle(
                          fontFamily: 'monospace',
                          fontSize: 12,
                          height: 1.7,
                          color: WhalePalette.accent,
                        ),
                      ),
                      const SizedBox(height: 10),
                      OutlinedButton.icon(
                        onPressed: () async {
                          await Clipboard.setData(ClipboardData(text: _command));
                          if (!mounted) return;
                          _toast('授权命令已复制');
                        },
                        icon: const Icon(Icons.copy_outlined, size: 16),
                        label: const Text('复制授权命令'),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        'Shizuku 走的是同一类 Shell 授权，只是由它在手机内提供；'
                        '鲸盒不会自己申请 Shell 权限。',
                        style: theme.textTheme.bodySmall?.copyWith(
                          fontSize: 11.5,
                          height: 1.55,
                          color: theme.colorScheme.onSurface.withValues(alpha: 0.45),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Future<void> _pickMode(BuildContext context, WhalePrefs? prefs) async {
    final picked = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            for (final entry in <(String, String, String)>[
              ('shizuku', 'Shizuku', '在 Shizuku 里允许一次，之后由它代写系统设置'),
              ('adb', '自连 ADB', '复制下方命令，在电脑上执行一次（重启后失效）'),
              ('root', _root ? 'root（可用）' : 'root（未检测到 su）', '直接写回系统设置，最稳'),
              ('self', '仅提示', '不尝试恢复，被关时只提示你'),
            ])
              ListTile(
                title: Text(entry.$2),
                subtitle: Text(entry.$3),
                trailing: (prefs?.a11yGrantMode ?? 'self') == entry.$1
                    ? const Icon(Icons.check_outlined, size: 20)
                    : null,
                onTap: () => Navigator.of(sheetContext).pop(entry.$1),
              ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
    if (picked == null) return;
    await _setMode(picked);
  }

  Future<void> _pickConfirm(BuildContext context, WhalePrefs? prefs) async {
    final picked = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            for (final entry in <(String, String, String)>[
              ('each', '每次确认', '每做一个动作都问你一次（默认）'),
              ('task', '本任务免确认', '同一个任务里不再重复问'),
              ('always', '始终免确认', '不再询问，风险自负'),
            ])
              ListTile(
                title: Text(entry.$2),
                subtitle: Text(entry.$3),
                trailing: (prefs?.a11yConfirm ?? 'each') == entry.$1
                    ? const Icon(Icons.check_outlined, size: 20)
                    : null,
                onTap: () => Navigator.of(sheetContext).pop(entry.$1),
              ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
    if (picked == null) return;
    prefs?.a11yConfirm = picked;
    if (mounted) setState(() {});
  }

  Future<void> _exportDiagnostics() async {
    final control = ref.read(phoneControlProvider);
    final keeper = await control.keeperStatus();
    final prefs = ref.read(whalePrefsProvider);
    final payload = <String, dynamic>{
      'app': 'whalebox',
      'version': kWhaleBoxVersion,
      'package': kWhaleBoxPackage,
      'exportedAt': DateTime.now().toIso8601String(),
      'device': <String, dynamic>{
        'model': Platform.operatingSystemVersion,
        'sdk': (ref.read(capabilityServiceProvider)).androidSdk,
      },
      'a11y': <String, dynamic>{
        'connected': keeper['connected'],
        'enabled': keeper['enabled'],
        'bound': keeper['bound'],
        'expected': keeper['expected'],
        'mode': keeper['mode'],
        'lastResult': keeper['lastResult'],
        'autoRestore': prefs?.a11yAutoRestore,
        'confirm': prefs?.a11yConfirm,
      },
      'webCrashCount': prefs?.webCrashCount,
      'note': '不含 API Key 与任何令牌',
    };
    try {
      final dir = await getTemporaryDirectory();
      final file = File(
        '${dir.path}/whalebox-a11y-diag-${DateTime.now().millisecondsSinceEpoch}.json',
      );
      await file.writeAsString(const JsonEncoder.withIndent('  ').convert(payload));
      if (!mounted) return;
      await SharePlus.instance.share(
        ShareParams(files: <XFile>[XFile(file.path)], subject: '鲸盒手机操控诊断'),
      );
    } catch (error) {
      if (!mounted) return;
      _toast('导出失败：$error');
    }
  }
}
