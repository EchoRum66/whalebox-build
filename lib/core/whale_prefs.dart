import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'boot_clock.dart';

/// 本地偏好的唯一入口。
///
/// 为什么要包一层：启动路径上只允许一次 `SharedPreferences.getInstance()`，
/// 而且这次调用必须与首帧并行，不能挡在 `runApp` 前面。所以偏好对象是
/// 「先拿到手，再同步读字段」的形态：`main()` 里 fire-and-forget 地启动
/// [WhalePrefs.open]，UI 通过 [bootSnapshotProvider] 等待它就绪。
class WhalePrefs {
  WhalePrefs._(this._prefs);

  final SharedPreferences _prefs;

  /// 打开偏好存储。内部只读一次全量 map。
  static Future<WhalePrefs> open() async {
    final prefs = await SharedPreferences.getInstance();
    markBoot('prefs-ready');
    return WhalePrefs._(prefs);
  }

  static const _kLastUrl = 'wbx.lastUrl';
  static const _kLastSessionId = 'wbx.lastSessionId';
  static const _kServerPort = 'wbx.serverPort';
  static const _kThemeMode = 'wbx.themeMode';
  static const _kLastTab = 'wbx.lastTab';
  static const _kSkeletonSeen = 'wbx.skeletonSeen';
  static const _kWebZoom = 'wbx.webTextZoom';
  static const _kBootUrl = 'wbx.bootUrl';
  static const _kOnboarded = 'wbx.onboarded';
  static const _kMarketIndexes = 'wbx.marketIndexes';
  static const _kLaunchSkeleton = 'wbx.launchSkeleton';
  static const _kSetupMode = 'wbx.setupMode';
  static const _kHostsJson = 'wbx.hostsJson';
  static const _kActiveHost = 'wbx.activeHost';

  // ── 0.1.7 新增 ────────────────────────────────────────────
  static const _kStartupTarget = 'wbx.startupTarget';
  static const _kLocale = 'wbx.locale';
  static const _kChatFontSize = 'wbx.chatFontSize';
  static const _kNotify = 'wbx.notify';
  static const _kVoice = 'wbx.voice';
  static const _kVoiceRate = 'wbx.voiceRate';
  static const _kPerformance = 'wbx.performance';
  static const _kBackground = 'wbx.background';
  static const _kShareDiagnostics = 'wbx.shareDiagnostics';
  static const _kStripHistory = 'wbx.stripHistory';
  static const _kConnectLastHost = 'wbx.connectLastHost';
  static const _kPersonaName = 'wbx.personaName';
  static const _kEngineCommand = 'wbx.engineCommand';
  static const _kEngineWorkdir = 'wbx.engineWorkdir';
  static const _kEngineArgs = 'wbx.engineArgs';
  static const _kEngineAutostart = 'wbx.engineAutostart';
  static const _kReplyStyle = 'wbx.replyStyle';
  static const _kToolPrefix = 'wbx.tool.';

  /// 回复风格：`concise` / `balanced` / `detailed`。
  String get replyStyle => _prefs.getString(_kReplyStyle) ?? 'balanced';
  set replyStyle(String value) => _prefs.setString(_kReplyStyle, value);

  /// 内置工具（能力）的授权开关。默认只开联网搜索与中文思考。
  static const Map<String, bool> toolDefaults = <String, bool>{
    'webSearch': true,
    'image': false,
    'voice': false,
    'zhThinking': true,
    'phoneControl': false,
  };

  bool toolEnabled(String key) =>
      _prefs.getBool('$_kToolPrefix$key') ?? (toolDefaults[key] ?? false);

  Future<void> setToolEnabled(String key, bool value) =>
      _prefs.setBool('$_kToolPrefix$key', value);

  /// 已装插件的 id 列表（本地记录，市场页安装后写入）。
  static const _kInstalledPlugins = 'wbx.installedPlugins';
  List<String> get installedPlugins {
    final raw = _prefs.getString(_kInstalledPlugins) ?? '';
    if (raw.isEmpty) return const <String>[];
    return raw.split(',').where((e) => e.trim().isNotEmpty).toList(growable: false);
  }

  Future<void> setInstalledPlugins(List<String> ids) =>
      _prefs.setString(_kInstalledPlugins, ids.join(','));

  static const _kCollapseProcess = 'wbx.collapseProcess';

  /// 完成后收起过程（网页/酒馆里把工具过程折叠成一行摘要）。
  bool get collapseProcess => _prefs.getBool(_kCollapseProcess) ?? true;
  set collapseProcess(bool value) => _prefs.setBool(_kCollapseProcess, value);

  static const _kWebSessionAlive = 'wbx.webSessionAlive';
  static const _kWebCrashCount = 'wbx.webCrashCount';

  /// 网页会话是否「正在运行」。正常退出时清掉；留着说明上次被系统杀了。
  bool get webSessionAlive => _prefs.getBool(_kWebSessionAlive) ?? false;
  set webSessionAlive(bool value) => _prefs.setBool(_kWebSessionAlive, value);

  /// 非正常退出的累计次数（诊断用）。
  int get webCrashCount => _prefs.getInt(_kWebCrashCount) ?? 0;
  set webCrashCount(int value) => _prefs.setInt(_kWebCrashCount, value);

  static const _kA11yAutoRestore = 'wbx.a11y.autoRestore';
  static const _kA11yGrantMode = 'wbx.a11y.grantMode';
  static const _kA11yConfirm = 'wbx.a11y.confirm';
  static const _kA11yOverlay = 'wbx.a11y.overlay';

  /// 自动恢复无障碍（被系统关掉后尝试写回）。
  bool get a11yAutoRestore => _prefs.getBool(_kA11yAutoRestore) ?? false;
  set a11yAutoRestore(bool value) => _prefs.setBool(_kA11yAutoRestore, value);

  /// 授权方式：self / shizuku / adb / root。
  String get a11yGrantMode => _prefs.getString(_kA11yGrantMode) ?? 'self';
  set a11yGrantMode(String value) => _prefs.setString(_kA11yGrantMode, value);

  /// 确认方式：always（始终免确认）/ each（每次确认）/ task（本任务免确认）。
  String get a11yConfirm => _prefs.getString(_kA11yConfirm) ?? 'each';
  set a11yConfirm(String value) => _prefs.setString(_kA11yConfirm, value);

  /// 悬浮条（记录偏好；渲染依赖 ControlOverlay，本版未搬）。
  bool get a11yOverlay => _prefs.getBool(_kA11yOverlay) ?? false;
  set a11yOverlay(bool value) => _prefs.setBool(_kA11yOverlay, value);

  /// 冷启动落点：`work`（网页工作区）或 `tavern`（酒馆）。
  ///
  /// 只在「已登录且已过引导」时生效；首装或未登录不受影响。
  String get startupTarget => _prefs.getString(_kStartupTarget) ?? 'work';
  set startupTarget(String value) => _prefs.setString(_kStartupTarget, value);

  /// 界面语言：`zh` / `en` / `system`。
  String get locale => _prefs.getString(_kLocale) ?? 'zh';
  set locale(String value) => _prefs.setString(_kLocale, value);

  /// 对话字号（百分比，比网页 textZoom 更细，只作用于原生聊天页）。
  int get chatFontSize => _prefs.getInt(_kChatFontSize) ?? 100;
  set chatFontSize(int value) => _prefs.setInt(_kChatFontSize, value);

  /// 通知开关（关闭后桥的 notify 直接返回 denied，不再弹系统窗）。
  bool get notifyEnabled => _prefs.getBool(_kNotify) ?? true;
  set notifyEnabled(bool value) => _prefs.setBool(_kNotify, value);

  /// 语音朗读开关。
  bool get voiceEnabled => _prefs.getBool(_kVoice) ?? false;
  set voiceEnabled(bool value) => _prefs.setBool(_kVoice, value);

  /// 朗读语速（百分比，100 = 常速）。
  int get voiceRate => _prefs.getInt(_kVoiceRate) ?? 100;
  set voiceRate(int value) => _prefs.setInt(_kVoiceRate, value);

  /// 性能模式：`balanced` / `fast` / `saver`。
  String get performance => _prefs.getString(_kPerformance) ?? 'balanced';
  set performance(String value) => _prefs.setString(_kPerformance, value);

  /// 后台运行（退到后台后保留连接与服务）。
  bool get backgroundRun => _prefs.getBool(_kBackground) ?? true;
  set backgroundRun(bool value) => _prefs.setBool(_kBackground, value);

  /// 隐私与分享：是否允许导出诊断包时包含会话片段。
  bool get shareDiagnostics => _prefs.getBool(_kShareDiagnostics) ?? false;
  set shareDiagnostics(bool value) => _prefs.setBool(_kShareDiagnostics, value);

  /// 精简历史：列表只留最近 50 条、隐藏时间戳。
  bool get stripHistory => _prefs.getBool(_kStripHistory) ?? false;
  set stripHistory(bool value) => _prefs.setBool(_kStripHistory, value);

  /// 连接上次使用的主机（关闭后冷启动总回本机）。
  bool get connectLastHost => _prefs.getBool(_kConnectLastHost) ?? true;
  set connectLastHost(bool value) => _prefs.setBool(_kConnectLastHost, value);

  /// 个性化：称呼。
  String get personaName => _prefs.getString(_kPersonaName) ?? '';
  set personaName(String value) => _prefs.setString(_kPersonaName, value);

  /// 本机引擎启动命令（默认 `dsh web`）。
  String get engineCommand => _prefs.getString(_kEngineCommand) ?? 'dsh web';
  set engineCommand(String value) => _prefs.setString(_kEngineCommand, value);

  /// 本机引擎工作目录（可空）。
  String get engineWorkdir => _prefs.getString(_kEngineWorkdir) ?? '';
  set engineWorkdir(String value) => _prefs.setString(_kEngineWorkdir, value);

  /// 本机引擎额外参数（空格分隔）。
  String get engineArgs => _prefs.getString(_kEngineArgs) ?? '';
  set engineArgs(String value) => _prefs.setString(_kEngineArgs, value);

  /// 启动时自动拉起本机引擎。
  bool get engineAutostart => _prefs.getBool(_kEngineAutostart) ?? true;
  set engineAutostart(bool value) => _prefs.setBool(_kEngineAutostart, value);

  /// 首次配置流程是否已经走完。false 时启动直接进引导，不进网页。
  bool get onboarded => _prefs.getBool(_kOnboarded) ?? false;
  set onboarded(bool value) => _prefs.setBool(_kOnboarded, value);

  /// 插件市场的索引地址（换行分隔）。空串表示还没配过。
  ///
  /// dsh 的 pluginMarket.listIndexes() 走 cordis RPC，没有对外 HTTP 端点，
  /// 所以原生市场页读的是这些索引 JSON 本身；安装动作仍然交给网页。
  String get marketIndexes => _prefs.getString(_kMarketIndexes) ?? '';
  set marketIndexes(String value) => _prefs.setString(_kMarketIndexes, value);

  /// 是否显示启动骨架屏。
  ///
  /// 关掉之后首帧直接是 WebView（网页没加载完时就是一块底色）——省掉骨架的
  /// 那次淡入淡出，但会看到一段空白。默认开。
  bool get showLaunchSkeleton => _prefs.getBool(_kLaunchSkeleton) ?? true;
  set showLaunchSkeleton(bool value) => _prefs.setBool(_kLaunchSkeleton, value);

  /// 引导里选的运行方式：local / remote / browse。
  String get setupMode => _prefs.getString(_kSetupMode) ?? 'local';
  set setupMode(String value) => _prefs.setString(_kSetupMode, value);

  /// 远程主机列表（JSON 数组字符串）。空串表示还没添加过。
  String get hostsJson => _prefs.getString(_kHostsJson) ?? '';
  set hostsJson(String value) => _prefs.setString(_kHostsJson, value);

  /// 当前使用的主机 id。`local` 表示本机。
  String get activeHostId => _prefs.getString(_kActiveHost) ?? 'local';
  set activeHostId(String value) => _prefs.setString(_kActiveHost, value);

  /// 首次登录用的入口地址（通常由本地服务启动时打印，带一次性 token）。
  ///
  /// dsh web 的登录是一张 `?token=...` 换 cookie 的票：拿到 cookie 之后
  /// 再访问裸地址就行。所以这个值只在还没有「上次会话」时使用，登录成功
  /// 后就被 [lastUrl] 顶掉了。
  String get bootUrl => _prefs.getString(_kBootUrl) ?? '';
  set bootUrl(String value) => _prefs.setString(_kBootUrl, value);

  /// 上次停留的网页地址（含会话路径）。空串表示还没记录过。
  String get lastUrl => _prefs.getString(_kLastUrl) ?? '';
  set lastUrl(String value) => _prefs.setString(_kLastUrl, value);

  /// 上次会话的 id（从地址里解析出来的，给「直接回到该会话」用）。
  String get lastSessionId => _prefs.getString(_kLastSessionId) ?? '';
  set lastSessionId(String value) => _prefs.setString(_kLastSessionId, value);

  /// 本机 dsh web 端口，默认 3080。
  int get serverPort => _prefs.getInt(_kServerPort) ?? 3080;
  set serverPort(int value) => _prefs.setInt(_kServerPort, value);

  /// 服务根地址（不带路径）。
  String get origin => 'http://127.0.0.1:$serverPort';

  /// 主题偏好（system / light / dark）。
  ThemeMode get themeMode {
    switch (_prefs.getString(_kThemeMode)) {
      case 'light':
        return ThemeMode.light;
      case 'dark':
        return ThemeMode.dark;
      default:
        return ThemeMode.system;
    }
  }

  set themeMode(ThemeMode mode) => _prefs.setString(_kThemeMode, mode.name);

  /// 上次停留的底栏页签。
  int get lastTab => _prefs.getInt(_kLastTab) ?? 0;
  set lastTab(int value) => _prefs.setInt(_kLastTab, value);

  /// 骨架屏是否已经出现过（第一次启动可以多留一会儿做品牌动画）。
  bool get skeletonSeen => _prefs.getBool(_kSkeletonSeen) ?? false;
  set skeletonSeen(bool value) => _prefs.setBool(_kSkeletonSeen, value);

  /// 网页文字缩放百分比（WebView textZoom），默认 100。
  int get webTextZoom => _prefs.getInt(_kWebZoom) ?? 100;
  set webTextZoom(int value) => _prefs.setInt(_kWebZoom, value);

  /// 清空本 App 写的全部键（设置页的「重置」用）。
  Future<void> clear() async {
    for (final key in <String>[
      _kLastUrl,
      _kLastSessionId,
      _kServerPort,
      _kThemeMode,
      _kLastTab,
      _kSkeletonSeen,
      _kWebZoom,
      _kBootUrl,
      _kOnboarded,
      _kMarketIndexes,
      _kStartupTarget,
      _kLocale,
      _kChatFontSize,
      _kNotify,
      _kVoice,
      _kVoiceRate,
      _kPerformance,
      _kBackground,
      _kShareDiagnostics,
      _kStripHistory,
      _kConnectLastHost,
      _kPersonaName,
      _kEngineCommand,
      _kEngineWorkdir,
      _kEngineArgs,
      _kEngineAutostart,
    ]) {
      await _prefs.remove(key);
    }
  }
}

/// 启动快照：把「异步打开的偏好」变成一个可以同步读的对象。
///
/// 启动路径上是这样的：
/// ```dart
/// final snapshot = BootSnapshot();
/// unawaited(snapshot.hydrate());       // 与首帧并行
/// runApp(...);                        // 不等它
/// // WebView 要 loadUrl 时：await snapshot.ready(上限 150ms)
/// ```
/// 若偏好迟迟没就绪，[ready] 超时后返回，调用方退回默认地址——宁可多一次
/// 跳转，也不让冷启动被 IO 拖住。
class BootSnapshot {
  final Completer<WhalePrefs?> _completer = Completer<WhalePrefs?>();

  WhalePrefs? _prefs;

  /// 已就绪的偏好；未就绪时为 null。
  WhalePrefs? get prefsOrNull => _prefs;

  /// 是否已经完成（无论成功还是失败）。
  bool get isReady => _completer.isCompleted;

  /// 开始读盘。只调用一次。
  Future<void> hydrate() async {
    try {
      _prefs = await WhalePrefs.open();
    } catch (error, stack) {
      markBoot('prefs-failed');
      debugPrint('WhalePrefs.open failed: $error\n$stack');
      _prefs = null;
    } finally {
      if (!_completer.isCompleted) {
        _completer.complete(_prefs);
      }
    }
  }

  /// 等待就绪，最多等 [timeout]。
  ///
  /// 超时不抛异常，返回 null，调用方用默认值继续。
  Future<WhalePrefs?> ready({Duration timeout = const Duration(milliseconds: 150)}) async {
    if (isReady) return await _completer.future;
    try {
      return await _completer.future.timeout(timeout);
    } on TimeoutException {
      markBoot('prefs-timeout');
      return null;
    }
  }

  /// 本机服务根地址（不带路径）。
  String get origin {
    final port = _prefs?.serverPort ?? 3080;
    return 'http://127.0.0.1:$port';
  }

  /// 启动时要加载的地址。
  ///
  /// 优先级：上次会话 > 入口地址（含 token 的首次登录链接）> 首页。
  /// 这样已登录的用户永远不会看到 token 页，新用户也不会卡在 401。
  String get startUrl {
    final saved = _prefs?.lastUrl ?? '';
    if (saved.isNotEmpty) return _withPort(saved);

    final boot = _prefs?.bootUrl ?? '';
    if (boot.isNotEmpty) {
      final parsed = Uri.tryParse(boot);
      // 入口地址里的 token 是给服务端看的，端口必须与当前设置一致，
      // 否则改了端口之后旧链接会指向不存在的服务。
      if (parsed != null && parsed.hasScheme) {
        final port = _prefs?.serverPort ?? 3080;
        return parsed.port == port ? boot : parsed.replace(port: port).toString();
      }
    }
    return origin;
  }

  /// 把地址里的端口换成当前设置的端口；解析失败时原样返回。
  String _withPort(String raw) {
    final uri = Uri.tryParse(raw);
    if (uri == null || !uri.hasScheme) return raw;
    final port = _prefs?.serverPort ?? 3080;
    if (uri.port == port) return raw;
    return uri.replace(port: port).toString();
  }
}

/// 启动快照 provider（`main()` 里 override 成真实实例）。
final bootSnapshotProvider = Provider<BootSnapshot>((ref) {
  throw UnimplementedError('bootSnapshotProvider 必须在 main() 里 override');
});

/// 启动打点器 provider（`main()` 里 override）。
final bootClockProvider = Provider<BootClock>((ref) {
  return activeBootClock ?? BootClock();
});

/// 偏好 provider。
///
/// 这里必须是「可监听的」：启动时 prefs 还没读出来（null），读完之后要通知
/// 依赖方重建。之前用普通 `Provider` 返回 `snapshot.prefsOrNull`，那个值是
/// 一次性快照——provider 不会有任何理由重算，于是 `RootGate` 永远看到 null，
/// 首启引导压根不会出现（表现为「重装后直接进网页」）。
class PrefsNotifier extends Notifier<WhalePrefs?> {
  @override
  WhalePrefs? build() {
    var alive = true;
    ref.onDispose(() => alive = false);

    final snapshot = ref.read(bootSnapshotProvider);
    final initial = snapshot.prefsOrNull;
    if (initial != null) return initial;

    unawaited(
      snapshot.ready(timeout: const Duration(seconds: 5)).then((prefs) {
        if (alive && prefs != null) state = prefs;
      }),
    );
    return null;
  }
}

/// 偏好 provider（未就绪时为 null，就绪后自动通知）。
final whalePrefsProvider = NotifierProvider<PrefsNotifier, WhalePrefs?>(
  PrefsNotifier.new,
);

/// 主题模式。启动时若偏好还没就绪，先跟随系统，就绪后不再闪。
class ThemeModeController extends Notifier<ThemeMode> {
  @override
  ThemeMode build() {
    return ref.watch(whalePrefsProvider)?.themeMode ?? ThemeMode.system;
  }

  /// 切换并持久化。
  void select(ThemeMode mode) {
    state = mode;
    ref.read(whalePrefsProvider)?.themeMode = mode;
  }
}

/// 主题模式 provider。
final themeModeProvider = NotifierProvider<ThemeModeController, ThemeMode>(
  ThemeModeController.new,
);

/// 底栏页签：0 对话 / 1 酒馆 / 2 设置。
class TabController2 extends Notifier<int> {
  @override
  int build() {
    final saved = ref.watch(whalePrefsProvider)?.lastTab ?? 0;
    return saved.clamp(0, 2);
  }

  /// 切页签并持久化。
  void select(int index) {
    if (index < 0 || index > 2) return;
    state = index;
    ref.read(whalePrefsProvider)?.lastTab = index;
  }
}

/// 页签 provider。
final tabProvider = NotifierProvider<TabController2, int>(TabController2.new);
