import 'package:flutter/foundation.dart';

/// 冷启动打点器。
///
/// 只在内存里记时间戳，不写盘、不做 IO，因此可以在 `main()` 的第一行调用。
/// 打点的用途有两个：
///  * 调试面板里显示「点图标 → 首帧 → 可输入」的真实耗时；
///  * 验收时对照 `adb shell am start -W` 的 TotalTime 做交叉验证。
///
/// 约定：所有时间都是相对 [BootClock] 构造时刻的毫秒数。构造发生在
/// `main()` 里，因此近似于「进程起来」的时刻。系统在 Flutter 引擎初始化
/// 之前花的时间（Application.onCreate、Activity 启动、so 加载）这里看不到，
/// 那部分只能靠 `am start -W` 量。
class BootClock {
  /// 创建一个已开始计时的打点器。
  BootClock() : _watch = Stopwatch()..start();

  final Stopwatch _watch;
  final Map<String, int> _marks = <String, int>{};

  /// 所有打点，按插入顺序。
  Map<String, int> get marks => Map.unmodifiable(_marks);

  /// 第一帧（原生骨架可见）的毫秒数。
  int? get firstFrameMs => _marks['first-frame'];

  /// 输入框可用的毫秒数。
  int? get inputReadyMs => _marks['input-ready'];

  /// 网页首帧可见的毫秒数。
  int? get webVisibleMs => _marks['web-visible'];

  /// 打一个点；同一个 key 只保留第一次（幂等，便于在重建里安全调用）。
  void mark(String key) {
    _marks.putIfAbsent(key, () => _watch.elapsedMilliseconds);
  }

  /// 从构造到现在的毫秒数。
  int get elapsedMs => _watch.elapsedMilliseconds;

  /// 「点图标 → 可输入」的摘要，调试面板与日志共用。
  String describe() {
    final buffer = StringBuffer('boot');
    for (final entry in _marks.entries) {
      buffer.write('  ${entry.key}=${entry.value}ms');
    }
    return buffer.toString();
  }

  @override
  String toString() => describe();
}

/// 全局打点器，`main()` 里创建后由 provider 覆盖注入。
///
/// 这里保留一个可空的静态引用，唯一目的是让还没拿到 BuildContext 的低层
/// 代码（例如 WebViewController 的回调）能打点；UI 层一律走 provider。
BootClock? _activeBootClock;

/// 当前活动的打点器。
BootClock? get activeBootClock => _activeBootClock;

/// 设置当前活动的打点器（`main()` 调用一次）。
void installBootClock(BootClock clock) {
  _activeBootClock = clock;
}

/// 在低层代码里安全打点：没有安装打点器时静默忽略。
void markBoot(String key) {
  final clock = _activeBootClock;
  if (clock == null) {
    if (kDebugMode) {
      debugPrint('boot mark "$key" dropped: no clock installed');
    }
    return;
  }
  clock.mark(key);
}
