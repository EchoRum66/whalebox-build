import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app_keys.dart';
import 'core/boot_clock.dart';
import 'core/whale_prefs.dart';
import 'onboarding/onboarding_flow.dart';
import 'shell/home_shell.dart';
import 'theme/whale_theme.dart';

void main() {
  // 第一件事：绑引擎 + 打点。这里不做任何 await，任何磁盘/网络 IO 都必须
  // 与首帧并行，否则「点图标 → 可输入」直接超过预算。
  WidgetsFlutterBinding.ensureInitialized();
  final clock = BootClock()..mark('main');
  installBootClock(clock);

  final snapshot = BootSnapshot();
  // fire-and-forget：偏好读盘与首帧赛跑，谁先完成都不挡对方。
  unawaited(snapshot.hydrate());

  runApp(
    ProviderScope(
      overrides: [
        bootClockProvider.overrideWithValue(clock),
        bootSnapshotProvider.overrideWithValue(snapshot),
      ],
      child: const WhaleBoxApp(),
    ),
  );
}

/// 应用根。只做三件事：主题、语言、把 [HomeShell] 挂上去。
class WhaleBoxApp extends ConsumerWidget {
  const WhaleBoxApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final themeMode = ref.watch(themeModeProvider);
    return MaterialApp(
      title: '鲸盒',
      debugShowCheckedModeBanner: false,
      // 根 ScaffoldMessenger：网页发起的桥调用没有 BuildContext（只是 JS 回调），
      // 权限被拒的提示必须靠它才浮得出来——0.1.15「点拍照没反应」就是取不到
      // 局部 ScaffoldMessenger 后静默丢掉了。
      scaffoldMessengerKey: AppKeys.messenger,
      // 根 Navigator：网页发起的文件选择/扫码要走它推原生页。没有它
      // `AppKeys.navigator.currentContext` 恒为 null，`onShowFileSelector`
      // 会直接回空数组——0.1.15「拍照后输入框没有图」的根因就在这里。
      navigatorKey: AppKeys.navigator,
      theme: cachedLightTheme,
      darkTheme: cachedDarkTheme,
      themeMode: themeMode,
      // 刻意**不**引入 flutter_localizations。
      //
      // 原因（实测）：`Localizations` 要等所有 delegate 的 load() 完成才会构建
      // 子树，而 GlobalMaterialLocalizations 加载 zh_CN 数据会在首帧前加
      // 700ms 以上——冷启动直接破预算（3200ms vs 1790ms）。
      //
      // 后果：Material 自带文案（日期选择器、语义标签、默认 tooltip）是英文。
      // 我们的界面文案全部自己写中文，原生页也几乎不用这些组件，所以代价可接受。
      //
      // 反过来的坑也踩过：指定 `locale: zh_CN` 却不给 delegate，会让
      // MaterialLocalizations.of() 拿到 null 并空断言崩在首帧。所以这里
      // 连 locale 都不覆盖，跟随默认（en_US + DefaultMaterialLocalizations）。
      builder: (context, child) {
        // 全局把文字缩放夹到 0.9–1.3：网页有自己的缩放，原生页跟随系统即可，
        // 但极端 2.0 会把底栏挤爆。
        final media = MediaQuery.of(context);
        return MediaQuery(
          data: media.copyWith(
            textScaler: media.textScaler.clamp(
              minScaleFactor: 0.9,
              maxScaleFactor: 1.3,
            ),
          ),
          child: child ?? const SizedBox.shrink(),
        );
      },
      home: const RootGate(),
    );
  }
}

/// 首启分流。
///
/// 关键取舍：偏好还没读出来时**先画主壳的骨架**，而不是等 prefs 再决定
/// 显示什么。冷启动预算是从「点图标」算起的，多等一次插件初始化就白丢几十
/// 毫秒；而首次启动的用户本来就要走引导，多看到一次骨架无所谓。
///
/// prefs 到位后发现还没 onboarded，就切到引导页 —— 此时 WebSession 还没
/// loadUrl（它在 attach 里会先看 onboarded），所以不会白加载一次网页。
class RootGate extends ConsumerStatefulWidget {
  const RootGate({super.key});

  @override
  ConsumerState<RootGate> createState() => _RootGateState();
}

class _RootGateState extends ConsumerState<RootGate> {
  @override
  Widget build(BuildContext context) {
    final prefs = ref.watch(whalePrefsProvider);

    // 偏好还没读出来：**不要**先建 HomeShell。
    //
    // 0.1.6 的写法是「先画主壳骨架」，结果 HomeShell 里的 WebView 会在这几十
    // 毫秒里真的创建一次 platform view；prefs 到位后发现没走引导、整棵树被换成
    // OnboardingFlow，那个被销毁的 WebView SurfaceView 在部分设备上会留下一层
    // 透明覆盖——画面是引导页，触摸却全被吃掉（表现为「点开始没反应」）。
    // 这里退回到一张纯 Flutter 的等待图，不创建任何原生视图。
    if (prefs == null) return const _PreparingView();

    if (!prefs.onboarded) {
      return OnboardingFlow(
        onFinished: () {
          // 引导已经写好了 onboarded，强制重建一次让 HomeShell 接管。
          // 不 invalidate prefsProvider：那会连带丢掉 WebSession。
          setState(() {});
        },
      );
    }
    return const HomeShell();
  }
}

/// 等偏好的那一下：纯色 + 鲸盒字标，不建 WebView。
class _PreparingView extends StatelessWidget {
  const _PreparingView();

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Container(
              width: 84,
              height: 84,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(26),
                gradient: const LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: <Color>[Color(0xFF12314F), Color(0xFF2F7CF6)],
                ),
              ),
              child: const Icon(Icons.water_outlined, color: Colors.white, size: 40),
            ),
            const SizedBox(height: 18),
            Text(
              '鲸盒',
              style: Theme.of(context).textTheme.titleLarge?.copyWith(
                    letterSpacing: 6,
                    fontWeight: FontWeight.w600,
                  ),
            ),
          ],
        ),
      ),
    );
  }
}
