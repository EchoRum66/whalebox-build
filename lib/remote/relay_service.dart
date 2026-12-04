import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'relay/dsh_remote_backend.dart';
import 'relay/relay_backend.dart';
import 'secret_store.dart';

/// DSH Remote 后端（照 dsh-go 的装配方式）。
///
/// 只做一件事：把 `dsh_remote` 包接到鲸盒的密钥库上。协议细节（账号登录、
/// Host 目录与 key pinning、Relay 上的 Noise IK、LAN→P2P→TURN→Relay 的路由）
/// 全在 `packages/dsh_remote` 里，这里不重复实现。
///
/// 默认服务器由配对码里的 `server` 字段决定（码里写哪个就连哪个）；
/// 这个实例只负责「还没有配对码时」的账号态。
final dshRemoteBackendProvider = Provider<DshRemoteRelayBackend>((ref) {
  return DshRemoteRelayBackend(
    secrets: SecureSecretStore(),
    clientVersion: '0.1.8',
  );
});

/// 账号 / Host 目录（RelayBackend）。
final relayBackendProvider = Provider<RelayBackend>(
  (ref) => ref.watch(dshRemoteBackendProvider),
);

/// 配对能力（RelayPairingBackend）。
final relayPairingProvider = Provider<RelayPairingBackend>(
  (ref) => ref.watch(dshRemoteBackendProvider),
);
