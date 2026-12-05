/// 系统权限按「用来做什么」分组（照 dsh-go `app/lib/state/access_state.dart` 整套搬）。
///
/// 为什么要有这一层：引导里问用户的是**事情**（「想让鲸盒帮你做哪些事」），
/// 不是权限名。一个功能往往要好几项权限，一个权限也可能被两个功能共用
/// （通知既服务「手机操控」也服务「后台持续运行」）。
///
/// ```
///   读写手机里的文件  storage
///   桌宠与悬浮窗     overlay
///   手机操控        accessibility · notifications · popup(vivo, 小米)
///   后台持续运行     notifications · battery · vendorBackground · autostart(vivo, 小米)
///   语音输入        mic
/// ```
///
/// 这里只做「读」和「打开」的编排，检测与跳转全部落到鲸盒已有的
/// [CapabilityService] 与 capability 通道上——所以在这里看到的授权状态，
/// 就是功能真正拿到的状态。
library;

import 'package:flutter/services.dart';

import '../core/capabilities.dart';

/// 首次引导里勾的东西：鲸盒**做的事**，不是权限名。
enum AccessFeature { files, pet, phone, background, voice }

/// 这台设备上给哪些功能。鲸盒只有 Android，固定五项（HarmonyOS/iOS 那套
/// alerts / systemActions 分支不存在，不搬）。
List<AccessFeature> accessFeaturesFor() => const <AccessFeature>[
      AccessFeature.files,
      AccessFeature.pet,
      AccessFeature.phone,
      AccessFeature.background,
      AccessFeature.voice,
    ];

/// 「语音输入」是否意味着要下一个离线模型。Android 上是要的。
bool accessVoiceDownloads() => true;

/// 一项系统权限，或一个厂商开关，按 walk 顺序排列：
/// 系统弹窗 → 系统设置页 → 厂商自己的页 → 悬浮窗（开着无障碍时，桌宠不需要别的）。
enum AccessItem {
  mic,
  storage,
  notifications,
  battery,
  vendorBackground,
  autostart,
  accessibility,
  popup,
  overlay;

  /// 厂商自己的开关：没有 API 能读，用户说了才算。
  bool get vendor => vendorWire != null;

  /// 原生侧（`VendorSettings`）用的键。
  String? get vendorWire => switch (this) {
        vendorBackground => 'background',
        autostart => 'autostart',
        popup => 'popup',
        _ => null,
      };
}

/// 一项现在处于什么状态。
enum AccessState {
  /// 检测到开着。
  on,

  /// 检测到关着。
  off,

  /// 厂商开关，用户去过并说设好了（[AccessItem.vendor]）。
  visited,

  /// 厂商开关，还没去过。
  unknown;

  /// 不用再做什么了。
  bool get settled => this == on || this == visited;
}

/// 各家 ROM 自己的开关（键与原生 `VendorSettings` 一致）。
/// 华为/荣耀把自启与后台放在同一页；OPPO 全在应用详情页；
/// 三星的「不受限制」就是系统的电池豁免。
const vendorSwitches = <String, List<AccessItem>>{
  'vivo': [AccessItem.vendorBackground, AccessItem.autostart, AccessItem.popup],
  'xiaomi': [AccessItem.vendorBackground, AccessItem.autostart, AccessItem.popup],
  'huawei': [AccessItem.vendorBackground],
  'honor': [AccessItem.vendorBackground],
  'oppo': [AccessItem.vendorBackground],
};

/// [feature] 在这台 [vendor] 的机器上要哪些项，按 walk 顺序。
List<AccessItem> accessItemsFor(AccessFeature feature, String? vendor) {
  final own = vendorSwitches[vendor] ?? const <AccessItem>[];
  final items = switch (feature) {
    AccessFeature.files => <AccessItem>[AccessItem.storage],
    AccessFeature.pet => <AccessItem>[AccessItem.overlay],
    AccessFeature.phone => <AccessItem>[
        AccessItem.accessibility,
        AccessItem.notifications,
        AccessItem.popup,
      ],
    AccessFeature.background => <AccessItem>[
        AccessItem.notifications,
        AccessItem.battery,
        AccessItem.vendorBackground,
        AccessItem.autostart,
      ],
    AccessFeature.voice => <AccessItem>[AccessItem.mic],
  };
  return <AccessItem>[
    for (final item in AccessItem.values)
      if (items.contains(item) && (!item.vendor || own.contains(item))) item,
  ];
}

/// [features] 需要的全部项，每项只出现一次，按 walk 顺序。
///
/// **walk 的项数由这里算出来**，不写死：勾「手机操控 + 后台持续运行」在小米上
/// 会走 accessibility / notifications / popup / battery / vendorBackground /
/// autostart 六项，在 Pixel 上只有三项。
List<AccessItem> accessWalk(Iterable<AccessFeature> features, String? vendor) {
  final wanted = <AccessItem>{
    for (final f in features) ...accessItemsFor(f, vendor),
  };
  return <AccessItem>[
    for (final item in AccessItem.values)
      if (wanted.contains(item)) item,
  ];
}

/// 手机此刻的状态。null 表示这台机器读不到（该项就不摆出来）。
class AccessReadings {
  const AccessReadings({
    this.vendor,
    this.appLabel,
    this.mic,
    this.storage,
    this.notifications,
    this.battery,
    this.accessibility,
    this.overlay,
    this.overlayBlocked = false,
    this.sdk,
    this.manufacturer,
    this.metered,
  });

  /// `vivo` / `xiaomi` / `huawei` / `honor` / `oppo` / `samsung`；其它为 null。
  final String? vendor;

  /// 系统设置里这个 App 的名字。
  final String? appLabel;

  final bool? mic;
  final bool? storage;
  final bool? notifications;
  final bool? battery;
  final bool? accessibility;

  /// 能盖在别的 App 上层（权限，或者无障碍已开）。
  final bool? overlay;

  /// 系统说允许、窗口却被拒：厂商自己的浮窗开关没开（vivo）。
  final bool overlayBlocked;

  final int? sdk;
  final String? manufacturer;

  /// 在移动数据上（下载要花用户的钱）。
  final bool? metered;

  bool? granted(AccessItem item) => switch (item) {
        AccessItem.mic => mic,
        AccessItem.storage => storage,
        AccessItem.notifications => notifications,
        AccessItem.battery => battery,
        AccessItem.accessibility => accessibility,
        AccessItem.overlay => overlay,
        AccessItem.vendorBackground ||
        AccessItem.autostart ||
        AccessItem.popup =>
          null,
      };
}

/// [item] 现在的状态；这台机器读不到时为 null（该项不摆出来）。
/// 厂商开关不读系统，用户说设好了就是 [AccessState.visited]。
AccessState? accessStateOf(
  AccessItem item,
  AccessReadings readings,
  Set<AccessItem> visited,
) {
  if (item.vendor) {
    return visited.contains(item) ? AccessState.visited : AccessState.unknown;
  }
  return switch (readings.granted(item)) {
    true => AccessState.on,
    false => AccessState.off,
    null => null,
  };
}

/// Android 13（API 33）起，侧载安装的 App 想开无障碍会先被「受限制的设置」挡住。
///
/// 鲸盒没法可靠判断自己是不是侧载（安装来源各家不同），所以只要 SDK ≥ 33
/// 就**先按可能会挡**处理：真的没挡时提示条不会出现（开关一拨就开了），
/// 挡了才有用——这个方向的误判没有代价。
bool mayNeedRestrictedSettings(int? sdk) => (sdk ?? 0) >= 33;

/// 「先允许受限制的设置」走到第几步（1 起点）：1 在无障碍里点一下灰掉的开关，
/// 2 在应用信息里允许，3 回去打开；没有东西挡在前面时为 null。
///
/// 系统说了就按系统的；否则在这类机器上，只有「去过无障碍但开关还是没开」之后
/// 才提示——那一次去就是第 1 步。
int? restrictedStep({
  required bool mayNeed,
  required bool tried,
  required bool wasRestricted,
  required bool appInfoVisited,
}) {
  if (!mayNeed || !tried) return null;
  if (wasRestricted) return appInfoVisited ? 3 : 2;
  return appInfoVisited ? 3 : 2;
}

// ── 读与打开 ────────────────────────────────────────────────────────────────

/// 读每一项、打开每一项该去的地方。
abstract class AccessDriver {
  Future<AccessReadings> read();

  /// [item] 的系统弹窗；没有再退到设置页。[again] 表示上次被拒之后再来，
  /// 这时候弹窗已经弹不出来了，只能去设置页。返回 false 表示什么都没打开。
  Future<bool> open(AccessItem item, {bool again = false});

  /// 本应用的系统信息页（「允许受限制的设置」）。
  Future<bool> openAppInfo();
}

/// 真机：走鲸盒已有的 capability 通道。
class WhaleAccessDriver implements AccessDriver {
  const WhaleAccessDriver(this.service);

  final CapabilityService service;

  /// 原生 capability 通道（悬浮窗、设置页、电池、厂商页都挂在上面）。
  static const MethodChannel _cap = MethodChannel('io.github.echorum66.whalebox/capability');

  static Future<T?> _safe<T>(Future<T?> Function() read) async {
    try {
      return await read();
    } catch (_) {
      return null;
    }
  }

  Future<bool?> _readCapability(WhaleCapability capability) async {
    final status = await _safe(() => service.read(capability));
    if (status == null || !status.supported) return null;
    return status.granted;
  }

  Future<bool?> _readBattery() => _safe(() async {
        final value = await _cap.invokeMethod<bool>('batteryExempt');
        return value;
      });

  @override
  Future<AccessReadings> read() async {
    await service.ensureAndroidSdk();
    final info = _safe(() async => <String, Object?>{
          'vendor': await _cap.invokeMethod<String>('vendor'),
          'appLabel': await _cap.invokeMethod<String>('appLabel'),
          'metered': await _cap.invokeMethod<bool>('networkMetered'),
        });
    final mic = _readCapability(WhaleCapability.microphone);
    final storage = _readCapability(WhaleCapability.files);
    final notify = _readCapability(WhaleCapability.notifications);
    final a11y = _readCapability(WhaleCapability.accessibility);
    final overlay = _readCapability(WhaleCapability.overlay);
    final battery = _readBattery();
    final meta = await info;
    return AccessReadings(
      vendor: meta?['vendor'] as String?,
      appLabel: meta?['appLabel'] as String?,
      metered: meta?['metered'] as bool?,
      mic: await mic,
      storage: await storage,
      notifications: await notify,
      accessibility: await a11y,
      overlay: await overlay,
      battery: await battery,
      sdk: service.androidSdk,
      manufacturer: meta?['vendor'] as String?,
    );
  }

  @override
  Future<bool> open(AccessItem item, {bool again = false}) async {
    final opened = await _safe<bool>(() async {
      switch (item) {
        case AccessItem.mic:
          final status = await service.request(WhaleCapability.microphone);
          if (status.permanent) {
            await service.openSystemSettings(WhaleCapability.microphone);
          }
          return true;
        case AccessItem.storage:
          final status = await service.request(WhaleCapability.files);
          // 被拒之后弹窗不再出现，只能去应用详情页。
          if (!status.granted && again) {
            await _cap.invokeMethod<Object?>('openAppDetailsSettings');
          }
          return true;
        case AccessItem.notifications:
          if (again) {
            await service.openSystemSettings(WhaleCapability.notifications);
            return true;
          }
          await service.request(WhaleCapability.notifications);
          return true;
        case AccessItem.battery:
          final ok = await _cap.invokeMethod<bool>('requestBatteryExempt');
          return ok ?? false;
        case AccessItem.vendorBackground:
        case AccessItem.autostart:
        case AccessItem.popup:
          final ok = await _cap.invokeMethod<bool>(
            'openVendorSettings',
            <String, dynamic>{'switch': item.vendorWire},
          );
          return ok ?? false;
        case AccessItem.accessibility:
          await service.openSystemSettings(WhaleCapability.accessibility);
          return true;
        case AccessItem.overlay:
          final status = await service.request(WhaleCapability.overlay);
          if (!status.granted) {
            await service.openSystemSettings(WhaleCapability.overlay);
          }
          return true;
      }
    });
    return opened ?? false;
  }

  @override
  Future<bool> openAppInfo() async {
    final ok = await _safe(
      () => _cap.invokeMethod<Object?>('openAppDetailsSettings'),
    );
    return ok != null;
  }
}
