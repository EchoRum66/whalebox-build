import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/boot_clock.dart';
import '../core/engine_version.dart';
import '../core/whale_prefs.dart';
import '../pages/tavern/tavern_page.dart';
import '../web/web_back.dart';
import '../web/web_session_provider.dart';
import '../web/web_surface.dart';
import 'auth_error_view.dart';
import 'boot_skeleton.dart';
import 'connection_error_view.dart';
import 'native_menu_sheet.dart';

/// 主壳：一块全屏网页 + 由注入脚本接管的网页顶栏按钮。
///
/// 0.1.7 起**不再有任何左下角悬浮按钮**。入口只有两处：
///  1. 网页自己的左上角按钮（被注入脚本接管、换图标、点击弹原生面板）；
///  2. 每个原生页左上角同款的回网页按钮（酒馆、主机等）。
///
/// 唯一的例外是「注入脚本认不出网页结构」时的兜底热区：它贴在网页顶栏
/// 原来的位置（不是左下角），而且一旦 `menuBound` 为真就完全消失。
///
/// 冷启动顺序不变：首帧画骨架 → 创建 WebView 并 loadUrl → 网页就绪后骨架淡出。
/// 新增「启动时进入」：已过引导且选了酒馆时，网页就绪后把酒馆页推上来。
class HomeShell extends ConsumerStatefulWidget {
  const HomeShell({super.key});

  @override
  ConsumerState<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends ConsumerState<HomeShell> {
  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();

  late final WebSession _session;

  bool _skeletonMounted = true;
  bool _skeletonFading = false;

  static const Duration _minSkeleton = Duration(milliseconds: 320);
  static const Duration _maxSkeleton = Duration(milliseconds: 2600);

  Timer? _maxTimer;
  bool _hideScheduled = false;

  /// 「启动时进入」只处理一次，避免每次 rebuild 都推一次酒馆。
  bool _startupApplied = false;

  /// 已经探测过引擎版本的导航代次；-1 表示还没探测过。
  ///
  /// 判据用代次而不是 pageReady：pageReady 一旦置真就不再回 false，
  /// 网页重载/切换主机后光看它分辨不出「新页面」。
  int _engineVersionEpoch = -1;

  /// 骨架期用户打的字，网页就绪后灌进去。
  String? _pendingInput;

  /// 返回键调度（照 dsh-go 的 WebBackDispatcher：一按一步）。
  late final WebBackDispatcher _back = WebBackDispatcher(
    askPage: () => _session.askBack(),
    canGoBack: () => _session.canGoBack(),
    goBack: () => _session.goBack(),
    leave: _leavePage,
    isActive: () => mounted,
  );

  /// 「退无可退」时离开：有上一页就 pop，没有就退出应用。
  Future<void> _leavePage() async {
    if (!mounted) return;
    final navigator = Navigator.of(context);
    if (navigator.canPop()) {
      navigator.pop();
      return;
    }
    await SystemNavigator.pop();
  }

  @override
  void initState() {
    super.initState();
    _session = ref.read(webSessionProvider);
    _session.addListener(_onSessionChanged);
    // 网页左上角按钮被点时（注入脚本 postMessage 过来）弹原生底部面板。
    _session.onMenuRequested = () {
      if (!mounted) return;
      unawaited(NativeMenuSheet.show(context));
    };

    // WebView 的创建要占主线程 100ms 量级，必须让骨架先落地。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      markBoot('first-frame');
      unawaited(_session.attach());
    });

    _maxTimer = Timer(_maxSkeleton, _forceHideSkeleton);
  }

  @override
  void dispose() {
    _maxTimer?.cancel();
    _session.removeListener(_onSessionChanged);
    super.dispose();
  }

  void _onSessionChanged() {
    if (!mounted) return;
    setState(() {});
    if (_session.pageReady) {
      _scheduleSkeletonHide();
      // 页面可见时读一次引擎版本（带 cookie 的同源 fetch）；同一页只读一次。
      if (_engineVersionEpoch != _session.navigationEpoch) {
        _engineVersionEpoch = _session.navigationEpoch;
        unawaited(ref.read(engineVersionProvider).refresh());
      }
      final pending = _pendingInput;
      if (pending != null && pending.isNotEmpty) {
        _pendingInput = null;
        unawaited(_session.compose(pending));
      }
    }
  }

  void _scheduleSkeletonHide() {
    if (_hideScheduled || !_skeletonMounted) return;
    _hideScheduled = true;
    final elapsed = activeBootClock?.elapsedMs ?? 0;
    final remaining = _minSkeleton.inMilliseconds - elapsed;
    if (remaining <= 0) {
      _forceHideSkeleton();
      return;
    }
    Timer(Duration(milliseconds: remaining), _forceHideSkeleton);
  }

  void _forceHideSkeleton() {
    if (!mounted || !_skeletonMounted || _skeletonFading) return;
    setState(() => _skeletonFading = true);
  }

  Future<bool> _submitFromSkeleton(String text) async {
    if (_session.pageReady) {
      final ok = await _session.compose(text);
      if (ok) {
        _forceHideSkeleton();
        return true;
      }
    }
    _pendingInput = text;
    return true;
  }

  /// 冷启动落点：工作（默认）或酒馆。
  ///
  /// 只在偏好就绪、已过引导时生效；首装与未登录不受影响。推的是覆盖页，
  /// 酒馆左上角有回网页按钮，返回后网页会话原样还在（不 reload）。
  void _maybeApplyStartupTarget(WhalePrefs prefs) {
    if (_startupApplied || !_session.pageReady) return;
    if (!prefs.onboarded) return;
    _startupApplied = true;
    if (prefs.startupTarget != 'tavern') return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      Navigator.of(context).push(
        MaterialPageRoute<void>(builder: (_) => const TavernPage()),
      );
    });
  }

  /// 崩溃守卫：上次会话没走正常退出时提示一次。
  ///
  /// 这一版只能到「进程级」——webview_flutter 不暴露 onRenderProcessGone，
  /// 渲染进程被系统回收时应用会一起没，接不到那个回调（见 WebViewGuard 注释）。
  bool _crashNoticeShown = false;

  void _maybeShowCrashNotice(WhalePrefs? prefs) {
    if (_crashNoticeShown || prefs == null) return;
    _crashNoticeShown = true;
    if (!_session.guard.consumeUncleanExit()) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      ScaffoldMessenger.maybeOf(context)
        ?..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(
            content: Text('上次网页进程被系统回收了，已重新打开（会话不受影响）'),
          ),
        );
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final prefs = ref.watch(whalePrefsProvider);
    if (prefs != null) _maybeApplyStartupTarget(prefs);
    _maybeShowCrashNotice(prefs);

    // 0.1.8：顶栏左上角是鲸盒的原生按钮，**常驻**（含 401/离线兜底页——
    // 那两页本身也有设置入口，但按钮不该忽隐忽现）。
    final showEntryButton = !_skeletonMounted;

    // 返回键：先交给页面（关弹层/抽屉/面板），再退 WebView 历史，最后才离开。
    // canPop:false + 自己调度，保证「一按一步」，不会一按就退出应用。
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
        unawaited(_back.press());
      },
      child: Scaffold(
        key: _scaffoldKey,
        backgroundColor: theme.scaffoldBackgroundColor,
        // 网页全屏，底部让出手势条（dsh web 的 composer 贴在底部，不让会压住它）。
        body: SafeArea(
          top: true,
          bottom: true,
          child: Stack(
            children: <Widget>[
              Positioned.fill(child: WebSurface(session: _session)),

            if (_skeletonMounted)
              Positioned.fill(
                child: IgnorePointer(
                  ignoring: _skeletonFading,
                  child: AnimatedOpacity(
                    opacity: _skeletonFading ? 0 : 1,
                    duration: const Duration(milliseconds: 280),
                    curve: Curves.easeOutCubic,
                    onEnd: () {
                      if (!mounted || !_skeletonFading) return;
                      setState(() {
                        _skeletonMounted = false;
                        markBoot('skeleton-gone');
                      });
                      ref.read(whalePrefsProvider)?.skeletonSeen = true;
                    },
                    child: BootSkeleton(
                      onSubmit: _submitFromSkeleton,
                      connectionHint: _session.failed
                          ? '本地服务未响应'
                          : (_session.pageReady ? null : '正在连接本地服务…'),
                    ),
                  ),
                ),
              ),

            // 401/403：盖掉网页那行英文，给一个能上手的原生页。
            if (!_skeletonMounted && _session.authRequired)
              const Positioned.fill(child: AuthErrorView()),

            // 压根连不上：WebView 只会是一块空白，必须给原生出口。
            if (!_skeletonMounted && !_session.authRequired && _session.failed)
              const Positioned.fill(child: ConnectionErrorView()),

            // 兜底入口（0.1.8 起常驻）：贴网页顶栏最左侧，网页那边留了 52px。
            if (showEntryButton)
              Positioned(
                left: 6,
                top: 2,
                child: _TopBarFallbackButton(
                  onTap: () => NativeMenuSheet.show(context),
                ),
              ),
          ],
        ),
      ),
      ),
    );
  }
}

/// 顶栏兜底入口：44×44，半透明，和网页按钮同位置同尺寸。
class _TopBarFallbackButton extends StatelessWidget {
  const _TopBarFallbackButton({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SizedBox(
      width: 44,
      height: 44,
      child: Material(
        color: scheme.surface.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(14),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Icon(
            Icons.menu_outlined,
            size: 22,
            color: scheme.onSurface.withValues(alpha: 0.7),
          ),
        ),
      ),
    );
  }
}
