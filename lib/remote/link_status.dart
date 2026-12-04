import 'dart:async';
import 'dart:math' as math;

import 'package:dsh_client/dsh_client.dart';

import '../l10n/l10n.dart';

/// Where a remote host link stands. Local hosts don't use this (the engine
/// page owns their state).
enum HostLinkPhase {
  /// Not started, or closed.
  idle,

  /// First attempt in progress; [HostLinkStatus.step] says which stage.
  connecting,

  /// A [DshClient] is ready.
  connected,

  /// Lost (or never reached) and retrying with backoff.
  reconnecting,

  /// Gave up: a non-retryable error (auth, host key, missing dsh) or too
  /// many attempts. Needs the person to act or to tap "重试".
  failed,
}

/// The visible stages of an SSH connect, in order. Relay links use
/// [connect] and [login] only.
enum HostLinkStep {
  connect,
  verifyHostKey,
  startDsh,
  tunnel,
  login;

  String get label => switch (this) {
    HostLinkStep.connect => appL10n.remoteStepConnect,
    HostLinkStep.verifyHostKey => appL10n.remoteStepVerifyHostKey,
    HostLinkStep.startDsh => appL10n.remoteStepStartDsh,
    HostLinkStep.tunnel => appL10n.remoteStepTunnel,
    HostLinkStep.login => appL10n.commonSignIn,
  };
}

/// Why a link failed, with a sentence a person can act on.
class HostLinkError implements Exception {
  const HostLinkError(this.kind, this.message, {this.detail, this.retryable = false, this.diagnosticCode});

  final HostLinkErrorKind kind;

  /// One sentence for the UI; diagnostics and recovery steps belong in detail.
  final String message;

  /// Raw technical detail (exception text, remote log tail) for "详情".
  final String? detail;

  /// Network-ish failures are retried automatically; the rest need the person.
  final bool retryable;

  /// A closed diagnostic vocabulary; never a server message or exception text.
  final HostLinkDiagnosticCode? diagnosticCode;

  /// 失败分类：界面据此决定是否建议「检查更新」。
  RemoteFailureKind get failureKind => RemoteFailureKind.fromHostLinkError(this);

  @override
  String toString() => detail == null ? message : appL10n.remoteErrorDetail(message, detail!);
}

/// How a DSH Remote tunnel travels: straight to the computer (LAN or P2P),
/// through a TURN server, or through the Server's relay.
enum RelayPath {
  lan,
  p2p,
  direct,
  turn,
  relay;

  String get label => switch (this) {
    RelayPath.lan => appL10n.remotePathLan,
    RelayPath.p2p => appL10n.remotePathP2p,
    RelayPath.direct => appL10n.remotePathDirect,
    RelayPath.turn => appL10n.remotePathTurn,
    RelayPath.relay => appL10n.remotePathRelay,
  };
}

enum HostLinkErrorKind {
  unreachable,
  authFailed,
  badPrivateKey,
  hostKeyMismatch,
  hostKeyRejected,
  hostKeyUnverified,
  noShell,
  dshNotFound,
  dshStartFailed,
  dshTimeout,
  tunnelFailed,
  loginFailed,
  notLoggedIn,
  hostOffline,
  unavailable,
  other,
}

/// Safe failure provenance for passive diagnostics. Values do not change retry policy.
enum HostLinkDiagnosticCode {
  unknown,
  sshTransportEnded,
  sshKeepaliveMissed,
  sshKickProbeFailed,
  sshTunnelTimedOut,
  sshTunnelRefused,
  sshTunnelFailed,
  remoteHostOffline,
  remoteAccountAuthRequired,
  remoteDeviceRevoked,
  remoteTokenExpired,
  remotePeerIdentityMismatch,
  remoteHostNotTrusted,
  remoteConnectionReplaced,
  remoteConnectionRejected,
  remoteMembershipRequired,
  remoteDeviceNotFound,
  remoteHarnessVersionIncompatible,
  remoteProtocolMismatch,
  remoteUnsupportedVersion,
  remoteCapabilityNotSupported,
  remoteFrameTooLarge,
  remoteInvalidMessage,
  remoteSecureChannelFailed,
  remoteRpcTimeout,
  remoteConnectionFailed,
  remoteRateLimited,
  remoteHistoryModeChanged,
}

/// remote 建链 / 握手失败的原因分类（0.1.11 起）。
///
/// 这一层只回答两件事：
///  * 界面上那句人话原因怎么写（[title] / [describe]）；
///  * 要不要建议用户去点「检查更新」（[suggestsUpdate]）。
///
/// 它**不**参与重连策略：是不是自动重试仍由 [HostLinkError.retryable] 与
/// [Backoff] 决定，两边不互相覆盖。
enum RemoteFailureKind {
  /// 对方协议比本端新（对方要求 ≥x，本端还是旧的）——要升级鲸盒。
  versionTooNew,

  /// 对方协议比本端支持的最低版本还旧——要升级电脑端 dsh。
  versionTooOld,

  /// 握手没在超时窗口内完成（包括建链整体超时兜底）。
  handshakeTimeout,

  /// 账号 / 凭据不对（密码、私钥、token、设备被吊销…）。
  authFailed,

  /// 网络不通、主机离线、被拒绝、限流。
  networkUnreachable,

  /// TLS / 证书 / 设备身份（主机指纹）校验失败。
  tlsOrCert,

  /// 读不出原因：不猜，交给「详情」。
  unknown;

  /// 只有协议区间越界时才值得去检查更新：此时唯一的解法就是换一端的版本。
  bool get suggestsUpdate =>
      this == RemoteFailureKind.versionTooNew || this == RemoteFailureKind.versionTooOld;

  /// 这一类失败是否通常「再试一次就好」。
  ///
  /// 注意：这里只是给界面决定要不要显示「重试」的提示，真正的自动重连
  /// 仍然只看 [HostLinkError.retryable]。
  bool get retryable => switch (this) {
    RemoteFailureKind.handshakeTimeout || RemoteFailureKind.networkUnreachable => true,
    RemoteFailureKind.versionTooNew ||
    RemoteFailureKind.versionTooOld ||
    RemoteFailureKind.authFailed ||
    RemoteFailureKind.tlsOrCert ||
    RemoteFailureKind.unknown => false,
  };

  /// 失败态的短标题（主机行、失败卡标题用）。
  String get title => switch (this) {
    RemoteFailureKind.versionTooNew => '对方协议更新',
    RemoteFailureKind.versionTooOld => '对方协议过旧',
    RemoteFailureKind.handshakeTimeout => '握手超时',
    RemoteFailureKind.authFailed => '认证失败',
    RemoteFailureKind.networkUnreachable => '连不到对方',
    RemoteFailureKind.tlsOrCert => '身份校验失败',
    RemoteFailureKind.unknown => '连接未建立',
  };

  /// 一句人话原因（不带版本号时的通用说法）。
  String get reason => describe();

  /// 一句人话原因；版本类的带上具体数字，方便用户判断该升级哪一端。
  String describe({int? peerVersion, int? peerMinVersion, int? localVersion}) {
    final local = localVersion == null ? null : 'v$localVersion';
    return switch (this) {
      RemoteFailureKind.versionTooNew => peerVersion == null
          ? '对方协议比本端新，本端版本太旧，请更新鲸盒'
          : '对方要求 ≥v${peerMinVersion ?? peerVersion}，本端 ${local ?? '旧版'}，请更新鲸盒',
      RemoteFailureKind.versionTooOld => peerVersion == null
          ? '对方协议比本端支持的最低版本还旧，请更新电脑端 dsh'
          : '本端要求 ≥${local ?? 'v1'}，对方 v$peerVersion 太旧，请更新电脑端 dsh',
      RemoteFailureKind.handshakeTimeout => '握手在超时窗口内没完成：网络慢、对方卡住，或两端协议对不上',
      RemoteFailureKind.authFailed => '账号或凭据不对：重新登录，或检查密码 / 私钥',
      RemoteFailureKind.networkUnreachable => '网络不通或主机离线：确认两边在同一网络、电脑端 dsh 在跑',
      RemoteFailureKind.tlsOrCert => '证书或设备身份与记录不一致：确认这是你自己的电脑，再重新配对',
      RemoteFailureKind.unknown => '没读出具体原因：重试一次，仍失败就看「详情」',
    };
  }

  /// 从错误码字符串判定。大小写、`remote.` 前缀、`-`/`.` 分隔符都不敏感。
  ///
  /// [peerVersion] / [peerMinVersion] / [localVersion] 用来给
  /// `UNSUPPORTED_VERSION` 定方向：对方版本更低 → [versionTooOld]，
  /// 否则一律按「对方更新」处理（这也是实际最常见的情况）。
  static RemoteFailureKind fromErrorCode(
    String? rawCode, {
    int? peerVersion,
    int? peerMinVersion,
    int? localVersion,
  }) {
    var code = _normalizeCode(rawCode);
    if (code.isEmpty) return RemoteFailureKind.unknown;
    if (code.startsWith('REMOTE_')) {
      final stripped = code.substring('REMOTE_'.length);
      if (_versionCodes.contains(stripped) ||
          _timeoutCodes.contains(stripped) ||
          _authCodes.contains(stripped) ||
          _tlsCodes.contains(stripped) ||
          _networkCodes.contains(stripped)) {
        code = stripped;
      }
    }
    if (_versionCodes.contains(code)) {
      if (peerVersion != null && localVersion != null && peerVersion < localVersion) {
        return RemoteFailureKind.versionTooOld;
      }
      if (peerVersion == null &&
          peerMinVersion != null &&
          localVersion != null &&
          peerMinVersion <= localVersion) {
        return RemoteFailureKind.versionTooOld;
      }
      return RemoteFailureKind.versionTooNew;
    }
    if (_timeoutCodes.contains(code)) return RemoteFailureKind.handshakeTimeout;
    if (_authCodes.contains(code)) return RemoteFailureKind.authFailed;
    if (_tlsCodes.contains(code)) return RemoteFailureKind.tlsOrCert;
    if (_networkCodes.contains(code)) return RemoteFailureKind.networkUnreachable;
    return RemoteFailureKind.unknown;
  }

  /// 从 [HostLinkError] 判定：先看诊断码，再看 [HostLinkErrorKind]，
  /// 最后用 message 关键词兜底（SSH 链路的错误只有人话，没有码）。
  static RemoteFailureKind fromHostLinkError(
    HostLinkError error, {
    int? peerVersion,
    int? peerMinVersion,
    int? localVersion,
  }) {
    final byCode = fromErrorCode(
      error.diagnosticCode?.name,
      peerVersion: peerVersion,
      peerMinVersion: peerMinVersion,
      localVersion: localVersion,
    );
    if (byCode != RemoteFailureKind.unknown) return byCode;
    final byKind = switch (error.kind) {
      HostLinkErrorKind.unreachable || HostLinkErrorKind.hostOffline => RemoteFailureKind.networkUnreachable,
      HostLinkErrorKind.authFailed ||
      HostLinkErrorKind.badPrivateKey ||
      HostLinkErrorKind.notLoggedIn ||
      HostLinkErrorKind.loginFailed => RemoteFailureKind.authFailed,
      HostLinkErrorKind.hostKeyMismatch ||
      HostLinkErrorKind.hostKeyUnverified ||
      HostLinkErrorKind.hostKeyRejected => RemoteFailureKind.tlsOrCert,
      HostLinkErrorKind.dshTimeout => RemoteFailureKind.handshakeTimeout,
      HostLinkErrorKind.unavailable ||
      HostLinkErrorKind.noShell ||
      HostLinkErrorKind.dshNotFound ||
      HostLinkErrorKind.dshStartFailed ||
      HostLinkErrorKind.tunnelFailed ||
      HostLinkErrorKind.other => RemoteFailureKind.unknown,
    };
    if (byKind != RemoteFailureKind.unknown) return byKind;
    return fromMessage(error.message);
  }

  /// 从人话里兜底判定（SSH / bootstrap 那条链只有 message）。
  ///
  /// 只在拿不到结构化错误码时用；顺序按「越具体越先判」排。
  static RemoteFailureKind fromMessage(String? message) {
    final text = (message ?? '').toLowerCase();
    if (text.isEmpty) return RemoteFailureKind.unknown;
    if (text.contains('超时') || text.contains('timeout') || text.contains('timed out')) {
      return RemoteFailureKind.handshakeTimeout;
    }
    if (text.contains('证书') ||
        text.contains('cert') ||
        text.contains('指纹') ||
        text.contains('tls') ||
        text.contains('身份')) {
      return RemoteFailureKind.tlsOrCert;
    }
    if (text.contains('不兼容') ||
        text.contains('版本') ||
        text.contains('protocol') ||
        text.contains('version')) {
      return RemoteFailureKind.versionTooNew;
    }
    if (text.contains('认证') ||
        text.contains('auth') ||
        text.contains('密码') ||
        text.contains('私钥') ||
        text.contains('登录')) {
      return RemoteFailureKind.authFailed;
    }
    if (text.contains('连不上') ||
        text.contains('不可达') ||
        text.contains('unreachable') ||
        text.contains('offline') ||
        text.contains('离线') ||
        text.contains('网络') ||
        text.contains('socket') ||
        text.contains('拒绝') ||
        text.contains('refused')) {
      return RemoteFailureKind.networkUnreachable;
    }
    return RemoteFailureKind.unknown;
  }

  /// 任意异常 → 分类。UI 的 catch 分支统一走这里，保证不会因为一个怪异常而白屏。
  static RemoteFailureKind fromError(
    Object? error, {
    int? peerVersion,
    int? peerMinVersion,
    int? localVersion,
  }) {
    if (error is HostLinkError) {
      return fromHostLinkError(
        error,
        peerVersion: peerVersion,
        peerMinVersion: peerMinVersion,
        localVersion: localVersion,
      );
    }
    if (error is TimeoutException) return RemoteFailureKind.handshakeTimeout;
    return fromMessage('$error');
  }

  /// 错误码归一化：驼峰先拆成下划线，非字母数字一律变 `_`，去首尾下划线，
  /// 转大写。这样 `remote.protocol_mismatch`、`Remote-Protocol-Mismatch`、
  /// `remoteUnsupportedVersion`、` REMOTE_PROTOCOL_MISMATCH ` 都会落到同一个键上。
  static String _normalizeCode(String? rawCode) {
    final raw = (rawCode ?? '').trim();
    if (raw.isEmpty) return '';
    final buffer = StringBuffer();
    for (var i = 0; i < raw.length; i++) {
      final ch = raw[i];
      final upper = ch == ch.toUpperCase() && ch != ch.toLowerCase();
      if (upper && i > 0) {
        final prev = raw[i - 1];
        final prevLower = prev == prev.toLowerCase() && prev != prev.toUpperCase();
        final prevDigit = RegExp(r'[0-9]').hasMatch(prev);
        final next = i + 1 < raw.length ? raw[i + 1] : '';
        final nextLower = next == next.toLowerCase() && next != next.toUpperCase();
        // aB → a_B；ABc → A_Bc（`SSHAuthFailed` → `SSH_AUTH_FAILED`）。
        if (prevLower || prevDigit || (prev == prev.toUpperCase() && nextLower)) {
          buffer.write('_');
        }
      }
      final isAlphaNum = RegExp(r'[A-Za-z0-9]').hasMatch(ch);
      buffer.write(isAlphaNum ? ch.toUpperCase() : '_');
    }
    return buffer
        .toString()
        .replaceAll(RegExp(r'_+'), '_')
        .replaceAll(RegExp(r'^_+|_+$'), '');
  }
}

/// 需要更新一端的协议码：`UNSUPPORTED_VERSION` 在 [RemoteFailureKind.fromErrorCode]
/// 里还会再按版本号定方向，其余几个只能说明「两端对不上」。
const Set<String> _versionCodes = <String>{
  'UNSUPPORTED_VERSION',
  'HARNESS_VERSION_INCOMPATIBLE',
  'PROTOCOL_MISMATCH',
  'CAPABILITY_NOT_SUPPORTED',
  'FRAME_TOO_LARGE',
  'VERSION_INCOMPATIBLE',
  'PROTOCOL_ERROR',
};

const Set<String> _timeoutCodes = <String>{
  'HANDSHAKE_TIMEOUT',
  'HELLO_TIMEOUT',
  'SSH_HANDSHAKE_TIMEOUT',
  'CONNECT_TIMEOUT',
  'CONNECTION_TIMEOUT',
  'TIMEOUT',
  'TIMED_OUT',
  'RPC_TIMEOUT',
  'TUNNEL_TIMEOUT',
  'DIRECT_TIMEOUT',
  'TURN_TIMEOUT',
  'BOOTSTRAP_TIMEOUT',
  'DSH_START_TIMEOUT',
};

const Set<String> _authCodes = <String>{
  'AUTH_FAILED',
  'AUTHENTICATION_FAILED',
  'SSH_AUTH_FAILED',
  'LOGIN_FAILED',
  'LOGIN_EXPIRED',
  'LOGIN_CANCELLED',
  'ACCOUNT_AUTH_REQUIRED',
  'TOKEN_EXPIRED',
  'DEVICE_REVOKED',
  'DEVICE_NOT_FOUND',
  'BAD_PRIVATE_KEY',
  'PRIVATE_KEY_REJECTED',
  'KEY_PASSWORD',
  'SECRETS_UNREADABLE',
  'CREDENTIALS_UNREADABLE',
};

const Set<String> _tlsCodes = <String>{
  'TLS_ERROR',
  'TLS_HANDSHAKE_FAILED',
  'CERT_INVALID',
  'CERT_EXPIRED',
  'CERT_UNTRUSTED',
  'CERTIFICATE_ERROR',
  'SECURE_CHANNEL_FAILED',
  'PEER_IDENTITY_MISMATCH',
  'HOST_NOT_TRUSTED',
  'HOST_KEY_MISMATCH',
  'HOST_KEY_REJECTED',
  'HOST_KEY_UNVERIFIED',
  'IDENTITY_KEY_CHANGED',
  'FINGERPRINT_CHANGED',
};

const Set<String> _networkCodes = <String>{
  'HOST_OFFLINE',
  'CONNECTION_FAILED',
  'CONNECTION_REJECTED',
  'NETWORK_UNREACHABLE',
  'NETWORK_ERROR',
  'SOCKET_ERROR',
  'SOCKET_EXCEPTION',
  'NO_ROUTE',
  'UNREACHABLE',
  'RATE_LIMITED',
  'DIRECT_FAILED',
  'TURN_FAILED',
  'TURN_UNAVAILABLE',
  'PATH_UNVERIFIED',
  'WEBRTC_UNAVAILABLE',
};

enum NetworkIpVersion { ipv4, ipv6 }

enum NetworkIceProtocol { udp, tcp }

/// Measured facts for one encrypted Remote connection. Missing values are unknown.
class RemoteNetworkStatus {
  const RemoteNetworkStatus({
    this.path,
    this.connectDuration,
    this.roundTripTime,
    this.fallbackReason,
    this.observedAt,
    this.localIpVersion,
    this.remoteIpVersion,
    this.iceProtocol,
  });
  final RelayPath? path;
  final Duration? connectDuration;
  final Duration? roundTripTime;
  final NetworkIpVersion? localIpVersion;
  final NetworkIpVersion? remoteIpVersion;
  final NetworkIceProtocol? iceProtocol;

  /// A fixed code, never an arbitrary transport exception or candidate address.
  final String? fallbackReason;
  final DateTime? observedAt;

  String? get safeFallbackReason => fallbackReason == null
      ? null
      : const {
          'webrtcUnavailable',
          'directFailed',
          'directTimeout',
          'directRecentlyFailed',
          'turnUnavailable',
          'turnFailed',
          'turnTimeout',
          'pathUnverified',
        }.contains(fallbackReason)
      ? fallbackReason
      : 'unknown';
}

/// Optional support; SSH links and older backends need no synthetic measurements.
abstract interface class NetworkInspectableHostLink {
  Future<RemoteNetworkStatus?> inspectNetwork();
}

/// 一次握手协商的结果（0.1.10 起）。
///
/// 字段语义：
///  * [localVersion] 本端协议版本（整数，来自 dsh_remote 的 protocolVersion）；
///  * [peerVersion] 对端发来的版本；没有握手过就是 null（界面显示「未知」）；
///  * [peerMinVersion] 对端要求的最低版本；
///  * [sharedCapabilities] 双方都有的能力（按能力决定行为，不看版本号）；
///  * [degraded] 走了降级路径（能力取交集后少了什么）；
///  * [incompatibleReason] 不兼容时的人话（「对方要求 ≥2，本端 1，请更新」）。
class RemoteProtocolInfo {
  const RemoteProtocolInfo({
    required this.localVersion,
    required this.localCapabilities,
    this.peerVersion,
    this.peerMinVersion,
    this.sharedCapabilities = const <String>{},
    this.degraded = false,
    this.incompatibleReason,
  });

  /// 还没握手时的占位（本端信息已经有，对端未知）。
  factory RemoteProtocolInfo.localOnly({
    required int localVersion,
    required List<String> localCapabilities,
  }) =>
      RemoteProtocolInfo(
        localVersion: localVersion,
        localCapabilities: localCapabilities.toSet(),
      );

  final int localVersion;
  final Set<String> localCapabilities;
  final int? peerVersion;
  final int? peerMinVersion;
  final Set<String> sharedCapabilities;
  final bool degraded;
  final String? incompatibleReason;

  bool get negotiated => peerVersion != null;
  bool get incompatible => incompatibleReason != null;

  /// 主机页那一行：本端 v1 · 对方 v1 · 协商 3 项；未握手时说「未交换」。
  String get summary {
    final peer = peerVersion == null ? '未交换' : '对方 v$peerVersion';
    if (incompatible) return '本端 v$localVersion · $peer · 不兼容';
    if (!negotiated) return '本端 v$localVersion · $peer';
    final shared = sharedCapabilities.length;
    return '本端 v$localVersion · $peer · 共同能力 $shared${degraded ? ' · 降级' : ''}';
  }

  RemoteProtocolInfo withPeer({
    required int peerVersion,
    int? peerMinVersion,
    required Set<String> peerCapabilities,
  }) {
    final shared = localCapabilities.intersection(peerCapabilities);
    return RemoteProtocolInfo(
      localVersion: localVersion,
      localCapabilities: localCapabilities,
      peerVersion: peerVersion,
      peerMinVersion: peerMinVersion,
      sharedCapabilities: shared,
      degraded: shared.length < localCapabilities.length,
    );
  }
}

class HostLinkStatus {
  const HostLinkStatus(
    this.phase, {
    this.step,
    this.completed = const {},
    this.error,
    this.attempt = 0,
    this.nextRetryAt,
    this.detail,
    this.path,
    this.network,
    this.protocol,
    this.failure,
  });

  static const idle = HostLinkStatus(HostLinkPhase.idle);

  final HostLinkPhase phase;

  /// Stage in progress while connecting / reconnecting.
  final HostLinkStep? step;

  /// Stages already done in this attempt (for the step-by-step progress list).
  final Set<HostLinkStep> completed;

  /// Last failure: final when [phase] is failed, informative while reconnecting.
  final HostLinkError? error;

  /// Reconnect attempt number (1-based) while [phase] is reconnecting.
  final int attempt;
  final DateTime? nextRetryAt;

  /// Optional one-line progress note ("复用已在运行的 DSH" …).
  final String? detail;

  /// DSH Remote, connected: how the tunnel travels.
  final RelayPath? path;
  final RemoteNetworkStatus? network;

  /// 握手协商结果（0.1.10 起）。未握手时为 null。
  final RemoteProtocolInfo? protocol;

  /// 失败分类（0.1.11 起）。仅 [HostLinkPhase.failed] /
  /// [HostLinkPhase.reconnecting] 时有意义，其余阶段为 null。
  ///
  /// 与 [error] 并存而不是替代它：error 保留技术详情与 retryable，
  /// failure 只给界面做「说人话 + 要不要检查更新」的判断。
  final RemoteFailureKind? failure;

  HostLinkStatus withProtocol(RemoteProtocolInfo value) => HostLinkStatus(
    phase,
    step: step,
    completed: completed,
    error: error,
    attempt: attempt,
    nextRetryAt: nextRetryAt,
    detail: detail,
    path: path,
    network: network,
    protocol: value,
    failure: failure,
  );

  HostLinkStatus withNetwork(RemoteNetworkStatus value) => HostLinkStatus(
    phase,
    step: step,
    completed: completed,
    error: error,
    attempt: attempt,
    nextRetryAt: nextRetryAt,
    detail: detail,
    path: value.path,
    network: value,
    protocol: protocol,
    failure: failure,
  );

  /// 挂上 / 清掉失败分类。[withStep] 进入新一步时由调用方清空
  /// （重试成功后再显示旧原因会误导人）。
  HostLinkStatus withFailure(RemoteFailureKind? value) => HostLinkStatus(
    phase,
    step: step,
    completed: completed,
    error: error,
    attempt: attempt,
    nextRetryAt: nextRetryAt,
    detail: detail,
    path: path,
    network: network,
    protocol: protocol,
    failure: value,
  );

  /// 一次失败：phase 落到 failed，error 与 failure 同时带上。
  HostLinkStatus failedWith(HostLinkError error) => HostLinkStatus(
    HostLinkPhase.failed,
    step: step,
    completed: completed,
    error: error,
    attempt: attempt,
    nextRetryAt: nextRetryAt,
    detail: detail,
    path: path,
    network: network,
    protocol: protocol,
    failure: error.failureKind,
  );

  bool get isConnected => phase == HostLinkPhase.connected;
  bool get isBusy => phase == HostLinkPhase.connecting || phase == HostLinkPhase.reconnecting;

  /// Moves to [next]; every earlier stage counts as done.
  HostLinkStatus withStep(HostLinkStep next, {String? detail}) => HostLinkStatus(
    phase == HostLinkPhase.reconnecting ? HostLinkPhase.reconnecting : HostLinkPhase.connecting,
    step: next,
    completed: {
      for (final s in HostLinkStep.values)
        if (s.index < next.index) s,
    },
    attempt: attempt,
    detail: detail,
    protocol: protocol,
  );

  /// Short status text for chips and rows.
  String get summary => switch (phase) {
    HostLinkPhase.idle => appL10n.commonNotConnected,
    HostLinkPhase.connecting => step == null ? appL10n.remoteConnecting : '${step!.label}…',
    HostLinkPhase.connected => appL10n.remoteConnected,
    HostLinkPhase.reconnecting => attempt <= 1 ? appL10n.remoteReconnecting : appL10n.remoteReconnectAttempt(attempt),
    HostLinkPhase.failed => failure?.title ?? appL10n.commonConnectionFailed,
  };

  @override
  String toString() => 'HostLinkStatus($phase, step: $step, attempt: $attempt, error: $error)';
}

/// A connection to one non-local DSH host, SSH or relay.
///
/// [open] resolves with the first ready [DshClient]; later the link keeps
/// itself alive (keepalive, network changes, backoff) and publishes a fresh
/// client on [clients] when the old one can't be recovered (e.g. the remote
/// `dsh web` restarted on another port). The previous client is closed by
/// the link after the new one has been published.
abstract class HostLink {
  HostLinkStatus get status;
  Stream<HostLinkStatus> get statuses;

  /// The ready client while connected.
  DshClient? get currentClient;

  /// Replacement clients after the first one.
  Stream<DshClient> get clients;

  Future<DshClient> open();

  /// Network changed / app resumed: check now instead of waiting for backoff.
  void kick();

  /// Gives up any backoff and tries again from scratch (the "重试" button).
  void retry();

  Future<void> close();
}

/// Exponential backoff with full jitter: 1, 2, 4 … capped at [max].
class Backoff {
  Backoff({
    this.initial = const Duration(seconds: 1),
    this.max = const Duration(seconds: 30),
    this.maxAttempts = 8,
    math.Random? random,
  }) : _random = random ?? math.Random();

  final Duration initial;
  final Duration max;

  /// Attempts before giving up; `null` retries forever.
  final int? maxAttempts;
  final math.Random _random;
  int attempt = 0;

  bool get exhausted => maxAttempts != null && attempt >= maxAttempts!;

  /// Delay before the next attempt; increments [attempt].
  Duration next() {
    attempt++;
    final exp = initial.inMilliseconds * math.pow(2, attempt - 1);
    final capped = math.min(exp.toDouble(), max.inMilliseconds.toDouble());
    // Half fixed, half jitter: never zero, still spread out.
    final ms = capped / 2 + _random.nextDouble() * capped / 2;
    return Duration(milliseconds: ms.round());
  }

  void reset() => attempt = 0;
}

/// A timer that can be cut short (network change / retry) — the wait between
/// reconnect attempts.
class InterruptibleDelay {
  Timer? _timer;
  Completer<void>? _completer;

  Future<void> wait(Duration duration) {
    cancel();
    final completer = _completer = Completer<void>();
    _timer = Timer(duration, () {
      if (!completer.isCompleted) completer.complete();
    });
    return completer.future;
  }

  /// Ends the current wait now.
  void skip() {
    _timer?.cancel();
    final completer = _completer;
    if (completer != null && !completer.isCompleted) completer.complete();
  }

  void cancel() => skip();

  bool get waiting => _completer != null && !_completer!.isCompleted;
}
