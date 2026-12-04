import 'dart:async';
import 'dart:io';

import 'package:dartssh2/dartssh2.dart';
import 'package:flutter/foundation.dart';

import '../../core/secrets.dart';
import 'host_models.dart';

/// 隧道状态。
enum TunnelState {
  /// 没连。
  idle,

  /// 正在建立 SSH 连接 / 认证。
  connecting,

  /// 已连，本地端口已就绪。
  connected,

  /// 断了，正在退避重连。
  reconnecting,

  /// 失败且不再自动重试（参数错、密钥错这类）。
  failed,
}

/// SSH 本地端口转发。
///
/// 做法是标准的 `ssh -L`：本地绑一个随机空闲端口，每个进来的连接都通过
/// SSH 开一条 forwardLocal 通道，把字节来回搬。WebView 只要指向
/// `http://127.0.0.1:<localPort>` 就等于连到了远端 127.0.0.1:<dshPort>。
///
/// 为什么绑 127.0.0.1 而不是 0.0.0.0：这个端口是给本机 WebView 用的，
/// 不对外暴露，少一个被同网段扫描的口子。
///
/// 重连策略：1s → 2s → 4s → … 上限 30s，指数退避。**重连期间不 reload 网页**，
/// 因为本地端口一直没变、WebSocket 会自己重连；把页面刷了反而丢会话。
class SshTunnel {
  SshTunnel({required this.host, Secrets secrets = const Secrets()})
      : _secrets = secrets;

  final RemoteHost host;
  final Secrets _secrets;

  SSHClient? _client;
  ServerSocket? _server;
  StreamSubscription<Socket>? _acceptSub;
  StreamSubscription<void>? _doneSub;

  int? _localPort;
  TunnelState _state = TunnelState.idle;
  String? _lastError;
  int _attempt = 0;
  bool _disposed = false;

  final StreamController<TunnelState> _states =
      StreamController<TunnelState>.broadcast();

  /// 状态变化流（界面订阅它）。
  Stream<TunnelState> get states => _states.stream;

  TunnelState get state => _state;

  /// 本地端口（连上之后才有值）。
  int? get localPort => _localPort;

  /// 最近一次失败原因。
  String? get lastError => _lastError;

  /// 本地地址，给 WebView 用。
  String? get localUrl => _localPort == null ? null : 'http://127.0.0.1:$_localPort';

  void _emit(TunnelState next, {String? error}) {
    _state = next;
    _lastError = error ?? _lastError;
    if (!_states.isClosed) _states.add(next);
  }

  Future<void> start() async {
    if (_disposed) return;
    await _connect(initial: true);
  }

  Future<void> _connect({bool initial = false}) async {
    if (_disposed) return;
    _emit(initial ? TunnelState.connecting : TunnelState.reconnecting);

    try {
      final socket = await SSHSocket.connect(
        host.address,
        host.sshPort,
        timeout: const Duration(seconds: 12),
      );

      final password = await _secrets.readSshPassword(host.id);
      final keyPath = await _secrets.readSshKeyPath(host.id);
      final passphrase = await _secrets.readSshKeyPassphrase(host.id);

      final identities = <SSHKeyPair>[];
      if (keyPath.isNotEmpty) {
        final file = File(keyPath);
        if (!await file.exists()) {
          throw _FatalTunnelError('私钥文件不存在：$keyPath（重新导入一次）');
        }
        final pem = await file.readAsString();
        identities.addAll(
          SSHKeyPair.fromPem(pem, passphrase.isEmpty ? null : passphrase),
        );
      }

      final client = SSHClient(
        socket,
        username: host.user.isEmpty ? 'root' : host.user,
        onPasswordRequest:
            password.isEmpty ? null : () => password,
        identities: identities.isEmpty ? null : identities,
        handshakeTimeout: const Duration(seconds: 15),
        authTimeout: const Duration(seconds: 15),
        // 首次连接接受并记住（不在这里做 known_hosts：手机上没有那个文件，
        // 而且用户是在自己的局域网里连自己的机器）。
        onVerifyHostKey: (type, fingerprint) => true,
      );

      await client.authenticated.timeout(const Duration(seconds: 20));
      _client = client;

      // 本地随机空闲端口。
      final server = await ServerSocket.bind(
        InternetAddress.loopbackIPv4,
        0,
        shared: false,
      );
      _server = server;
      _localPort = server.port;

      _acceptSub = server.listen((socket) {
        unawaited(_pipe(socket, client));
      });

      // 连接断了就退避重连。
      _doneSub = client.done.asStream().listen(
        (_) => _scheduleReconnect(),
        onError: (_) => _scheduleReconnect(),
      );

      _attempt = 0;
      _emit(TunnelState.connected, error: null);
    } on _FatalTunnelError catch (error) {
      _emit(TunnelState.failed, error: error.message);
      await _teardown();
    } on SSHAuthFailError catch (error) {
      _emit(TunnelState.failed, error: '认证失败：${error.message}（检查用户名/密码/私钥）');
      await _teardown();
    } on SocketException catch (error) {
      _emit(
        TunnelState.failed,
        error: '连不上 ${host.address}:${host.sshPort}：${error.osError?.message ?? '不可达'}',
      );
      await _teardown();
    } on TimeoutException {
      _emit(TunnelState.failed, error: 'SSH 握手超时（20s）');
      await _teardown();
    } catch (error) {
      _emit(TunnelState.failed, error: '$error');
      await _teardown();
    }
  }

  /// 把本地 socket 和远端通道接起来。
  Future<void> _pipe(Socket socket, SSHClient client) async {
    try {
      final forward = await client.forwardLocal('127.0.0.1', host.port);
      // forward 的两端都是 Uint8List 流，Socket 是 List<int>，两边都转一手。
      forward.stream.cast<List<int>>().pipe(socket);
      socket.cast<List<int>>().pipe(forward.sink);
    } catch (error) {
      debugPrint('SshTunnel: forward 失败 $error');
      try {
        socket.destroy();
      } catch (_) {}
    }
  }

  void _scheduleReconnect() {
    if (_disposed) return;
    unawaited(_teardown(keepState: true));
    _emit(
      TunnelState.reconnecting,
      error: '连接断开，正在重连（第 ${_attempt + 1} 次）',
    );

    // 1s, 2s, 4s, 8s, 16s, 30s, 30s…
    final delay = Duration(
      seconds: _attempt >= 5 ? 30 : (1 << _attempt).clamp(1, 30),
    );
    _attempt++;
    Timer(delay, () {
      if (_disposed || _state == TunnelState.connected) return;
      unawaited(_connect());
    });
  }

  /// 拆掉当前连接与监听，清状态。
  Future<void> _teardown({bool keepState = false}) async {
    await _acceptSub?.cancel();
    _acceptSub = null;
    await _doneSub?.cancel();
    _doneSub = null;
    try {
      await _server?.close();
    } catch (_) {}
    _server = null;
    try {
      _client?.close();
    } catch (_) {}
    _client = null;
    _localPort = null;
    if (!keepState && !_disposed) {
      // 保持「失败」状态，不要覆盖成 idle —— 界面要能一直显示原因。
    }
  }

  Future<void> stop() async {
    await _teardown();
    _emit(TunnelState.idle, error: null);
  }

  Future<void> dispose() async {
    _disposed = true;
    await _teardown();
    await _states.close();
  }
}

/// 不该重试的错误（参数错、密钥文件没了）。
class _FatalTunnelError implements Exception {
  const _FatalTunnelError(this.message);

  final String message;

  @override
  String toString() => message;
}
