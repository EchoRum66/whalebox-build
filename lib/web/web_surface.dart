import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';

import '../app_keys.dart';
import '../core/boot_clock.dart';
import '../core/whale_prefs.dart';
import 'native_bridge.dart';
import 'phone_layer.dart';
import 'web_back.dart';
import 'web_navigation.dart';
import 'web_view_guard.dart';

/// 附件来源的三种选择。
enum _AttachAction { camera, gallery, files }

/// 网页会话的状态机。
///
/// 为什么不用 Widget 生命周期管 controller：冷启动要求「骨架先画，网页后台
/// 并行加载」。controller 一旦创建就能 `loadUrl`，而挂载 WebViewWidget 是
/// 纯渲染动作，可以晚一帧甚至几百毫秒。所以 controller 归这个 ChangeNotifier
/// 持有，Widget 只负责把已经跑起来的 controller 画出来。
class WebSession extends ChangeNotifier {
  WebSession({
    required this.snapshot,
    this.onUrlCommitted,
  });

  /// 启动快照（提供端口与上次会话地址）。
  final BootSnapshot snapshot;

  /// 会话地址稳定后回调，用于持久化「上次会话」。
  final ValueChanged<String>? onUrlCommitted;

  /// WebView 的文字缩放百分比。attach 时从偏好读，设置页可改。
  int textZoom = 100;

  WhalePrefs? get _prefs => snapshot.prefsOrNull;

  WebViewController? _controller;
  NativeBridge? _bridge;

  /// 崩溃守卫（进程级：记录上次是否非正常结束）。
  late final WebViewGuard _guard = WebViewGuard(_prefs);

  /// 崩溃守卫。
  WebViewGuard get guard => _guard;

  /// 返回键脚本是否已经注入过（每页注入一次，页面重载会重新注入）。
  bool _backScriptInjected = false;

  /// 当前 controller（未创建时为 null）。
  WebViewController? get controller => _controller;

  /// 桥实例（诊断用）。
  NativeBridge? get bridge => _bridge;

  bool _pageReady = false;

  /// 网页是否已经至少加载完一次。
  bool get pageReady => _pageReady;

  bool _failed = false;

  /// 上次导航是否失败（连不上本地服务）。
  bool get failed => _failed;

  String? _errorText;

  /// 失败原因，给错误页显示。
  String? get errorText => _errorText;

  String _url = '';

  /// 当前地址。
  String get url => _url;

  bool _attached = false;

  /// 是否已经创建 controller 并开始加载。
  bool get attached => _attached;

  /// 导航代次：每次 onPageStarted 自增。
  ///
  /// 给「页面可见时刷新一次」用：pageReady 一旦置真就不会再变回 false，
  /// 光看它分不清「同一页」和「又重新加载了一次」。代次变化才是新页面。
  int _navigationEpoch = 0;

  /// 当前导航代次。
  int get navigationEpoch => _navigationEpoch;

  /// 第一帧网页可见的时间点（诊断用）。
  int? _webVisibleMs;

  /// 网页首帧耗时。
  int? get webVisibleMs => _webVisibleMs;

  /// 检查页面是不是 dsh web 的「需要认证」页。
  ///
  /// 判据是页面文字 + 标题，而不是 HTTP 状态码：dsh 的 401 页有响应体，
  /// WebView 会正常渲染，onReceivedHttpError 不一定来。
  Future<void> _sniffAuthRequired(WebViewController controller) async {
    try {
      final result = await controller.runJavaScriptReturningResult('''
(function(){
  try {
    var text = (document.body ? document.body.innerText : '') || '';
    var title = document.title || '';
    return (text.indexOf('authentication required') !== -1 ||
            title.indexOf('authentication required') !== -1 ||
            text.indexOf('unauthorized') !== -1) ? '1' : '0';
  } catch (e) { return '0'; }
})();
''');
      final hit = result == '1' || result == 1 || result.toString().contains('1');
      if (!hit) {
        if (_authRequired) {
          _authRequired = false;
          notifyListeners();
        }
        return;
      }
      _authRequired = true;
      _authDetail ??= '页面内容命中「authentication required」';
      markBoot('auth-required');
      notifyListeners();
    } catch (error) {
      debugPrint('WebSession: auth 嗅探失败 $error');
    }
  }

  /// 网页左上角按钮被点击时的回调（由 HomeShell 弹原生底部面板）。
  VoidCallback? onMenuRequested;

  bool _menuBound = false;

  /// 注入脚本是否成功接管了网页左上角那个按钮。
  ///
  /// true 时原生侧不再自绘按钮（避免两个按钮叠在一起、位置还错开）；
  /// false 时说明网页结构没认出来，退回自绘的半透明按钮。
  bool get menuBound => _menuBound;

  bool _authRequired = false;

  /// 上一次导航是否被服务端以 401/403 拒绝。
  ///
  /// dsh web 要一张一次性令牌换 cookie；App 直接裸开 `127.0.0.1:3080`
  /// 就会撞到它的 401 页。这种时候不该让用户对着 `dsh_web authentication
  /// required` 那行英文发呆，而要显示一个能上手的原生错误页。
  bool get authRequired => _authRequired;

  String? _authDetail;

  /// 401 的诊断信息（HTTP 码 + 关键响应头），给设置里的诊断区看。
  String? get authDetail => _authDetail;

  /// 创建 controller 并立刻 loadUrl。
  ///
  /// 这个调用刻意不 await 偏好存储：`snapshot.ready` 有 150ms 上限，
  /// 超时就用默认地址先连，宁可多一次跳转也不让骨架空等。
  Future<void> attach() async {
    if (_attached) return;

    final prefs = await snapshot.ready();
    // 首启引导还没走完：这时候 loadUrl 只会白加载一次（用户还看不到网页）。
    // attach 保持未置位，引导结束后 HomeShell 重建会再调一次。
    if (prefs != null && !prefs.onboarded) return;

    final startUrl = prefs == null ? snapshot.origin : snapshot.startUrl;
    textZoom = prefs?.webTextZoom ?? 100;
    _url = startUrl;
    _attached = true;

    // late final：导航回调闭包里要先引用 controller 再赋值（onPageStarted
    // 需要把 controller 传进注入器），普通 final 会被判定为「声明前使用」。
    late final WebViewController controller;
    controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setBackgroundColor(const Color(0xFFF6F8FB))
      ..setNavigationDelegate(
        NavigationDelegate(
          onPageStarted: (url) {
            markBoot('page-started');
            _navigationEpoch++;
            // 新导航开始：还在等的文件选择器作废（旧文档的选择不属于新页面）。
            _chooserGeneration++;
            // 新导航开始：旧的 401 状态作废，由 onHttpError 重新判定。
            if (_authRequired) {
              _authRequired = false;
              notifyListeners();
            }
            // 关键：在解析阶段就把适配层塞进去，不等 onPageFinished。
            unawaited(PhoneLayer.inject(controller, url: url));
          },
          onHttpError: (error) {
            final response = error.response;
            final code = response?.statusCode;
            if (code == 401 || code == 403) {
              final headers = response?.headers ?? const <String, String>{};
              final interesting = <String>[
                'www-authenticate',
                'content-type',
                'set-cookie',
              ]
                  .where((key) => headers.containsKey(key))
                  .map((key) => '$key=${headers[key]}')
                  .join(' · ');
              _authRequired = true;
              _authDetail = 'HTTP $code'
                  '${interesting.isEmpty ? '' : ' · $interesting'}';
              markBoot('auth-required');
              notifyListeners();
            }
          },
          onPageFinished: (url) {
            _pageReady = true;
            _failed = false;
            _webVisibleMs ??= activeBootClock?.elapsedMs;
            markBoot('web-visible');
            _rememberUrl(url);
            notifyListeners();
            // 返回键脚本：每页都注一次（页面重载会清掉）。
            unawaited(_injectBackScript(controller));
            // 兜底：Android WebView 的 onReceivedHttpError 并不总会在
            // 「服务端返回 401 但同时给了响应体」时触发，实测 dsh web 的
            // 401 页就没走到 onHttpError。这里直接看渲染出来的文字，
            // 命中了才把原生错误页顶上去。
            unawaited(_sniffAuthRequired(controller));
          },
          onWebResourceError: (error) {
            // 只有主框架失败才算连接失败；图片/字体加载失败不该顶掉整页。
            if (error.isForMainFrame == false) return;
            _failed = true;
            _errorText = '${error.description}（${error.errorCode}）';
            markBoot('page-failed');
            notifyListeners();
          },
          onNavigationRequest: (request) {
            // 导航策略照 dsh-go 的 dshWebNavigation：同源留在 WebView，别的
            // http/https 与 mailto 交给系统，其余 scheme（intent:、alipays:…）
            // 一律拦下——0.1.7 只判断了「非本地 http」，自定义 scheme 会被塞给
            // startActivity。
            final base = Uri.tryParse(_url) ?? Uri.parse(snapshot.origin);
            switch (dshWebNavigation(base, request.url, request.isMainFrame)) {
              case DshWebNavigation.stay:
                return NavigationDecision.navigate;
              case DshWebNavigation.external:
                final target = Uri.tryParse(request.url);
                if (target != null) launchExternal(target);
                return NavigationDecision.prevent;
              case DshWebNavigation.block:
                debugPrint('WebSession: 拦下不认识的 scheme ${request.url}');
                return NavigationDecision.prevent;
            }
          },
        ),
      );

    if (controller.platform is AndroidWebViewController) {
      await _configureAndroid(controller.platform as AndroidWebViewController);
    }

    _controller = controller;
    _bridge = NativeBridge(controller: controller);
    await controller.addJavaScriptChannel(
      NativeBridge.channelName,
      onMessageReceived: (message) => unawaited(_bridge!.handleMessage(message)),
    );

    // 独立的菜单通道：收 'bound'（注入脚本已接管网页顶栏按钮）与
    // 'open'（用户点了那个按钮）。不参与 7 方法白名单，桥被挡住时菜单照常可用。
    await controller.addJavaScriptChannel(
      'WhaleMenu',
      onMessageReceived: (message) {
        final command = message.message;
        if (command == 'bound') {
          if (_menuBound) return;
          _menuBound = true;
          notifyListeners();
          return;
        }
        if (command != 'open') return;
        _menuBound = true;
        notifyListeners();
        onMenuRequested?.call();
      },
    );

    // 同源取数通道：dshmarket 的 API 要 WebView 的登录 cookie，原生 HttpClient
    // 拿不到；由页面代发 fetch，把结果按 id 送回（见 mobile_boot.js 第 11 节）。
    await controller.addJavaScriptChannel(
      'WhaleMarket',
      onMessageReceived: (message) {
        _onMarketMessage(message.message);
      },
    );

    // 会话恢复：地址里带会话 id 时直接落进去，不经过首页。
    await controller.loadRequest(Uri.parse(startUrl));
    markBoot('load-url');
    // 崩溃守卫：从这里开始算「会话在跑」，正常 dispose 时清掉。
    _guard.markAlive();
    notifyListeners();
  }

  /// 注入返回键脚本（`assets/web/dsh_web_back.js`）。
  ///
  /// 为什么在 onPageFinished 而不是 onPageStarted：脚本要读 DOM（弹层、抽屉、
  /// 右侧面板），解析期拿不到；而且它自己幂等（开头判 `window.__dshAppBack`）。
  Future<void> _injectBackScript(WebViewController controller) async {
    if (_backScriptInjected && _pageReady) {
      // 同一页重复回调时不重复注入。
      return;
    }
    try {
      final script = await rootBundle.loadString('assets/web/dsh_web_back.js');
      await controller.runJavaScript(script);
      _backScriptInjected = true;
      markBoot('back-script');
    } catch (error) {
      debugPrint('WebSession: 返回键脚本注入失败 $error');
    }
  }

  /// 同源取数的挂起请求（id → completer）。
  final Map<String, Completer<MarketFetchResult>> _marketPending =
      <String, Completer<MarketFetchResult>>{};
  int _marketSeq = 0;

  /// 通过页面代发一次同源 GET，返回状态码与原文。
  ///
  /// 为什么要绕一圈：`/dsh-market/api/*` 在 DSH 自己的登录后面，原生
  /// HttpClient 没有那份 cookie（只有 WebView 有）。让页面 fetch 是唯一
  /// 不用把凭据复制到原生侧的路径。
  Future<MarketFetchResult> fetchJson(
    String path, {
    Duration timeout = const Duration(seconds: 8),
    String method = 'GET',
    Object? body,
  }) async {
    final controller = _controller;
    if (controller == null || !_pageReady) {
      return const MarketFetchResult(status: 0, body: '', error: '页面还没就绪');
    }
    final id = 'm${_marketSeq++}';
    final completer = Completer<MarketFetchResult>();
    _marketPending[id] = completer;
    try {
      final opts = <String, Object?>{
        if (method != 'GET') 'method': method,
        if (body != null) 'body': jsonEncode(body),
      };
      final optsArg = opts.isEmpty ? '' : ', ${jsonEncode(opts)}';
      await controller.runJavaScript(
        'window.__wbxFetchJson && window.__wbxFetchJson(${jsonEncode(path)}, ${jsonEncode(id)}$optsArg)',
      );
      return await completer.future.timeout(timeout);
    } on TimeoutException {
      _marketPending.remove(id);
      return const MarketFetchResult(status: 0, body: '', error: '取数超时');
    } catch (error) {
      _marketPending.remove(id);
      return MarketFetchResult(status: 0, body: '', error: '$error');
    }
  }

  /// 同源取 `/api/version`（引擎版本）。
  ///
  /// 这个端点要求登录：实测不带 cookie 是 401、不是 404，所以必须让页面
  /// 代发一次同源 fetch——原生侧没有 WebView 的 cookie。失败（401/404/
  /// 网络错/超时）都由调用方转成「未知」，这里只把结果原样交出去。
  Future<MarketFetchResult> fetchVersionJson() => fetchJson('/api/version');

  void _onMarketMessage(String raw) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return;
      final id = decoded['id']?.toString() ?? '';
      final completer = _marketPending.remove(id);
      if (completer == null || completer.isCompleted) return;
      completer.complete(
        MarketFetchResult(
          status: (decoded['status'] as num?)?.toInt() ?? 0,
          body: decoded['body']?.toString() ?? '',
          error: decoded['error']?.toString(),
        ),
      );
    } catch (error) {
      debugPrint('WebSession: 市场回包解析失败 $error');
    }
  }

  /// 问页面能不能自己退一步。页面不可问（没加载完/没有控制器）时返回 null。
  Future<Object?>? askBack() {
    final controller = _controller;
    if (controller == null || !_pageReady) return null;
    return controller.runJavaScriptReturningResult(WebBack.script);
  }

  /// Android 专有配置：权限请求、文件选择、缩放、媒体。
  Future<void> _configureAndroid(AndroidWebViewController android) async {
    // 网页相机/麦克风。不处理这个回调，WebView 会静默拒绝 getUserMedia，
    // 用户只会看到「相机不可用」，没有任何提示。
    await android.setOnPlatformPermissionRequest((request) async {
      final wanted = <Permission>{};
      for (final type in request.types) {
        switch (type) {
          case WebViewPermissionResourceType.camera:
            wanted.add(Permission.camera);
          case WebViewPermissionResourceType.microphone:
            wanted.add(Permission.microphone);
          default:
            break;
        }
      }
      if (wanted.isEmpty) {
        await request.deny();
        return;
      }
      final results = await wanted.toList().request();
      final granted = results.values.every((status) => status.isGranted);
      if (granted) {
        await request.grant();
      } else {
        await request.deny();
      }
    });

    // <input type="file"> 的回调。不接这个，网页里的「上传」按钮点了没反应。
    // 这里也是回形针拍照的落点：网页的 file input（无论来自 dsh 自己的附件
    // 按钮，还是我们注入的 capture input）最终都会走到这个回调。
    await android.setOnShowFileSelector((params) async {
      return _pickForWebView(params);
    });

    await android.setMediaPlaybackRequiresUserGesture(false);
    await android.enableZoom(false);
    await android.setUseWideViewPort(false);
    // 让网页在键盘弹起时按 CSS 视口重排，而不是整体缩放。
    await android.setBackgroundColor(const Color(0xFFF6F8FB));
    await android.setTextZoom(textZoom);
  }

  /// 文件选择的「代」。导航一开始就 ++，让还在等用户选择的那个选择器作废。
  ///
  /// 照 dsh-go 的 WebFileChooser：一个选择器属于发起它的那个文档。页面已经
  /// 跳走/重载之后，Android 仍然会把用户选的文件送回来——不认代，就会把
  /// 「上一页选的文件」塞进新页面。
  int _chooserGeneration = 0;

  /// WebView 的文件选择：弹原生面板（拍照 / 相册 / 文件），把选中的路径回给网页。
  ///
  /// 三条硬要求都在这里落实：
  ///  * 拍照时网页给的是 `capture` 输入框 → 直接开相机，不问；
  ///  * 相机权限被拒 → 提示 + 「去设置」，返回空列表（不崩、不静默）；
  ///  * 用户取消 → 返回空列表，网页收不到 change 事件，草稿原样保留。
  Future<List<String>> _pickForWebView(FileSelectorParams params) async {
    final generation = _chooserGeneration;
    final picked = await _pickForWebViewInner(params);
    // 选的过程中页面跳走了：这批文件不属于现在这页，丢掉。
    if (generation != _chooserGeneration) {
      debugPrint('WebSession: 文件选择期间页面已跳转，结果作废');
      return const <String>[];
    }
    // 只回传真实存在、或 content:// 的地址；app 私有路径与插件脏数据一律不交出去。
    final accepted = picked.where((path) => _acceptableFileResult(path)).toList(growable: false);
    // 0.1.15 这里是「回来发现 currentUrl() 变了就整批作废」——拍照/选图会短暂
    // 让 WebView 报出别的 URL（相机 Activity 期间），于是一张图都回不去。
    // 现在只认「文档代」这一条：代没变就交回 files[0]。
    debugPrint(
      'WebSession: file chooser 结果 ${picked.length} 个，可回传 ${accepted.length} 个'
      '${accepted.isEmpty ? '' : ' → ${accepted.first}'}',
    );
    return accepted;
  }

  bool _acceptableFileResult(String raw) {
    if (raw.startsWith('content://')) return true;
    final uri = Uri.tryParse(raw);
    if (uri == null) return false;
    if (uri.scheme == 'file') {
      final file = File(uri.toFilePath());
      return file.existsSync();
    }
    return File(raw).existsSync();
  }

  Future<List<String>> _pickForWebViewInner(FileSelectorParams params) async {
    final acceptsImage = params.acceptTypes.isEmpty ||
        params.acceptTypes.any((type) => type.toLowerCase().startsWith('image/'));
    final multiple = params.mode == FileSelectorMode.openMultiple;

    // 网页明确要求「拍一张」时别弹菜单，直接开相机。
    if (params.isCaptureEnabled && acceptsImage) {
      return _capturePhoto();
    }

    final context = AppKeys.navigator.currentContext;
    if (context == null) return const <String>[];

    final action = await showModalBottomSheet<_AttachAction>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            if (acceptsImage)
              ListTile(
                leading: const Icon(Icons.photo_camera_outlined),
                title: const Text('拍照'),
                subtitle: const Text('拍完直接作为附件'),
                onTap: () => Navigator.of(sheetContext).pop(_AttachAction.camera),
              ),
            if (acceptsImage)
              ListTile(
                leading: const Icon(Icons.photo_library_outlined),
                title: const Text('从相册选'),
                onTap: () => Navigator.of(sheetContext).pop(_AttachAction.gallery),
              ),
            ListTile(
              leading: const Icon(Icons.folder_open_outlined),
              title: Text(multiple ? '选择文件（可多选）' : '选择文件'),
              onTap: () => Navigator.of(sheetContext).pop(_AttachAction.files),
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );

    switch (action) {
      case _AttachAction.camera:
        return _capturePhoto();
      case _AttachAction.gallery:
        return _pickFromGallery();
      case _AttachAction.files:
        return _pickFiles(multiple: multiple, acceptTypes: params.acceptTypes);
      case null:
        // 用户取消了菜单：什么都不返回，网页那边等于「没选文件」。
        return const <String>[];
    }
  }

  /// 开相机拍一张。
  ///
  /// `maxWidth: 1600 / imageQuality: 85` 就是需求里「>8MB 先压缩」的落地点：
  /// image_picker 在解码阶段就按这两个参数重采样，产出的文件通常在 300KB–1MB，
  /// 不会走到「太大」那条路上。
  Future<List<String>> _capturePhoto() async {
    final status = await Permission.camera.request();
    if (!status.isGranted) {
      await _notifyPermissionDenied('相机');
      return const <String>[];
    }
    try {
      final picked = await ImagePicker().pickImage(
        source: ImageSource.camera,
        preferredCameraDevice: CameraDevice.rear,
        maxWidth: 1600,
        imageQuality: 85,
      );
      if (picked == null) return const <String>[]; // 用户按了返回
      return <String>[await _stageAttachment(picked.path)];
    } catch (error) {
      debugPrint('WebSession: 拍照失败 $error');
      return const <String>[];
    }
  }

  /// 把相机/相册给的临时文件搬进 App 自己的 cache 目录再交给 WebView。
  ///
  /// 两个理由：image_picker 的临时文件可能在下一次调用时被覆盖；WebView 的
  /// file input 拿到路径后会立刻异步读，路径中途失效就等于「没选文件」。
  Future<String> _stageAttachment(String source) async {
    try {
      final file = File(source);
      if (!await file.exists()) return source;
      final dir = await getTemporaryDirectory();
      final out = Directory('${dir.path}/wb-attach');
      if (!await out.exists()) await out.create(recursive: true);
      final name = source.split(RegExp(r'[/\\]')).last;
      final target = File('${out.path}/$name');
      await file.copy(target.path);
      return target.path;
    } catch (error) {
      debugPrint('WebSession: 附件落地失败（用原路径）$error');
      return source;
    }
  }

  /// 从相册选图（同样走压缩参数）。
  Future<List<String>> _pickFromGallery() async {
    try {
      final picked = await ImagePicker().pickImage(
        source: ImageSource.gallery,
        maxWidth: 1600,
        imageQuality: 85,
      );
      if (picked == null) return const <String>[];
      return <String>[await _stageAttachment(picked.path)];
    } catch (error) {
      debugPrint('WebSession: 选图失败 $error');
      return const <String>[];
    }
  }

  /// 选普通文件（只要路径，WebView 自己去读）。
  Future<List<String>> _pickFiles({
    required bool multiple,
    required List<String> acceptTypes,
  }) async {
    final type = _fileTypeForAccept(acceptTypes);
    final result = await FilePicker.platform.pickFiles(
      allowMultiple: multiple,
      type: type.type,
      allowedExtensions: type.extensions,
    );
    if (result == null) return const <String>[];
    return result.files
        .map((file) => file.path)
        .whereType<String>()
        .toList(growable: false);
  }

  /// 权限被拒时的提示：必须带「去设置」，否则用户就卡在这一步了。
  Future<void> _notifyPermissionDenied(String what) async {
    final messenger = AppKeys.messenger.currentState;
    if (messenger == null) {
      debugPrint('WebSession: 权限提示没有可用的 ScaffoldMessenger（$what）');
      return;
    }
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text('$what没有授权，无法继续'),
          duration: const Duration(seconds: 6),
          action: SnackBarAction(
            label: '去设置',
            onPressed: () {
              unawaited(
                const MethodChannel('io.github.echorum66.whalebox/capability')
                    .invokeMethod<bool>('openAppDetailsSettings')
                    .catchError((Object _) => false),
              );
            },
          ),
        ),
      );
  }

  /// 把 `<input accept="...">` 的 MIME 列表翻成 FilePicker 的扩展名列表。
  /// 认不出来就退回「任意文件」。
  static ({FileType type, List<String>? extensions}) _fileTypeForAccept(
    List<String> acceptTypes,
  ) {
    const known = <String, List<String>>{
      'image/*': <String>['png', 'jpg', 'jpeg', 'webp', 'gif', 'heic'],
      'image/png': <String>['png'],
      'image/jpeg': <String>['jpg', 'jpeg'],
      'image/webp': <String>['webp'],
      'application/json': <String>['json'],
      'text/plain': <String>['txt', 'md'],
      'application/pdf': <String>['pdf'],
    };
    final extensions = <String>{};
    for (final raw in acceptTypes) {
      final key = raw.trim().toLowerCase();
      final mapped = known[key];
      if (mapped != null) extensions.addAll(mapped);
    }
    if (extensions.isEmpty) {
      return (type: FileType.any, extensions: null);
    }
    return (type: FileType.custom, extensions: extensions.toList(growable: false));
  }

  /// 记录上次会话。只在路径不是根时记，避免「上次停在首页」时白记一次。
  void _rememberUrl(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null) return;
    _url = url;
    if (uri.path.isEmpty || uri.path == '/') return;
    _prefs?.lastUrl = url;
    onUrlCommitted?.call(url);
  }

  /// 清空网页缓存与本地存储（设置页的「清缓存」）。
  Future<void> clearCache() async {
    final controller = _controller;
    if (controller == null) return;
    await controller.clearCache();
    final platform = controller.platform;
    if (platform is AndroidWebViewController) {
      await platform.clearLocalStorage();
    }
  }

  /// 重新加载（错误页的「重试」）。
  Future<void> reload() async {
    final controller = _controller;
    if (controller == null) return;
    _failed = false;
    _errorText = null;
    notifyListeners();
    await controller.reload();
  }

  /// 回到首页（登录页/会话列表）。
  Future<void> goHome() async {
    final controller = _controller;
    if (controller == null) return;
    await controller.loadRequest(Uri.parse(snapshot.origin));
  }

  /// 加载任意地址（设置页的「入口地址」用）。
  ///
  /// 首次登录要带 `?token=...`：dsh web 用这张一次性票种 cookie，之后
  /// 裸地址就能进。
  Future<void> loadExternal(String url) async {
    final controller = _controller;
    if (controller == null) return;
    final uri = Uri.tryParse(url);
    if (uri == null || !uri.hasScheme) return;
    _failed = false;
    _errorText = null;
    notifyListeners();
    await controller.loadRequest(uri);
  }

  /// 网页返回；返回 false 表示已经没有可回退的历史。
  Future<bool> goBack() async {
    final controller = _controller;
    if (controller == null) return false;
    if (!await controller.canGoBack()) return false;
    await controller.goBack();
    return true;
  }

  /// 历史里还有没有上一页（返回键调度先问它）。
  Future<bool> canGoBack() async {
    final controller = _controller;
    if (controller == null) return false;
    try {
      return await controller.canGoBack();
    } catch (_) {
      return false;
    }
  }

  /// 把文字送进网页输入框（骨架屏输入框的交接）。
  Future<bool> compose(String text) async {
    final controller = _controller;
    if (controller == null) return false;
    return PhoneLayer.compose(controller, text);
  }

  /// 切换文字缩放。
  Future<void> setTextZoom(int zoom) async {
    textZoom = zoom;
    _prefs?.webTextZoom = zoom;
    final platform = _controller?.platform;
    if (platform is AndroidWebViewController) {
      await platform.setTextZoom(zoom);
    }
  }

  @override
  void dispose() {
    // 正常离开：清掉「会话在跑」的标记，下次启动不会报「上次非正常退出」。
    _guard.markClean();
    _bridge?.dispose();
    super.dispose();
  }
}

/// 打开系统浏览器。
Future<void> launchExternal(Uri uri) async {
  try {
    final launched = await launchUrl(uri, mode: LaunchMode.externalApplication);
    if (!launched) {
      debugPrint('WebSession: 无法打开外部链接 $uri');
    }
  } catch (error) {
    debugPrint('WebSession: 打开外链失败 $error');
  }
}

/// 一次同源取数的结果（状态码 + 原文 + 可选错误）。
class MarketFetchResult {
  const MarketFetchResult({required this.status, required this.body, this.error});

  final int status;
  final String body;
  final String? error;

  bool get ok => status >= 200 && status < 300 && error == null;

  Map<String, dynamic>? get json {
    if (body.isEmpty) return null;
    try {
      final decoded = jsonDecode(body);
      return decoded is Map<String, dynamic> ? decoded : null;
    } catch (_) {
      return null;
    }
  }
}

/// 网页容器。
///
/// 骨架屏盖在它上面，所以这里不需要任何 loading 态：网页没准备好时它就是
/// 一块底色。
class WebSurface extends StatelessWidget {
  const WebSurface({super.key, required this.session});

  final WebSession session;

  @override
  Widget build(BuildContext context) {
    final controller = session.controller;
    if (controller == null) {
      return const ColoredBox(color: Color(0xFFF6F8FB));
    }
    // 横竖屏切换时，原生 WebView 的 surface 不会自己跟上新的约束
    // （实测横屏后它仍占竖屏宽度，右侧留一大块空白）。用尺寸做 key，
    // 尺寸一变就让 WebViewWidget 重建一次，platform view 才会按新尺寸重新布局。
    final size = MediaQuery.sizeOf(context);
    return LayoutBuilder(
      builder: (context, constraints) => SizedBox(
        width: constraints.maxWidth,
        height: constraints.maxHeight,
        child: WebViewWidget(
          key: ValueKey<String>(
            'wbx-web-${size.width.round()}x${size.height.round()}',
          ),
          controller: controller,
        ),
      ),
    );
  }
}
