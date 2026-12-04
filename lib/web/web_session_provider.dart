import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/whale_prefs.dart';
import 'web_surface.dart';

/// 网页会话单例。
///
/// 刻意用 `ref.read` 而不是 `watch`：偏好存储从 null 变成就绪时不能让
/// session 重建——重建就意味着 WebView controller 被丢掉、网页重新加载，
/// 冷启动的所有优化全部作废。
final webSessionProvider = Provider<WebSession>((ref) {
  final snapshot = ref.read(bootSnapshotProvider);
  final session = WebSession(snapshot: snapshot);
  ref.onDispose(session.dispose);
  return session;
});
