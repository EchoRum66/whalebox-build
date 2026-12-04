import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:whalebox/core/boot_clock.dart';
import 'package:whalebox/core/whale_prefs.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('BootClock', () {
    test('打点是幂等的，同一个 key 只保留第一次', () {
      final clock = BootClock()
        ..mark('first-frame')
        ..mark('first-frame');
      expect(clock.marks.containsKey('first-frame'), isTrue);
      expect(clock.firstFrameMs, isNotNull);
    });

    test('describe 包含所有打点', () {
      final clock = BootClock()
        ..mark('main')
        ..mark('first-frame');
      final text = clock.describe();
      expect(text, contains('main='));
      expect(text, contains('first-frame='));
    });

    test('未打点的耗时为 null，不抛异常', () {
      final clock = BootClock();
      expect(clock.inputReadyMs, isNull);
      expect(clock.webVisibleMs, isNull);
    });
  });

  group('BootSnapshot', () {
    setUp(() {
      SharedPreferences.setMockInitialValues(<String, Object>{});
    });

    test('没有上次会话时回到首页', () async {
      final snapshot = BootSnapshot();
      await snapshot.hydrate();
      expect(snapshot.startUrl, 'http://127.0.0.1:3080');
      expect(snapshot.origin, 'http://127.0.0.1:3080');
    });

    test('有上次会话地址时直接回到那个地址', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'wbx.lastUrl': 'http://127.0.0.1:3080/#/session/abc',
      });
      final snapshot = BootSnapshot();
      await snapshot.hydrate();
      expect(snapshot.startUrl, 'http://127.0.0.1:3080/#/session/abc');
    });

    test('端口改过之后，旧地址里的端口跟着换', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'wbx.lastUrl': 'http://127.0.0.1:3080/s/abc',
        'wbx.serverPort': 3999,
      });
      final snapshot = BootSnapshot();
      await snapshot.hydrate();
      expect(snapshot.startUrl, 'http://127.0.0.1:3999/s/abc');
      expect(snapshot.origin, 'http://127.0.0.1:3999');
    });

    test('偏好读取失败时不阻塞启动，退回默认地址', () async {
      final snapshot = BootSnapshot();
      // 不调 hydrate：模拟「读盘超时」。
      final prefs = await snapshot.ready(timeout: const Duration(milliseconds: 1));
      expect(prefs, isNull);
      expect(snapshot.startUrl, 'http://127.0.0.1:3080');
    });
  });

  group('WhalePrefs', () {
    setUp(() {
      SharedPreferences.setMockInitialValues(<String, Object>{});
    });

    test('默认值合理', () async {
      final prefs = await WhalePrefs.open();
      expect(prefs.serverPort, 3080);
      expect(prefs.themeMode, ThemeMode.system);
      expect(prefs.lastTab, 0);
      expect(prefs.webTextZoom, 100);
      expect(prefs.lastUrl, '');
    });

    test('写入后能读回，clear 之后回到默认', () async {
      final prefs = await WhalePrefs.open();
      prefs
        ..serverPort = 4000
        ..lastUrl = 'http://127.0.0.1:4000/s/1'
        ..themeMode = ThemeMode.dark
        ..webTextZoom = 120;
      expect(prefs.serverPort, 4000);
      expect(prefs.themeMode, ThemeMode.dark);
      expect(prefs.webTextZoom, 120);

      await prefs.clear();
      expect(prefs.serverPort, 3080);
      expect(prefs.themeMode, ThemeMode.system);
      expect(prefs.webTextZoom, 100);
      expect(prefs.lastUrl, '');
    });
  });
}
