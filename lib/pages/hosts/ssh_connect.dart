import 'dart:io';

import 'package:flutter/foundation.dart';

import '../../core/secrets.dart';
import '../../remote/ssh/local_forward.dart';
import '../../remote/ssh/remote_bootstrap.dart';
import '../../remote/ssh/ssh_host_config.dart';
import '../../remote/ssh/ssh_transport.dart';
import 'host_models.dart';

/// 一条已建立的 SSH 远程链路。
///
/// 这是 dsh-go 的 ssh_link 在鲸盒这边的落点：鲸盒不需要 DshClient（对话在
/// WebView 里），只需要「远端 dsh web 的 launch URL + 一个本地转发端口」。
/// 因此保留它最有价值的两件事：
///  1. [RemoteDshBootstrap] —— 在远端拉起 dsh web，等它打印带 token 的地址，
///     把 token 与真实端口读回来（这就是「自动取 token」的正解，不猜文件）；
///  2. [LocalForwarder] —— 本地随机端口 → 远端 loopback，WebView 指向本地即可。
class SshSession {
  SshSession._(this._transport, this._forwarder, this._endpoint);

  final SshTransport _transport;
  final LocalForwarder _forwarder;
  final RemoteDshEndpoint _endpoint;

  /// 给 WebView 用的本地地址（带 launch token）。
  String get url => 'http://127.0.0.1:${_forwarder.port}/?token=${_endpoint.token}';

  int get localPort => _forwarder.port;

  /// 远端 dsh web 的真实端口与 token（诊断用，别写进日志）。
  int get remotePort => _endpoint.port;

  bool get reused => _endpoint.reused;

  /// 建链：SSH → 托管启动（或只连接）→ 本地转发。
  ///
  /// [onDetail] 用来把「正在核对主机指纹 / 正在远端拉起 dsh / 复用已有实例」
  /// 这些中间状态喂给界面；失败抛 [SshSessionException]，消息已中文化。
  static Future<SshSession> connect({
    required RemoteHost host,
    void Function(String detail)? onDetail,
    void Function(String type, String fingerprint)? onVerifyHostKey,
  }) async {
    const secrets = Secrets();
    final password = await secrets.readSshPassword(host.id);
    final keyPath = await secrets.readSshKeyPath(host.id);
    final passphrase = await secrets.readSshKeyPassphrase(host.id);
    final attachToken = await secrets.readSshAttachToken(host.id);

    String? privateKey;
    if (keyPath.isNotEmpty) {
      final file = File(keyPath);
      if (!await file.exists()) {
        throw SshSessionException('私钥文件不存在：$keyPath（重新导入一次）');
      }
      privateKey = await file.readAsString();
    }

    final config = SshHostConfig(
      id: host.id,
      name: host.name,
      host: host.address,
      port: host.sshPort,
      user: host.user.isEmpty ? 'root' : host.user,
      auth: privateKey != null && privateKey.trim().isNotEmpty
          ? SshAuthMethod.privateKey
          : SshAuthMethod.password,
      dshMode: host.managed ? SshDshMode.managed : SshDshMode.attachOnly,
      remotePort: host.port,
      compression: host.compress,
      launchCommand: 'dsh web',
      workingDirectory: host.workdir.isEmpty ? null : host.workdir,
      hostKeyFingerprint: host.fingerprint.isEmpty ? null : host.fingerprint,
    );

    final sshSecrets = SshSecrets(
      password: password.isEmpty ? null : password,
      privateKey: privateKey,
      passphrase: passphrase.isEmpty ? null : passphrase,
      attachToken: attachToken.isEmpty ? null : attachToken,
    );

    onDetail?.call('正在连接 ${host.address}:${host.sshPort}');
    final SshTransport transport;
    try {
      transport = await DartSshTransport.connect(
        SshConnectParams.of(config, sshSecrets),
        (PresentedHostKey key) {
          // 首次连接由调用方确认后 pin；这里只把看到的指纹报上去。
          onVerifyHostKey?.call(key.shortType, key.fingerprint);
          return true;
        },
      );
    } on Exception catch (error) {
      throw SshSessionException('SSH 连接失败：$error');
    }

    try {
      final bootstrap = RemoteDshBootstrap(
        transport,
        launchCommand: config.launchCommand,
        workingDirectory: config.workingDirectory,
      );
      onDetail?.call(host.managed ? '正在远端拉起 dsh web' : '正在探测远端 dsh');
      final endpoint = await bootstrap.ensureRunning(
        forceRestart: false,
        onDetail: (detail) => onDetail?.call(detail),
      );

      final forwarder = await LocalForwarder.bind(
        () => transport.openTunnel('127.0.0.1', endpoint.port),
      );
      debugPrint(
        'SshSession: 本地 ${forwarder.port} → 远端 127.0.0.1:${endpoint.port}'
        '（${endpoint.reused ? '复用' : '新启动'}）',
      );
      return SshSession._(transport, forwarder, endpoint);
    } catch (error) {
      try {
        transport.close();
      } catch (_) {}
      throw SshSessionException('远端 dsh 启动失败：$error');
    }
  }

  /// 关掉转发与 SSH。顺序不能反：先断本地监听，再断 SSH。
  Future<void> close() async {
    try {
      await _forwarder.close();
    } catch (_) {}
    try {
      _transport.close();
    } catch (_) {}
  }
}

/// SSH 链路的失败（消息已经中文化，界面直接显示）。
class SshSessionException implements Exception {
  const SshSessionException(this.message);

  final String message;

  @override
  String toString() => message;
}
