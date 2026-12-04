import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:whalebox/core/capabilities.dart';
import 'package:whalebox/pages/permissions/permissions_page.dart';

/// 只测纯逻辑与本地 mock 的通道往返：不碰真机权限、不依赖 Android 运行时。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const MethodChannel channel = MethodChannel(kCapabilityChannel);

  TestDefaultBinaryMessenger messenger() =>
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  group('元数据表', () {
    test('七个能力都有元数据，标题与用途非空且不重复', () {
      expect(
        CapabilityService.catalogue.length,
        WhaleCapability.values.length,
        reason: '每一项能力都要在 catalogue 里有一行',
      );

      for (final capability in WhaleCapability.values) {
        final info = CapabilityService.describe(capability);
        expect(info.capability, capability);
        expect(info.title.trim().isNotEmpty, isTrue, reason: '${capability.name} 缺标题');
        expect(info.purpose.trim().isNotEmpty, isTrue, reason: '${capability.name} 缺用途');
        expect(
          info.bridgeMethod.trim().isNotEmpty,
          isTrue,
          reason: '${capability.name} 缺 bridgeMethod',
        );
      }

      final titles = CapabilityService.catalogue
          .map((info) => info.title)
          .toList(growable: false);
      expect(titles.toSet().length, titles.length, reason: '标题不能重复');

      final purposes = CapabilityService.catalogue
          .map((info) => info.purpose)
          .toList(growable: false);
      expect(purposes.toSet().length, purposes.length, reason: '用途不能重复');
    });

    test('顺序固定：与枚举声明顺序一致', () {
      expect(
        CapabilityService.catalogue.map((info) => info.capability).toList(),
        <WhaleCapability>[
          WhaleCapability.camera,
          WhaleCapability.photos,
          WhaleCapability.files,
          WhaleCapability.microphone,
          WhaleCapability.notifications,
          WhaleCapability.overlay,
          WhaleCapability.accessibility,
        ],
      );
    });

    test('bridgeMethod 与 WhaleNative 的实际方法一一对应', () {
      const Map<WhaleCapability, String> expected = <WhaleCapability, String>{
        WhaleCapability.camera: 'camera',
        WhaleCapability.photos: 'camera',
        WhaleCapability.files: 'pickFile',
        WhaleCapability.microphone: '无（系统能力）',
        WhaleCapability.notifications: 'notify',
        WhaleCapability.overlay: '无（系统能力）',
        WhaleCapability.accessibility: '无（系统能力）',
      };

      for (final entry in expected.entries) {
        expect(
          CapabilityService.describe(entry.key).bridgeMethod,
          entry.value,
          reason: '${entry.key.name} 的桥方法名不符',
        );
      }
    });

    test('hasBridge 与「无（系统能力）」前缀一致', () {
      for (final info in CapabilityService.catalogue) {
        expect(
          info.hasBridge,
          !info.bridgeMethod.startsWith('无'),
          reason: '${info.title} 的 hasBridge 判断有误',
        );
      }
      expect(
        CapabilityService.describe(WhaleCapability.overlay).hasBridge,
        isFalse,
      );
      expect(
        CapabilityService.describe(WhaleCapability.accessibility).hasBridge,
        isFalse,
      );
      expect(CapabilityService.describe(WhaleCapability.camera).hasBridge, isTrue);
    });
  });

  group('CapabilityStatus', () {
    test('granted / permanent / 不支持 三种组合的 detail 都非空', () {
      final granted = CapabilityStatus.resolve(
        granted: true,
        supported: true,
      );
      final pending = CapabilityStatus.resolve(
        granted: false,
        supported: true,
      );
      final permanent = CapabilityStatus.resolve(
        granted: false,
        supported: true,
        permanent: true,
      );
      final unsupported = CapabilityStatus.resolve(
        granted: true, // 故意传 true：不支持的能力必须被压回 false
        supported: false,
      );

      for (final status in <CapabilityStatus>[
        granted,
        pending,
        permanent,
        unsupported,
      ]) {
        expect(status.detail.trim().isNotEmpty, isTrue);
      }

      expect(granted.detail, contains('已允许'));
      expect(pending.detail, contains('尚未授权'));
      expect(permanent.detail, contains('不再询问'));
      expect(unsupported.detail, contains('系统不支持'));
    });

    test('不支持的能力永远不会显示成已授权', () {
      final status = CapabilityStatus.resolve(granted: true, supported: false);
      expect(status.granted, isFalse);
      expect(status.permanent, isFalse);
      expect(status.supported, isFalse);
    });

    test('permanent 只在支持的前提下成立', () {
      final status = CapabilityStatus.resolve(
        granted: false,
        supported: false,
        permanent: true,
      );
      expect(status.permanent, isFalse);
    });

    test('note 会被拼进 detail，空串不会留下多余的冒号', () {
      final withNote = CapabilityStatus.resolve(
        granted: true,
        supported: true,
        note: 'Android 13+ 申请「照片和视频」权限',
      );
      expect(withNote.detail, endsWith('：Android 13+ 申请「照片和视频」权限'));

      final blankNote = CapabilityStatus.resolve(
        granted: true,
        supported: true,
        note: '   ',
      );
      expect(blankNote.detail, '已允许');
      expect(blankNote.detail.contains('：'), isFalse);
    });

    test('值相等性与 hashCode 一致（FutureProvider 靠它判重）', () {
      const a = CapabilityStatus(granted: true, detail: '已允许');
      const b = CapabilityStatus(granted: true, detail: '已允许');
      final c = b.copyWith(detail: '未授权');
      expect(a, b);
      expect(a.hashCode, b.hashCode);
      expect(a == c, isFalse);
      expect(CapabilityStatus.unsupported.supported, isFalse);
    });
  });

  group('parseAndroidSdk', () {
    test('从 operatingSystemVersion 里抠 API 级别', () {
      expect(CapabilityService.parseAndroidSdk('Android 14 (API 34)'), 34);
      expect(CapabilityService.parseAndroidSdk('Android 9 (API 28)'), 28);
      expect(CapabilityService.parseAndroidSdk('Android 13 (API 33)'), 33);
    });

    test('抠不出来返回 null，不瞎猜', () {
      expect(CapabilityService.parseAndroidSdk('Windows 11 (10.0.26100)'), isNull);
      expect(CapabilityService.parseAndroidSdk('Android 12'), isNull);
      expect(CapabilityService.parseAndroidSdk(''), isNull);
    });
  });

  group('版本映射', () {
    test('Android 13+ 相册/文件走 photos，通知走 notification', () {
      final service = CapabilityService(isAndroid: true, androidSdk: 34);
      expect(service.permissionFor(WhaleCapability.photos), Permission.photos);
      expect(service.permissionFor(WhaleCapability.files), Permission.photos);
      expect(
        service.permissionFor(WhaleCapability.notifications),
        Permission.notification,
      );
      expect(service.permissionFor(WhaleCapability.camera), Permission.camera);
      expect(
        service.permissionFor(WhaleCapability.microphone),
        Permission.microphone,
      );
    });

    test('Android 12 及以下相册/文件走 storage，通知无需授权', () {
      final service = CapabilityService(isAndroid: true, androidSdk: 31);
      expect(service.permissionFor(WhaleCapability.photos), Permission.storage);
      expect(service.permissionFor(WhaleCapability.files), Permission.storage);
      expect(service.permissionFor(WhaleCapability.notifications), isNull);
      expect(
        service.versionNote(WhaleCapability.notifications),
        contains('安装即允许'),
      );
    });

    test('Android 6 以下没有运行时权限，storage 视为不需要', () {
      final service = CapabilityService(isAndroid: true, androidSdk: 21);
      expect(service.permissionFor(WhaleCapability.photos), isNull);
      expect(service.permissionFor(WhaleCapability.files), isNull);
      // 相机从 API 1 就有权限声明，老系统上申请即允许，仍走 request。
      expect(service.permissionFor(WhaleCapability.camera), Permission.camera);
    });

    test('悬浮窗与无障碍没有 permission_handler 枚举', () {
      final service = CapabilityService(isAndroid: true, androidSdk: 34);
      expect(service.permissionFor(WhaleCapability.overlay), isNull);
      expect(service.permissionFor(WhaleCapability.accessibility), isNull);
    });
  });

  group('非 Android', () {
    test('一律 unsupported，且不碰通道', () async {
      final service = CapabilityService(isAndroid: false);
      for (final capability in WhaleCapability.values) {
        final status = await service.read(capability);
        expect(status.supported, isFalse, reason: capability.name);
        expect(status.granted, isFalse, reason: capability.name);
        expect(status.detail.trim().isNotEmpty, isTrue);
      }
    });
  });

  group('原生命中通道的降级', () {
    tearDown(() {
      messenger().setMockMethodCallHandler(channel, null);
    });

    test('悬浮窗：通道返回布尔值就照实映射', () async {
      messenger().setMockMethodCallHandler(channel, (MethodCall call) async {
        if (call.method == 'canDrawOverlays') return true;
        if (call.method == 'isAccessibilityEnabled') return false;
        return null;
      });

      final service = CapabilityService(isAndroid: true, androidSdk: 34);
      final overlay = await service.read(WhaleCapability.overlay);
      expect(overlay.supported, isTrue);
      expect(overlay.granted, isTrue);

      final accessibility = await service.read(WhaleCapability.accessibility);
      expect(accessibility.supported, isTrue);
      expect(accessibility.granted, isFalse);
      expect(accessibility.detail.trim().isNotEmpty, isTrue);
    });

    test('申请悬浮窗会先调 openOverlaySettings，再回读状态', () async {
      final calls = <String>[];
      messenger().setMockMethodCallHandler(channel, (MethodCall call) async {
        calls.add(call.method);
        if (call.method == 'canDrawOverlays') return false;
        if (call.method == 'openOverlaySettings') return true;
        return null;
      });

      final service = CapabilityService(isAndroid: true, androidSdk: 34);
      final status = await service.request(WhaleCapability.overlay);
      expect(calls, <String>['openOverlaySettings', 'canDrawOverlays']);
      expect(status.supported, isTrue);
      expect(status.granted, isFalse);
    });

    test('通道不存在时降级成 unsupported，不抛异常', () async {
      messenger().setMockMethodCallHandler(channel, null);

      final service = CapabilityService(isAndroid: true, androidSdk: 34);
      for (final capability in <WhaleCapability>[
        WhaleCapability.overlay,
        WhaleCapability.accessibility,
      ]) {
        final status = await service.read(capability);
        expect(status.supported, isFalse, reason: capability.name);
        expect(status.granted, isFalse, reason: capability.name);
        expect(status.detail.trim().isNotEmpty, isTrue);
      }
    });
  });

  group('页面冒烟', () {
    testWidgets('非 Android 环境下七项都能渲染，不崩、不弹窗', (tester) async {
      // 七张卡片比默认 800 高的测试视口高，ListView 会懒构建、
      // 后面的行不实例化。这里把视口拉高，让七项一次性参与布局。
      tester.view.physicalSize = const Size(1000, 3600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        const ProviderScope(
          child: MaterialApp(home: PermissionsPage()),
        ),
      );
      // 首帧后 postFrame 才发查询；给足几帧让它把结果落进状态，不用
      // pumpAndSettle——顶部转圈是无限动画，settle 会超时。
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump(const Duration(milliseconds: 100));

      expect(find.text('手机权限与能力'), findsOneWidget);
      for (final info in CapabilityService.catalogue) {
        expect(find.text(info.title), findsOneWidget, reason: '${info.title} 没渲染');
      }
      expect(find.text('已授权 0/7'), findsOneWidget);

      // 不支持的能力开关必须是禁用的，不能让人点了没反应。
      final switches = tester.widgetList<Switch>(find.byType(Switch));
      expect(switches.length, WhaleCapability.values.length);
      expect(switches.every((widget) => widget.onChanged == null), isTrue);
      expect(find.text('不支持'), findsNWidgets(WhaleCapability.values.length));
    });

    testWidgets('混合状态：已授权项开关打开，未授权项带「未授权」角标', (tester) async {
      tester.view.physicalSize = const Size(1000, 3600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      const grantedCaps = <WhaleCapability>{
        WhaleCapability.camera,
        WhaleCapability.photos,
        WhaleCapability.files,
        WhaleCapability.microphone,
      };
      final service = _StubCapabilityService(<WhaleCapability, CapabilityStatus>{
        for (final capability in WhaleCapability.values)
          capability: CapabilityStatus.resolve(
            granted: grantedCaps.contains(capability),
            supported: true,
          ),
      });

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            capabilityServiceProvider.overrideWithValue(service),
          ],
          child: const MaterialApp(home: PermissionsPage()),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(find.text('已授权 4/7'), findsOneWidget);
      expect(find.text('未授权'), findsNWidgets(3));

      final switches = tester.widgetList<Switch>(find.byType(Switch)).toList();
      expect(switches.length, WhaleCapability.values.length);
      expect(switches.where((widget) => widget.value).length, 4);
    });

    testWidgets('拨到「关」只解释 + 给入口，不真的去撤销权限', (tester) async {
      tester.view.physicalSize = const Size(1000, 3600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final service = _StubCapabilityService(<WhaleCapability, CapabilityStatus>{
        for (final capability in WhaleCapability.values)
          capability: CapabilityStatus.resolve(granted: true, supported: true),
      });

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            capabilityServiceProvider.overrideWithValue(service),
          ],
          child: const MaterialApp(home: PermissionsPage()),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      await tester.tap(find.byType(Switch).first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('系统不允许应用自己收回权限，请到设置里关闭'), findsOneWidget);
      expect(service.requested, isEmpty, reason: '关开关不应该触发申请');
      // 开关必须仍是「开」——Android 不让应用自己收回。
      final firstSwitch = tester.widget<Switch>(find.byType(Switch).first);
      expect(firstSwitch.value, isTrue);
    });

    testWidgets('拨到「开」会调用 request，「去系统设置」会走 openSystemSettings', (tester) async {
      tester.view.physicalSize = const Size(1000, 3600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final service = _StubCapabilityService(<WhaleCapability, CapabilityStatus>{
        for (final capability in WhaleCapability.values)
          capability: CapabilityStatus.resolve(granted: false, supported: true),
      });

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            capabilityServiceProvider.overrideWithValue(service),
          ],
          child: const MaterialApp(home: PermissionsPage()),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      await tester.tap(find.byType(Switch).first);
      await tester.pump();
      expect(service.requested, <WhaleCapability>[WhaleCapability.camera]);

      await tester.tap(find.text('去系统设置').first);
      await tester.pump();
      expect(service.opened, <WhaleCapability>[WhaleCapability.camera]);
    });
  });
}

/// 只在测试里用的替身：把平台查询换成固定答案，用来验证页面的状态分支。
class _StubCapabilityService extends CapabilityService {
  _StubCapabilityService(this.states) : super(isAndroid: false, androidSdk: 34);

  final Map<WhaleCapability, CapabilityStatus> states;
  final List<WhaleCapability> requested = <WhaleCapability>[];
  final List<WhaleCapability> opened = <WhaleCapability>[];

  @override
  Future<CapabilityStatus> read(WhaleCapability capability) async =>
      states[capability]!;

  @override
  Future<CapabilityStatus> request(WhaleCapability capability) async {
    requested.add(capability);
    return states[capability]!;
  }

  @override
  Future<void> openSystemSettings(WhaleCapability capability) async {
    opened.add(capability);
  }
}
