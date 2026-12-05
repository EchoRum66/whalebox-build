import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// 所有敏感串的存取口。
///
/// 用 flutter_secure_storage（Android 上落到 EncryptedSharedPreferences / Keystore）：
/// DeepSeek API Key 与 SSH 密码/私钥都不能进普通偏好——备份、adb backup、
/// 或者多用户切换都会把它们带出去。
class Secrets {
  const Secrets();

  static const FlutterSecureStorage _storage = FlutterSecureStorage(
    aOptions: AndroidOptions(encryptedSharedPreferences: true),
  );

  static const String _kDeepSeekKey = 'deepseek.apiKey';
  static const String _kDeepSeekBase = 'deepseek.baseUrl';
  static const String _kDeepSeekModel = 'deepseek.model';

  // ── DeepSeek ──────────────────────────────────────────────

  Future<String> readDeepSeekKey() async =>
      (await _storage.read(key: _kDeepSeekKey)) ?? '';

  Future<void> writeDeepSeekKey(String value) async {
    if (value.trim().isEmpty) {
      await _storage.delete(key: _kDeepSeekKey);
      return;
    }
    await _storage.write(key: _kDeepSeekKey, value: value.trim());
  }

  Future<String> readDeepSeekBaseUrl() async {
    final value = await _storage.read(key: _kDeepSeekBase);
    return (value == null || value.trim().isEmpty) ? 'https://api.deepseek.com' : value;
  }

  Future<void> writeDeepSeekBaseUrl(String value) async {
    if (value.trim().isEmpty) {
      await _storage.delete(key: _kDeepSeekBase);
      return;
    }
    await _storage.write(key: _kDeepSeekBase, value: value.trim());
  }

  Future<String> readDeepSeekModel() async {
    final value = await _storage.read(key: _kDeepSeekModel);
    return (value == null || value.trim().isEmpty) ? 'deepseek-chat' : value;
  }

  Future<void> writeDeepSeekModel(String value) async {
    await _storage.write(key: _kDeepSeekModel, value: value.trim());
  }

  // ── SSH 凭据（按 host id 分开存）───────────────────────────

  String _sshKey(String hostId, String field) => 'ssh.$hostId.$field';

  Future<String> readSshPassword(String hostId) async =>
      (await _storage.read(key: _sshKey(hostId, 'password'))) ?? '';

  Future<void> writeSshPassword(String hostId, String value) async {
    if (value.isEmpty) {
      await _storage.delete(key: _sshKey(hostId, 'password'));
      return;
    }
    await _storage.write(key: _sshKey(hostId, 'password'), value: value);
  }

  /// 私钥的**引用**（绝对路径）与口令。私钥内容本身不进 secure storage：
  /// 用户既然是从文件选择器导入的，就说明文件在那台设备上，存路径更安全
  /// （也避免每次换行都要重新导入一遍）。
  Future<String> readSshKeyPath(String hostId) async =>
      (await _storage.read(key: _sshKey(hostId, 'keyPath'))) ?? '';

  Future<void> writeSshKeyPath(String hostId, String value) async {
    if (value.isEmpty) {
      await _storage.delete(key: _sshKey(hostId, 'keyPath'));
      return;
    }
    await _storage.write(key: _sshKey(hostId, 'keyPath'), value: value);
  }

  Future<String> readSshKeyPassphrase(String hostId) async =>
      (await _storage.read(key: _sshKey(hostId, 'keyPassphrase'))) ?? '';

  /// 「只连接」模式下，用户填的现成 dsh web launch token。
  ///
  /// 从 dsh-go 的 `SshSecrets.attachToken` 对齐来的：远端已经在跑、且用户
  /// 手里有那条带 token 的地址时，不必托管启动也能进。
  Future<String> readSshAttachToken(String hostId) async =>
      (await _storage.read(key: _sshKey(hostId, 'attachToken'))) ?? '';

  Future<void> writeSshAttachToken(String hostId, String value) async {
    if (value.isEmpty) {
      await _storage.delete(key: _sshKey(hostId, 'attachToken'));
      return;
    }
    await _storage.write(key: _sshKey(hostId, 'attachToken'), value: value);
  }

  Future<void> writeSshKeyPassphrase(String hostId, String value) async {
    if (value.isEmpty) {
      await _storage.delete(key: _sshKey(hostId, 'keyPassphrase'));
      return;
    }
    await _storage.write(key: _sshKey(hostId, 'keyPassphrase'), value: value);
  }

  Future<void> clearSsh(String hostId) async {
    for (final field in <String>['password', 'keyPath', 'keyPassphrase']) {
      await _storage.delete(key: _sshKey(hostId, field));
    }
  }
}

/// DeepSeek API Key 的只读视图。
///
/// 为什么要有它：设置页那一行要显示 `sk-…xxxx`，而写 Key 的只有 [Secrets]。
/// 保存成功后 `ref.invalidate(apiKeyProvider)`，所有读它的地方（设置页的行、
/// 账号页的副标题）立刻拿到新值——不用各自维护一份缓存。
final apiKeyProvider = FutureProvider<String>((ref) async {
  final key = await const Secrets().readDeepSeekKey();
  return key.trim();
});
