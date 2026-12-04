import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:whalebox/remote/link_status.dart';

/// remote 失败态状态机的映射表测试（0.1.11）。
///
/// 这一组是「没有远端主机时也能自证」的部分：错误码 → 分类 → 界面文案
/// 全是纯函数，不需要网络、不需要真实主机。
void main() {
  group('RemoteFailureKind.fromErrorCode：错误码映射表', () {
    const cases = <String, RemoteFailureKind>{
      // 版本 / 协议：只有这一类建议去检查更新
      'UNSUPPORTED_VERSION': RemoteFailureKind.versionTooNew,
      'HARNESS_VERSION_INCOMPATIBLE': RemoteFailureKind.versionTooNew,
      'PROTOCOL_MISMATCH': RemoteFailureKind.versionTooNew,
      'CAPABILITY_NOT_SUPPORTED': RemoteFailureKind.versionTooNew,
      'FRAME_TOO_LARGE': RemoteFailureKind.versionTooNew,
      // 超时
      'HANDSHAKE_TIMEOUT': RemoteFailureKind.handshakeTimeout,
      'HELLO_TIMEOUT': RemoteFailureKind.handshakeTimeout,
      'SSH_HANDSHAKE_TIMEOUT': RemoteFailureKind.handshakeTimeout,
      'TIMEOUT': RemoteFailureKind.handshakeTimeout,
      'RPC_TIMEOUT': RemoteFailureKind.handshakeTimeout,
      // 认证
      'AUTH_FAILED': RemoteFailureKind.authFailed,
      'SSH_AUTH_FAILED': RemoteFailureKind.authFailed,
      'LOGIN_EXPIRED': RemoteFailureKind.authFailed,
      'ACCOUNT_AUTH_REQUIRED': RemoteFailureKind.authFailed,
      'BAD_PRIVATE_KEY': RemoteFailureKind.authFailed,
      'SECRETS_UNREADABLE': RemoteFailureKind.authFailed,
      // TLS / 证书 / 身份
      'TLS_ERROR': RemoteFailureKind.tlsOrCert,
      'CERT_INVALID': RemoteFailureKind.tlsOrCert,
      'PEER_IDENTITY_MISMATCH': RemoteFailureKind.tlsOrCert,
      'HOST_KEY_MISMATCH': RemoteFailureKind.tlsOrCert,
      // 网络
      'HOST_OFFLINE': RemoteFailureKind.networkUnreachable,
      'NETWORK_UNREACHABLE': RemoteFailureKind.networkUnreachable,
      'CONNECTION_REJECTED': RemoteFailureKind.networkUnreachable,
      'RATE_LIMITED': RemoteFailureKind.networkUnreachable,
      // 读不出来
      'SOMETHING_NEW': RemoteFailureKind.unknown,
    };

    cases.forEach((code, expected) {
      test(code, () {
        expect(RemoteFailureKind.fromErrorCode(code), expected);
      });
    });

    test('大小写与分隔符不敏感', () {
      expect(
        RemoteFailureKind.fromErrorCode('remote.protocol_mismatch'),
        RemoteFailureKind.versionTooNew,
      );
      expect(
        RemoteFailureKind.fromErrorCode(' Handshake-Timeout '),
        RemoteFailureKind.handshakeTimeout,
      );
      expect(RemoteFailureKind.fromErrorCode('ssh_auth_failed'), RemoteFailureKind.authFailed);
      expect(RemoteFailureKind.fromErrorCode('cert-untrusted'), RemoteFailureKind.tlsOrCert);
    });

    test('空码与 null 落到 unknown', () {
      expect(RemoteFailureKind.fromErrorCode(null), RemoteFailureKind.unknown);
      expect(RemoteFailureKind.fromErrorCode(''), RemoteFailureKind.unknown);
      expect(RemoteFailureKind.fromErrorCode('   '), RemoteFailureKind.unknown);
    });

    test('UNSUPPORTED_VERSION 按版本号定方向', () {
      // 对方 v2、本端 v1 → 本端太旧，更新鲸盒。
      expect(
        RemoteFailureKind.fromErrorCode(
          'UNSUPPORTED_VERSION',
          peerVersion: 2,
          localVersion: 1,
        ),
        RemoteFailureKind.versionTooNew,
      );
      // 对方 v1、本端已经 v3 → 对方太旧，更新电脑端。
      expect(
        RemoteFailureKind.fromErrorCode(
          'UNSUPPORTED_VERSION',
          peerVersion: 1,
          localVersion: 3,
        ),
        RemoteFailureKind.versionTooOld,
      );
      // 只有对端最低版本时：比本端低 → 对方太旧。
      expect(
        RemoteFailureKind.fromErrorCode(
          'UNSUPPORTED_VERSION',
          peerMinVersion: 1,
          localVersion: 2,
        ),
        RemoteFailureKind.versionTooOld,
      );
      // 完全没有版本信息：按最常见的「对方更新」处理。
      expect(
        RemoteFailureKind.fromErrorCode('UNSUPPORTED_VERSION'),
        RemoteFailureKind.versionTooNew,
      );
    });
  });

  group('是否建议检查更新', () {
    test('只有两个版本类为 true', () {
      for (final kind in RemoteFailureKind.values) {
        expect(
          kind.suggestsUpdate,
          kind == RemoteFailureKind.versionTooNew || kind == RemoteFailureKind.versionTooOld,
          reason: '$kind',
        );
      }
    });

    test('网络与超时可重试，版本与认证不重试', () {
      expect(RemoteFailureKind.handshakeTimeout.retryable, isTrue);
      expect(RemoteFailureKind.networkUnreachable.retryable, isTrue);
      expect(RemoteFailureKind.versionTooNew.retryable, isFalse);
      expect(RemoteFailureKind.versionTooOld.retryable, isFalse);
      expect(RemoteFailureKind.authFailed.retryable, isFalse);
      expect(RemoteFailureKind.tlsOrCert.retryable, isFalse);
    });
  });

  group('人话原因', () {
    test('版本类带具体数字', () {
      final text = RemoteFailureKind.versionTooNew
          .describe(peerVersion: 2, peerMinVersion: 2, localVersion: 1);
      expect(text, contains('≥v2'));
      expect(text, contains('v1'));
      expect(text, contains('更新鲸盒'));

      final old = RemoteFailureKind.versionTooOld.describe(peerVersion: 1, localVersion: 2);
      expect(old, contains('v1'));
      expect(old, contains('电脑端'));
    });

    test('每个分类都有非空标题与原因', () {
      for (final kind in RemoteFailureKind.values) {
        expect(kind.title.trim(), isNotEmpty, reason: '$kind');
        expect(kind.describe().trim(), isNotEmpty, reason: '$kind');
      }
    });
  });

  group('RemoteFailureKind.fromMessage：SSH 那条链只有人话', () {
    test('超时 / 版本 / 认证 / 网络 / 指纹', () {
      expect(
        RemoteFailureKind.fromMessage('SSH 握手超时（20s）'),
        RemoteFailureKind.handshakeTimeout,
      );
      expect(RemoteFailureKind.fromMessage('版本不兼容'), RemoteFailureKind.versionTooNew);
      expect(
        RemoteFailureKind.fromMessage('认证失败：用户名或密码不对'),
        RemoteFailureKind.authFailed,
      );
      expect(
        RemoteFailureKind.fromMessage('连不上 1.2.3.4:22：不可达'),
        RemoteFailureKind.networkUnreachable,
      );
      expect(
        RemoteFailureKind.fromMessage('主机指纹变了，已停止连接'),
        RemoteFailureKind.tlsOrCert,
      );
      expect(RemoteFailureKind.fromMessage(''), RemoteFailureKind.unknown);
      expect(RemoteFailureKind.fromMessage(null), RemoteFailureKind.unknown);
    });

    test('TimeoutException 直接算握手超时', () {
      expect(
        RemoteFailureKind.fromError(TimeoutException('connect')),
        RemoteFailureKind.handshakeTimeout,
      );
    });
  });

  group('HostLinkError → 分类', () {
    test('诊断码优先', () {
      const error = HostLinkError(
        HostLinkErrorKind.other,
        '需要升级鲸盒',
        diagnosticCode: HostLinkDiagnosticCode.remoteUnsupportedVersion,
        retryable: false,
      );
      expect(error.failureKind, RemoteFailureKind.versionTooNew);
    });

    test('没有诊断码时看 HostLinkErrorKind', () {
      const auth = HostLinkError(HostLinkErrorKind.authFailed, '用户名或密码不对');
      expect(auth.failureKind, RemoteFailureKind.authFailed);

      const offline = HostLinkError(HostLinkErrorKind.hostOffline, '主机离线');
      expect(offline.failureKind, RemoteFailureKind.networkUnreachable);

      const cert = HostLinkError(HostLinkErrorKind.hostKeyMismatch, '主机指纹不一致');
      expect(cert.failureKind, RemoteFailureKind.tlsOrCert);

      const timeout = HostLinkError(HostLinkErrorKind.dshTimeout, '等 dsh 打印地址超时');
      expect(timeout.failureKind, RemoteFailureKind.handshakeTimeout);
    });
  });

  group('HostLinkStatus.failure 的语义', () {
    test('failedWith 同时带 error 与 failure', () {
      const error = HostLinkError(HostLinkErrorKind.notLoggedIn, '登录已过期');
      final status = HostLinkStatus.idle.failedWith(error);
      expect(status.phase, HostLinkPhase.failed);
      expect(status.error, same(error));
      expect(status.failure, RemoteFailureKind.authFailed);
      expect(status.summary, '认证失败');
    });

    test('withStep 进入下一步时清掉 failure，withNetwork / withProtocol 保留', () {
      final base = HostLinkStatus(
        HostLinkPhase.failed,
        failure: RemoteFailureKind.versionTooNew,
      );
      // 重试开始：旧原因不能再挂在状态上误导人。
      expect(base.withStep(HostLinkStep.connect).failure, isNull);
      expect(
        base.withNetwork(const RemoteNetworkStatus(path: RelayPath.lan)).failure,
        RemoteFailureKind.versionTooNew,
      );
      expect(
        base
            .withProtocol(
              RemoteProtocolInfo.localOnly(localVersion: 1, localCapabilities: const ['noise-ik']),
            )
            .failure,
        RemoteFailureKind.versionTooNew,
      );
    });

    test('withFailure 能挂上也能清掉', () {
      final failed = HostLinkStatus.idle.withFailure(RemoteFailureKind.handshakeTimeout);
      expect(failed.failure, RemoteFailureKind.handshakeTimeout);
      expect(failed.withFailure(null).failure, isNull);
    });
  });
}
