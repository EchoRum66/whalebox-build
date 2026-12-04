import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:webview_flutter/webview_flutter.dart';

import '../core/boot_clock.dart';

/// 手机适配层的注入器。
///
/// 把 `assets/css/mobile.css` 内联进 `assets/js/mobile_boot.js` 的占位符，
/// 再整体 `runJavaScript`。之所以内联而不是让网页去 `<link>` 拉：
///  * 注入发生在 onPageStarted（解析中），此时发网络请求会再等一个 RTT，
///    足够用户看到桌面布局闪一下；
///  * 免掉 CSP 与路径问题。
///
/// 脚本在进程内只拼一次（[script] 有缓存），每次导航只是重复执行字符串。
class PhoneLayer {
  PhoneLayer._();

  static String? _cached;

  /// 组装好的注入脚本；首次调用会读两个 asset。
  static Future<String> script() async {
    final cached = _cached;
    if (cached != null) return cached;
    final css = await rootBundle.loadString('assets/css/mobile.css');
    final js = await rootBundle.loadString('assets/js/mobile_boot.js');
    // JS 里写的是 var CSS = '__WBX_CSS__';（单引号）。用 jsonEncode 生成
    // 带转义的双引号字面量，替换掉那一对单引号。
    final assembled = js.replaceFirst("'__WBX_CSS__'", jsonEncode(css));
    _cached = assembled;
    return assembled;
  }

  /// 在页面开始加载时注入。
  ///
  /// 返回的 Future 在注入脚本执行完之后完成；调用方不需要 await（导航回调
  /// 里 await 会拖住后续导航事件），但保留 Future 便于测试。
  static Future<void> inject(WebViewController controller, {String? url}) async {
    final script = await PhoneLayer.script();
    try {
      await controller.runJavaScript(script);
      markBoot('phone-css-injected');
    } catch (error) {
      debugPrint('PhoneLayer: 注入失败（$url）：$error');
    }

    // 兜底：1.2s 后确认层已生效；没生效就重试一次并强制放开首帧守卫。
    // 这是「CSS 注入失败导致 body 永久 hidden」的唯一出口，不能省。
    Future<void>.delayed(const Duration(milliseconds: 1200), () async {
      try {
        final version = await controller.runJavaScriptReturningResult(
          'window.__wbxLayerVersion || 0',
        );
        final ok = version == 3 || version == '3';
        if (!ok) {
          debugPrint('PhoneLayer: 层未生效，重试注入（$url）');
          await controller.runJavaScript(script);
        }
        await controller.runJavaScript(
          "document.documentElement.classList.add('wbx-ready');",
        );
      } catch (error) {
        debugPrint('PhoneLayer: 兜底检查失败 $error');
      }
    });
  }

  /// 网页侧把文字塞进输入框。返回是否成功。
  static Future<bool> compose(WebViewController controller, String text) async {
    try {
      final result = await controller.runJavaScriptReturningResult(
        'window.__wbxCompose && window.__wbxCompose(${jsonEncode(text)}) === true',
      );
      return result == true || result == 'true';
    } catch (error) {
      debugPrint('PhoneLayer: compose 失败 $error');
      return false;
    }
  }

  /// 让网页回到会话底部（切回对话页时用）。
  static Future<void> scrollToBottom(WebViewController controller) async {
    try {
      await controller.runJavaScript('''
(function(){
  var el = document.querySelector('[class*="centerCol"]');
  if (!el) return false;
  var kids = el.querySelectorAll('*');
  for (var i=0;i<kids.length && i<400;i++){
    var s = getComputedStyle(kids[i]);
    if ((s.overflowY==='auto'||s.overflowY==='scroll') && kids[i].scrollHeight > kids[i].clientHeight+8){
      kids[i].scrollTop = kids[i].scrollHeight;
    }
  }
  return true;
})();
''');
    } catch (error) {
      debugPrint('PhoneLayer: scrollToBottom 失败 $error');
    }
  }
}
