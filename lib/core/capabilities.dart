import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:permission_handler/permission_handler.dart';

/// 原生能力通道名。必须与 `MainActivity.kt` 里的 `channelName` 一致。
///
/// 这条通道只传「Android 没有运行时权限接口」的两项：悬浮窗
/// （`SYSTEM_ALERT_WINDOW`）与无障碍服务（Accessibility Service）。
/// 其余能力一律走 permission_handler，不重复造轮子。
const String kCapabilityChannel = 'io.github.echorum66.whalebox/capability';

/// Android 13（API 33）起，照片/通知从「存储」「安装即允许」改成运行时权限。
/// 这个分界线在下面被反复用到，单独拎出来免得写错数字。
const int kAndroid13Sdk = 33;

/// Android 6（API 23）起才有运行时权限。更老的系统上 storage 默认可用。
const int kAndroidRuntimePermissionSdk = 23;

/// 七项能力，顺序即界面顺序。
///
/// 顺序有意义：相机与相册在最前（对话里最常用），无障碍放最后（最不常用、
/// 也最容易被误开）。
enum WhaleCapability {
  camera,
  photos,
  files,
  microphone,
  notifications,
  overlay,
  accessibility,
}

/// 一项能力的真实状态。
class CapabilityStatus {
  const CapabilityStatus({
    required this.granted,
    required this.detail,
    this.permanent = false,
    this.supported = true,
  });

  /// 现在是否可用。
  final bool granted;

  /// 用户选了「不再询问」，只能去系统设置。
  final bool permanent;

  /// 这台设备/系统上是否适用（例如老 Android 没有通知权限概念）。
  final bool supported;

  /// 给人看的一句话，例如「已允许」「未授权」「系统不支持」。
  final String detail;

  /// 由布尔值推导出一句人话。
  ///
  /// detail 永远非空：界面直接拿它当副标题，空串会让卡片看起来像没加载完。
  /// 不支持的能力一律不算已授权——否则开关会显示成「开着但没用」。
  factory CapabilityStatus.resolve({
    required bool granted,
    required bool supported,
    bool permanent = false,
    String? note,
  }) {
    final suffix = (note == null || note.trim().isEmpty) ? '' : '：${note.trim()}';
    final String detail;
    if (!supported) {
      detail = '系统不支持$suffix';
    } else if (granted) {
      detail = '已允许$suffix';
    } else if (permanent) {
      detail = '已拒绝且不再询问，只能到系统设置里打开$suffix';
    } else if (suffix.isEmpty) {
      // 不带 note 时别写成「未授权」——界面上的角标已经写了，重复一遍是噪音。
      detail = '尚未授权，拨右侧开关去申请';
    } else {
      detail = '未授权$suffix';
    }
    return CapabilityStatus(
      granted: granted && supported,
      permanent: permanent && supported,
      supported: supported,
      detail: detail,
    );
  }

  /// 非 Android 平台统一长这样。
  static const CapabilityStatus unsupported =
      CapabilityStatus(granted: false, supported: false, detail: '系统不支持');

  CapabilityStatus copyWith({
    bool? granted,
    bool? permanent,
    bool? supported,
    String? detail,
  }) {
    return CapabilityStatus(
      granted: granted ?? this.granted,
      permanent: permanent ?? this.permanent,
      supported: supported ?? this.supported,
      detail: detail ?? this.detail,
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is CapabilityStatus &&
        other.granted == granted &&
        other.permanent == permanent &&
        other.supported == supported &&
        other.detail == detail;
  }

  @override
  int get hashCode => Object.hash(granted, permanent, supported, detail);

  @override
  String toString() =>
      'CapabilityStatus(granted: $granted, permanent: $permanent, '
      'supported: $supported, detail: $detail)';
}

/// 一项能力的静态描述：标题、用途、对应的桥方法、图标。
class CapabilityInfo {
  const CapabilityInfo({
    required this.capability,
    required this.title,
    required this.purpose,
    required this.bridgeMethod,
    required this.icon,
  });

  final WhaleCapability capability;

  /// 界面上的标题，例如「相机」。
  final String title;

  /// 一句话讲清「为什么需要它」，给用户看的。
  final String purpose;

  /// 对应的 `WhaleNative` 方法名；系统能力写「无（系统能力）」。
  final String bridgeMethod;

  final IconData icon;

  /// 是否真的有网页侧可调用的桥方法。
  bool get hasBridge => !bridgeMethod.startsWith('无');
}

/// 能力查询/申请的唯入口。
///
/// 读与写分开：[read] 只查不改，[request] 才会弹系统弹窗。界面上「进入页面」
/// 走 read，「拨开关」走 request，避免一进页面就连弹七个权限框。
class CapabilityService {
  CapabilityService({
    MethodChannel? channel,
    int? androidSdk,
    bool? isAndroid,
  })  : _channel = channel ?? const MethodChannel(kCapabilityChannel),
        _isAndroid = isAndroid ?? Platform.isAndroid,
        _sdkOverride = androidSdk;

  final MethodChannel _channel;
  final bool _isAndroid;
  final int? _sdkOverride;

  int? _resolvedSdk;
  bool _sdkResolved = false;

  bool get isAndroid => _isAndroid;

  /// 当前 Android SDK 版本；拿不到（或不在 Android 上）为 null。
  ///
  /// 优先用原生通道给的 `Build.VERSION.SDK_INT`（权威值）；通道不可用时退回
  /// 解析 `Platform.operatingSystemVersion`。
  ///
  /// 为什么不能只靠字符串：Android 15 的 `operatingSystemVersion` 在部分 ROM 上
  /// 是 `Android 15`，没有 `(API 35)` 那段，解析失败会让「通知」走到旧分支，
  /// 界面显示「该系统版本无需单独授权」——实际 POST_NOTIFICATIONS 没给，
  /// 用户点测试通知就会误判成功能坏了。
  int? get androidSdk {
    if (_sdkOverride != null) return _sdkOverride;
    if (!_isAndroid) return null;
    if (_sdkResolved) return _resolvedSdk;
    return parseAndroidSdk(Platform.operatingSystemVersion);
  }

  /// 进页面/申请权限前先把这个 await 掉：一次原生调用换来准确的 SDK 号。
  Future<void> ensureAndroidSdk() async {
    if (!_isAndroid || _sdkResolved || _sdkOverride != null) return;
    if (_sdkOverride != null) {
      _resolvedSdk = _sdkOverride;
      _sdkResolved = true;
      return;
    }
    final fromChannel = await _invokeInt('sdkInt');
    _resolvedSdk = fromChannel ?? parseAndroidSdk(Platform.operatingSystemVersion);
    _sdkResolved = true;
  }

  Future<int?> _invokeInt(String method) async {
    try {
      final value = await _channel.invokeMethod<int>(method);
      return value;
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  /// 从 `Android 14 (API 34)` 这类字符串里取 API 级别。纯函数，方便单测。
  static int? parseAndroidSdk(String operatingSystemVersion) {
    final match =
        RegExp(r'API[\s_]*(\d+)', caseSensitive: false).firstMatch(operatingSystemVersion);
    if (match == null) return null;
    return int.tryParse(match.group(1) ?? '');
  }

  /// 静态元数据表，顺序即 [WhaleCapability] 的声明顺序。
  static const List<CapabilityInfo> catalogue = <CapabilityInfo>[
    CapabilityInfo(
      capability: WhaleCapability.camera,
      title: '相机',
      purpose: '用来拍照并作为附件发进对话',
      bridgeMethod: 'camera',
      icon: Icons.photo_camera_outlined,
    ),
    CapabilityInfo(
      capability: WhaleCapability.photos,
      title: '相册',
      purpose: '从相册挑一张图发进对话',
      bridgeMethod: 'camera',
      icon: Icons.photo_library_outlined,
    ),
    CapabilityInfo(
      capability: WhaleCapability.files,
      title: '文件',
      purpose: '选择本地文件上传或保存导出的内容',
      bridgeMethod: 'pickFile',
      icon: Icons.folder_open_outlined,
    ),
    CapabilityInfo(
      capability: WhaleCapability.microphone,
      title: '麦克风',
      purpose: '语音输入与录音（桥方法尚未接入，先把权限备好）',
      bridgeMethod: '无（系统能力）',
      icon: Icons.mic_none_outlined,
    ),
    CapabilityInfo(
      capability: WhaleCapability.notifications,
      title: '通知',
      purpose: '把网页里的提醒推到系统通知栏',
      bridgeMethod: 'notify',
      icon: Icons.notifications_none_outlined,
    ),
    CapabilityInfo(
      capability: WhaleCapability.overlay,
      title: '悬浮窗',
      purpose: '让常驻小组件盖在其他应用上层',
      bridgeMethod: '无（系统能力）',
      icon: Icons.layers_outlined,
    ),
    CapabilityInfo(
      capability: WhaleCapability.accessibility,
      title: '手机操控',
      purpose: '系统级操作辅助，默认不需要开；开启后网页可让鲸盒代你点击界面',
      bridgeMethod: '无（系统能力）',
      icon: Icons.touch_app_outlined,
    ),
  ];

  /// 取一项能力的元数据。
  static CapabilityInfo describe(WhaleCapability capability) =>
      catalogue[capability.index];

  // ─────────────────────────── 查询 ───────────────────────────

  /// 只查不改。绝不弹系统弹窗。
  Future<CapabilityStatus> read(WhaleCapability capability) async {
    if (!_isAndroid) {
      return CapabilityStatus.resolve(
        granted: false,
        supported: false,
        note: '只有 Android 版鲸盒需要管理这些权限',
      );
    }
    await ensureAndroidSdk();

    switch (capability) {
      case WhaleCapability.overlay:
        final can = await _invokeBool('canDrawOverlays');
        if (can == null) return _channelGone();
        return CapabilityStatus.resolve(
          granted: can,
          supported: true,
          note: can ? null : '需要在系统设置里允许「显示在其他应用上层」',
        );

      case WhaleCapability.accessibility:
        // 传服务类名：原生侧用它匹配 getEnabledAccessibilityServiceList 里的
        // ComponentName。名字必须与 WhaleAccessibilityService.kt 的类名一致。
        final enabled = await _invokeBool(
          'isAccessibilityEnabled',
          <String, dynamic>{'service': 'WhaleAccessibilityService'},
        );
        if (enabled == null) return _channelGone();
        return CapabilityStatus.resolve(
          granted: enabled,
          supported: true,
          note: enabled ? null : '需要在系统设置的无障碍里手动启用鲸盒的服务',
        );

      case WhaleCapability.camera:
      case WhaleCapability.photos:
      case WhaleCapability.files:
      case WhaleCapability.microphone:
      case WhaleCapability.notifications:
        final permission = permissionFor(capability);
        if (permission == null) {
          // 系统版本上这一步不需要运行时授权（例如 Android 12 的通知）。
          return CapabilityStatus.resolve(
            granted: true,
            supported: true,
            note: versionNote(capability) ?? '该系统版本无需单独授权',
          );
        }
        final status = await _statusOf(permission);
        if (status == null) return _channelGone();
        return _mapStatus(capability, status);
    }
  }

  // ─────────────────────────── 申请 ───────────────────────────

  /// 申请一项能力。
  ///
  /// 悬浮窗与无障碍没有运行时接口，只能把用户送到系统设置页，然后**立刻**
  /// 回读一次——用户真正勾选要等回来之后，页面靠 `resumed` 再刷一遍。
  Future<CapabilityStatus> request(WhaleCapability capability) async {
    if (!_isAndroid) {
      return CapabilityStatus.resolve(
        granted: false,
        supported: false,
        note: '只有 Android 版鲸盒需要管理这些权限',
      );
    }
    await ensureAndroidSdk();

    switch (capability) {
      case WhaleCapability.overlay:
        await _invoke('openOverlaySettings');
        return read(capability);

      case WhaleCapability.accessibility:
        await _invoke('openAccessibilitySettings');
        return read(capability);

      case WhaleCapability.camera:
      case WhaleCapability.photos:
      case WhaleCapability.files:
      case WhaleCapability.microphone:
      case WhaleCapability.notifications:
        final permission = permissionFor(capability);
        if (permission == null) {
          return CapabilityStatus.resolve(
            granted: true,
            supported: true,
            note: versionNote(capability) ?? '该系统版本无需单独授权',
          );
        }
        final status = await _requestOf(permission);
        if (status == null) return _channelGone();
        return _mapStatus(capability, status);
    }
  }

  // ─────────────────────────── 跳设置 ───────────────────────────

  /// 把用户送到能改这项能力的地方。
  ///
  /// 相机/相册/文件/麦克风/通知 → 应用详情页（那里权限列表最全）；
  /// 悬浮窗 → 悬浮窗授权页；无障碍 → 无障碍设置页。
  Future<void> openSystemSettings(WhaleCapability capability) async {
    if (!_isAndroid) return;
    final method = switch (capability) {
      WhaleCapability.overlay => 'openOverlaySettings',
      WhaleCapability.accessibility => 'openAccessibilitySettings',
      WhaleCapability.camera ||
      WhaleCapability.photos ||
      WhaleCapability.files ||
      WhaleCapability.microphone ||
      WhaleCapability.notifications =>
        'openAppDetailsSettings',
    };
    final opened = await _invoke(method);
    if (opened) return;
    // 通道不在（比如桌面调试）时退到插件自带的应用设置入口，聊胜于无。
    try {
      await openAppSettings();
    } on PlatformException {
      // 连插件都没有：界面上的提示已经说清「请到系统设置里手动打开」。
    } on MissingPluginException {
      // 同上。
    }
  }

  // ─────────────────────────── 内部映射 ───────────────────────────

  /// 能力 → permission_handler 的枚举。返回 null 表示「系统版本不需要授权」。
  ///
  /// 版本映射：
  /// - 相册/文件：Android 13+ 用 `photos`，以下用 `storage`；文件在 13+ 只拿到
  ///   图片范围，不做全盘（Android 11 起全盘本来也要 MANAGE_EXTERNAL_STORAGE 特批）。
  /// - 通知：Android 13+ 才有 `notification` 运行时权限，以下直接视为允许。
  Permission? permissionFor(WhaleCapability capability) {
    final sdk = androidSdk;
    final modern = sdk != null && sdk >= kAndroid13Sdk;
    // sdk 未知时按「有运行时权限」处理：storage 在所有版本都能查，
    // 而 photos 在旧系统上会给出误导性的结果。
    final runtimePermission = sdk == null || sdk >= kAndroidRuntimePermissionSdk;

    switch (capability) {
      case WhaleCapability.camera:
        return Permission.camera;
      case WhaleCapability.microphone:
        return Permission.microphone;
      case WhaleCapability.photos:
      case WhaleCapability.files:
        if (modern) return Permission.photos;
        return runtimePermission ? Permission.storage : null;
      case WhaleCapability.notifications:
        return modern ? Permission.notification : null;
      case WhaleCapability.overlay:
      case WhaleCapability.accessibility:
        return null;
    }
  }

  /// 版本相关的补充说明，拼在 detail 后面。
  String? versionNote(WhaleCapability capability) {
    final sdk = androidSdk;
    if (sdk == null) return null;
    final modern = sdk >= kAndroid13Sdk;
    switch (capability) {
      case WhaleCapability.photos:
        return modern
            ? 'Android 13+ 申请「照片和视频」权限'
            : 'Android 12 及以下借用「存储」权限';
      case WhaleCapability.files:
        return modern
            ? 'Android 13+ 只能按「图片」授权，系统不再提供全盘文件权限'
            : 'Android 12 及以下按「存储」授权，可读取共享目录';
      case WhaleCapability.notifications:
        return modern ? null : 'Android 12 及以下没有通知运行时权限，安装即允许';
      case WhaleCapability.camera:
      case WhaleCapability.microphone:
      case WhaleCapability.overlay:
      case WhaleCapability.accessibility:
        return null;
    }
  }

  CapabilityStatus _mapStatus(
    WhaleCapability capability,
    PermissionStatus status,
  ) {
    if (status.isRestricted) {
      return CapabilityStatus.resolve(
        granted: false,
        supported: false,
        note: '系统策略限制了这项权限',
      );
    }
    // `isLimited`：Android 14 的「仅选择的照片」在插件里算 granted，
    // 但语义上仍是可用的（能读用户选的那几张），所以按已授权处理。
    final granted = status.isGranted || status.isLimited;
    return CapabilityStatus.resolve(
      granted: granted,
      supported: true,
      permanent: status.isPermanentlyDenied,
      note: granted ? versionNote(capability) : null,
    );
  }

  CapabilityStatus _channelGone() => CapabilityStatus.resolve(
        granted: false,
        supported: false,
        note: '拿不到系统状态（原生通道不可用）',
      );

  Future<PermissionStatus?> _statusOf(Permission permission) async {
    try {
      return await permission.status;
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  Future<PermissionStatus?> _requestOf(Permission permission) async {
    try {
      return await permission.request();
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  /// 调通道取布尔值；通道不在或原生抛错都返回 null，绝不往上冒异常。
  Future<bool?> _invokeBool(
    String method, [
    Map<String, dynamic>? arguments,
  ]) async {
    try {
      return await _channel.invokeMethod<bool>(method, arguments);
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  /// 调一个「打开设置」类方法，返回是否真的调通。
  Future<bool> _invoke(String method) async {
    try {
      await _channel.invokeMethod<Object?>(method);
      return true;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }
}

/// 页面与页面之外的唯一入口。
final capabilityServiceProvider = Provider<CapabilityService>(
  (ref) => CapabilityService(),
);

/// 单项能力的可监听状态：别处（例如网页桥）要判断「现在能不能拍照」时读它。
final capabilityStatusProvider =
    FutureProvider.family<CapabilityStatus, WhaleCapability>(
  (ref, capability) =>
      ref.watch(capabilityServiceProvider).read(capability),
);
