import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:whalebox/native/native_services.dart';

/// 桥的契约测试。
///
/// 这三份清单必须永远一致：
///  1. Dart 侧 [NativeServices.allowedMethods]
///  2. JS 侧 assets/js/mobile_boot.js 的 METHODS 数组
///  3. 文档（README / docs）里承诺的白名单
///
/// 前两者任一改动而另一个没跟上，网页调用就会被静默丢弃——这是最难查的
/// 一类问题，所以在这里钉死。
void main() {
  String readAsset(String path) {
    final file = File(path);
    expect(file.existsSync(), isTrue, reason: '缺少文件 $path');
    return file.readAsStringSync();
  }

  group('桥白名单一致性', () {
    test('Dart 与 JS 的方法集合完全相同', () {
      final js = readAsset('assets/js/mobile_boot.js');
      final match = RegExp(
        r'var METHODS = \[([\s\S]*?)\];',
      ).firstMatch(js);
      expect(match, isNotNull, reason: 'mobile_boot.js 里找不到 METHODS 数组');

      final declared = RegExp("'([^']+)'")
          .allMatches(match!.group(1)!)
          .map((m) => m.group(1)!)
          .toSet();

      expect(
        declared,
        NativeServices.allowedMethods,
        reason: 'JS 白名单与 Dart 白名单不一致',
      );
    });

    test('白名单覆盖需求里的七个能力', () {
      expect(
        NativeServices.allowedMethods,
        containsAll(<String>[
          'camera',
          'scan',
          'notify',
          'share',
          'clipboard',
          'pickFile',
          'saveFile',
        ]),
      );
    });
  });

  group('注入脚本', () {
    test('暴露 window.WhaleNative 与 settle 入口', () {
      final js = readAsset('assets/js/mobile_boot.js');
      expect(js, contains('window.WhaleNative'));
      expect(js, contains('window.__wbxSettle'));
      expect(js, contains('window.__wbxCompose'));
      expect(js, contains('window.__wbxAttach'));
    });

    test('有 CSS 占位符，供 Dart 内联替换', () {
      final js = readAsset('assets/js/mobile_boot.js');
      expect(js, contains("'__WBX_CSS__'"));
    });

    test('MutationObserver 只观察直接子节点（subtree 必须是 false）', () {
      final js = readAsset('assets/js/mobile_boot.js');
      expect(js, contains('subtree: false'));
      expect(
        js.contains('subtree: true'),
        isFalse,
        reason: '全树观察会拖死长会话的主线程',
      );
    });

    test('桥调用有客户端超时，Promise 不会悬死', () {
      final js = readAsset('assets/js/mobile_boot.js');
      expect(js, contains('CALL_TIMEOUT_MS'));
      expect(js, contains('clearTimeout'));
    });
  });

  group('适配层样式', () {
    test('包含手机布局的关键锚点', () {
      final css = readAsset('assets/css/mobile.css');
      // 语义锚点：不随 CSS Modules 哈希变化
      expect(css, contains('[data-shell-bottom]'));
      expect(css, contains('[data-sidebar-drawer]'));
      // 触控与字号
      expect(css, contains('min-height: 44px'));
      expect(css, contains('env(safe-area-inset-bottom'));
      // 代码块与表格
      expect(css, contains('overflow-x: auto'));
      expect(css, contains('font-size: 15px'));
    });

    test('首帧守卫存在，避免闪出桌面三栏', () {
      final css = readAsset('assets/css/mobile.css');
      expect(css, contains('wbx-boot'));
      expect(css, contains('wbx-ready'));
      expect(css, contains('visibility: hidden'));
    });
  });
}
