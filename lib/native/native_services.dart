import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:image_picker/image_picker.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:share_plus/share_plus.dart';

import '../app_keys.dart';
import 'scan_page.dart';

/// 桥的失败码。网页侧 `error.code` 取这些值，必须与 assets/js/mobile_boot.js
/// 以及 Dart 侧 native_bridge.dart 保持一致。
enum BridgeErrorCode {
  /// 用户主动取消（关掉相机、返回、点了取消）。
  cancelled,

  /// 权限被拒。
  denied,

  /// 结果太大（图片/文件超过上限），已拒绝传输。
  tooLarge,

  /// 其它失败：设备不支持、通道异常、超时、IO 错误。
  failed,
}

/// 桥层抛出的结构化失败。handler 只抛这个，其它异常由 [NativeServices.invoke]
/// 统一降级成 [BridgeErrorCode.failed]。
class BridgeException implements Exception {
  const BridgeException(this.code, this.message);

  final BridgeErrorCode code;
  final String message;

  @override
  String toString() => 'BridgeException(${code.name}: $message)';
}

/// 单次桥调用的上限：超过就按 `too-large` 拒绝，不把几十兆塞进 JS 字符串。
const int kBridgeMaxBytes = 8 * 1024 * 1024;

/// 原生能力门面。
///
/// 每个方法对应网页侧 `window.WhaleNative.<name>(args)` 的一次调用，
/// 入参是 `Map<String, dynamic>`（来自 JSON），出参也必须是 JSON 可编码的
/// 结构。这里不做 Promise 语义——那是 [NativeBridge] 的事。
class NativeServices {
  NativeServices._();

  static final NativeServices instance = NativeServices._();

  final ImagePicker _picker = ImagePicker();
  FlutterLocalNotificationsPlugin? _notifications;

  /// 分发表。键与 JS 白名单一一对应。
  static const Set<String> allowedMethods = <String>{
    'camera',
    'scan',
    'notify',
    'share',
    'clipboard',
    'pickFile',
    'saveFile',
  };

  /// 调用一个白名单方法。
  Future<Map<String, dynamic>> invoke(String method, Map<String, dynamic> args) {
    switch (method) {
      case 'camera':
        return camera(args);
      case 'scan':
        return scan(args);
      case 'notify':
        return notify(args);
      case 'share':
        return share(args);
      case 'clipboard':
        return clipboard(args);
      case 'pickFile':
        return pickFile(args);
      case 'saveFile':
        return saveFile(args);
      default:
        throw BridgeException(BridgeErrorCode.failed, '未知的原生方法：$method');
    }
  }

  // ─────────────────────────── camera ───────────────────────────

  /// 拍照或从相册选图。
  ///
  /// 参数：`{source: 'camera'|'gallery', quality: 0-100, maxWidth: px}`
  /// 返回：`{path, name, mime, bytes, dataUrl}`；`dataUrl` 仅在
  /// `attach: true` 或 `withData: true` 时返回（网页把图插进附件要用）。
  Future<Map<String, dynamic>> camera(Map<String, dynamic> args) async {
    final source = (args['source'] as String?) == 'gallery'
        ? ImageSource.gallery
        : ImageSource.camera;

    if (source == ImageSource.camera) {
      final status = await Permission.camera.request();
      if (!status.isGranted) {
        // 0.1.15 的问题：这里直接抛 denied，网页层 catch 到之后什么都没做，
        // 用户点了「拍照」却像按了块石头。现在先把话说清楚再抛。
        await _notifyPermissionBlocked('相机', permanent: status.isPermanentlyDenied);
        throw BridgeException(
          BridgeErrorCode.denied,
          status.isPermanentlyDenied ? '相机权限被永久拒绝，请到系统设置里打开' : '没有相机权限',
        );
      }
    }

    XFile? file;
    try {
      file = await _picker.pickImage(
        source: source,
        preferredCameraDevice: CameraDevice.rear,
        imageQuality: ((args['quality'] as num?) ?? 88).clamp(30, 100).toInt(),
        maxWidth: ((args['maxWidth'] as num?) ?? 2048).toDouble(),
      );
    } on PlatformException catch (error) {
      // image_picker 在用户取消时抛的是 code 'camera_access_denied' 或
      // 'invalid_image'；取消通常是返回 null，这里把 null 之外的情况都当失败。
      if ((error.code).contains('cancel')) {
        throw const BridgeException(BridgeErrorCode.cancelled, '已取消');
      }
      throw BridgeException(BridgeErrorCode.failed, '打开相机失败：${error.message}');
    }
    if (file == null) {
      throw const BridgeException(BridgeErrorCode.cancelled, '已取消');
    }

    final bytes = await file.length();
    if (bytes > kBridgeMaxBytes) {
      throw BridgeException(
        BridgeErrorCode.tooLarge,
        '图片超过 ${kBridgeMaxBytes ~/ (1024 * 1024)}MB（$bytes 字节）',
      );
    }

    final name = _basename(file.path);
    final mime = _mimeOf(name);
    final withData =
        args['attach'] == true || args['withData'] == true || args['dataUrl'] == true;

    final result = <String, dynamic>{
      'path': file.path,
      'name': name,
      'mime': mime,
      'bytes': bytes,
    };
    if (withData) {
      final raw = await file.readAsBytes();
      result['dataUrl'] = 'data:$mime;base64,${base64Encode(raw)}';
    }
    return result;
  }

  /// 权限被拒时的统一提示：任何情况下都要有反馈，不能静默。
  ///
  /// 普通拒绝给「去设置」；永久拒绝（勾了不再询问）文案更明确——只能去
  /// 应用详情页手动打开。两个动作都落到 `openAppDetailsSettings`。
  Future<void> _notifyPermissionBlocked(String what, {bool permanent = false}) async {
    // 优先用根 ScaffoldMessenger（桥调用没有自己的 context）：
    // 0.1.15「点拍照没反应」就是局部 ScaffoldMessenger 取不到后静默丢掉了。
    final messenger = AppKeys.messenger.currentState ??
        (AppKeys.navigator.currentContext is BuildContext
            ? ScaffoldMessenger.maybeOf(AppKeys.navigator.currentContext!)
            : null);
    if (messenger == null) {
      debugPrint('NativeServices: 权限提示没有可用的 ScaffoldMessenger（$what）');
      return;
    }
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(
            permanent ? '$what权限被永久拒绝，请到应用详情页里手动打开' : '$what没有授权，无法继续',
          ),
          duration: const Duration(seconds: 6),
          action: SnackBarAction(
            label: '去设置',
            onPressed: () => unawaited(
              const MethodChannel('io.github.echorum66.whalebox/capability')
                  .invokeMethod<bool>('openAppDetailsSettings')
                  .catchError((Object _) => false),
            ),
          ),
        ),
      );
  }

  /// 兜底 context（根 navigator 还没挂时用；返回 null 表示确实没有）。

  // ─────────────────────────── scan ───────────────────────────
  /// 扫码。推到原生扫码页，用户扫到或返回。
  ///
  /// 返回：`{code, format}`。
  Future<Map<String, dynamic>> scan(Map<String, dynamic> args) async {
    final navigator = AppKeys.navigator.currentState;
    if (navigator == null) {
      throw const BridgeException(BridgeErrorCode.failed, '界面尚未就绪');
    }
    final status = await Permission.camera.request();
    if (!status.isGranted) {
      await _notifyPermissionBlocked('相机', permanent: status.isPermanentlyDenied);
      throw const BridgeException(BridgeErrorCode.denied, '没有相机权限，无法扫码');
    }

    final hint = (args['hint'] as String?) ?? '把二维码放进框内';
    final value = await navigator.push<String>(
      MaterialPageRoute<String>(
        fullscreenDialog: true,
        builder: (_) => ScanPage(hint: hint),
      ),
    );
    if (value == null || value.isEmpty) {
      throw const BridgeException(BridgeErrorCode.cancelled, '没有扫到内容');
    }
    return <String, dynamic>{'code': value};
  }

  // ─────────────────────────── notify ───────────────────────────

  /// 发一条本地通知。
  ///
  /// 参数：`{title, body, id, channel}`。
  Future<Map<String, dynamic>> notify(Map<String, dynamic> args) async {
    if (Platform.isAndroid) {
      final status = await Permission.notification.request();
      if (!status.isGranted) {
        throw const BridgeException(BridgeErrorCode.denied, '没有通知权限');
      }
    }

    final plugin = _notifications ??= FlutterLocalNotificationsPlugin();
    var ready = false;
    try {
      ready = await plugin.initialize(
            const InitializationSettings(
              android: AndroidInitializationSettings('@mipmap/ic_launcher'),
            ),
          ) ??
          false;
    } catch (error) {
      throw BridgeException(BridgeErrorCode.failed, '通知初始化失败：$error');
    }
    if (!ready) {
      throw const BridgeException(BridgeErrorCode.failed, '通知通道不可用');
    }

    final title = (args['title'] as String?)?.trim();
    final body = (args['body'] as String?)?.trim() ?? '';
    if (title == null || title.isEmpty) {
      throw const BridgeException(BridgeErrorCode.failed, 'title 不能为空');
    }

    const details = NotificationDetails(
      android: AndroidNotificationDetails(
        'whalebox_channel',
        '鲸盒通知',
        channelDescription: '来自网页的通知',
        importance: Importance.high,
        priority: Priority.high,
      ),
    );

    final id = ((args['id'] as num?)?.toInt()) ??
        DateTime.now().millisecondsSinceEpoch.remainder(1 << 30);
    await plugin.show(id, title, body, details);
    return <String, dynamic>{'id': id};
  }

  // ─────────────────────────── share ───────────────────────────

  /// 调起系统分享。
  ///
  /// 参数：`{text, subject, url}` 或 `{filePath}`。
  Future<Map<String, dynamic>> share(Map<String, dynamic> args) async {
    final text = (args['text'] as String?)?.trim();
    final subject = (args['subject'] as String?)?.trim();
    final url = (args['url'] as String?)?.trim();
    final filePath = (args['filePath'] as String?)?.trim();

    final files = <XFile>[];
    if (filePath != null && filePath.isNotEmpty && File(filePath).existsSync()) {
      files.add(XFile(filePath));
    } else if (text == null && url == null) {
      throw const BridgeException(BridgeErrorCode.failed, '没有可分享的内容');
    }

    try {
      final result = await SharePlus.instance.share(
        ShareParams(
          text: text,
          subject: subject,
          uri: url != null && url.isNotEmpty ? Uri.tryParse(url) : null,
          files: files.isEmpty ? null : files,
        ),
      );
      return <String, dynamic>{'status': result.status.name};
    } catch (error) {
      throw BridgeException(BridgeErrorCode.failed, '分享失败：$error');
    }
  }

  // ─────────────────────────── clipboard ───────────────────────────

  /// 读写剪贴板。参数：`{op: 'read'|'write', text}`。
  Future<Map<String, dynamic>> clipboard(Map<String, dynamic> args) async {
    final op = (args['op'] as String?) ?? 'read';
    if (op == 'write') {
      final text = (args['text'] as String?) ?? '';
      await Clipboard.setData(ClipboardData(text: text));
      return <String, dynamic>{'ok': true};
    }
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    return <String, dynamic>{'text': data?.text ?? ''};
  }

  // ─────────────────────────── pickFile ───────────────────────────

  /// 选文件，把内容读成 base64 交给网页。
  ///
  /// 参数：`{multiple: bool, allowExtensions: ['.png'], maxBytes}`。
  Future<Map<String, dynamic>> pickFile(Map<String, dynamic> args) async {
    final multiple = args['multiple'] == true;
    final extensions = (args['allowExtensions'] as List?)?.cast<String>();
    final maxBytes = ((args['maxBytes'] as num?)?.toInt()) ?? kBridgeMaxBytes;

    final FilePickerResult? picked;
    try {
      picked = await FilePicker.platform.pickFiles(
        allowMultiple: multiple,
        withData: true,
        type: extensions != null && extensions.isNotEmpty
            ? FileType.custom
            : FileType.any,
        allowedExtensions: extensions
            ?.map((e) => e.replaceFirst('.', ''))
            .toList(growable: false),
      );
    } catch (error) {
      throw BridgeException(BridgeErrorCode.failed, '打开文件选择器失败：$error');
    }
    if (picked == null || picked.files.isEmpty) {
      throw const BridgeException(BridgeErrorCode.cancelled, '没有选择文件');
    }

    final out = <Map<String, dynamic>>[];
    for (final file in picked.files) {
      var bytes = file.bytes;
      if (bytes == null && file.path != null) {
        try {
          bytes = await File(file.path!).readAsBytes();
        } catch (error) {
          throw BridgeException(BridgeErrorCode.failed, '读取文件失败：$error');
        }
      }
      if (bytes == null) {
        throw const BridgeException(BridgeErrorCode.failed, '拿不到文件内容');
      }
      if (bytes.length > maxBytes) {
        throw BridgeException(
          BridgeErrorCode.tooLarge,
          '${file.name} 超过上限（${bytes.length} > $maxBytes 字节）',
        );
      }
      out.add(<String, dynamic>{
        'name': file.name,
        'mime': _mimeOf(file.name),
        'bytes': bytes.length,
        'base64': base64Encode(bytes),
      });
    }
    return <String, dynamic>{'files': out};
  }

  // ─────────────────────────── saveFile ───────────────────────────

  /// 保存一段 base64 内容到用户选的位置（或 App 文档目录）。
  ///
  /// 参数：`{name, mime, base64|text}`。
  Future<Map<String, dynamic>> saveFile(Map<String, dynamic> args) async {
    final name = ((args['name'] as String?) ?? '').trim();
    if (name.isEmpty) {
      throw const BridgeException(BridgeErrorCode.failed, 'name 不能为空');
    }
    final base64Text = args['base64'] as String?;
    final plain = args['text'] as String?;
    final bytes = base64Text != null
        ? base64Decode(base64Text)
        : utf8.encode(plain ?? '');
    if (bytes.length > kBridgeMaxBytes) {
      throw BridgeException(
        BridgeErrorCode.tooLarge,
        '内容过大（${bytes.length} 字节）',
      );
    }

    String? target;
    try {
      target = await FilePicker.platform.saveFile(
        fileName: name,
        bytes: bytes,
      );
    } catch (error) {
      throw BridgeException(BridgeErrorCode.failed, '保存失败：$error');
    }
    if (target == null) {
      throw const BridgeException(BridgeErrorCode.cancelled, '已取消保存');
    }
    return <String, dynamic>{'path': target, 'bytes': bytes.length};
  }

  // ─────────────────────────── 小工具 ───────────────────────────

  static String _basename(String path) {
    final normalized = path.replaceAll('\\', '/');
    final index = normalized.lastIndexOf('/');
    return index == -1 ? normalized : normalized.substring(index + 1);
  }

  /// 只按扩展名猜 MIME。猜不到给 octet-stream，避免把文本当图片。
  static String _mimeOf(String name) {
    final dot = name.lastIndexOf('.');
    final ext = dot == -1 ? '' : name.substring(dot + 1).toLowerCase();
    switch (ext) {
      case 'png':
        return 'image/png';
      case 'jpg':
      case 'jpeg':
        return 'image/jpeg';
      case 'webp':
        return 'image/webp';
      case 'gif':
        return 'image/gif';
      case 'heic':
        return 'image/heic';
      case 'json':
        return 'application/json';
      case 'txt':
      case 'md':
        return 'text/plain';
      case 'pdf':
        return 'application/pdf';
      case 'zip':
        return 'application/zip';
      default:
        return 'application/octet-stream';
    }
  }
}
