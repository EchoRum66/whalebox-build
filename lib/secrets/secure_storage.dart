import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// True for the failures trying again can't fix: the saved credentials don't
/// decrypt, or the system key they need is gone.
///
/// 与 dsh-go 同名同签名（顶层函数，判 `PlatformException.code`）：搬过来的
/// relay 后端在 `_guard` 里用它区分「读失败」与「网络错误」——后者会被无限重试。
bool credentialsUnreadable(Object? error) =>
    error is PlatformException &&
    const <String>{
      'secrets_unreadable',
      'secrets_key_missing',
      'secrets_key_unusable',
    }.contains(error.code);

/// 鲸盒对系统密钥库的薄封装。
///
/// dsh-go 在 OHOS 上走 HUKS 通道、其它平台走 flutter_secure_storage；鲸盒只有
/// Android，直接走后者（EncryptedSharedPreferences + Keystore）。里外一层是为了
/// 让搬过来的 `SecureSecretStore` 拿到同一组 `read/write/delete` 签名。
class AppSecureStorage {
  const AppSecureStorage([this._injected]);

  final FlutterSecureStorage? _injected;

  static const FlutterSecureStorage _default = FlutterSecureStorage(
    aOptions: AndroidOptions(encryptedSharedPreferences: true),
  );

  FlutterSecureStorage get _storage => _injected ?? _default;

  Future<String?> read({required String key}) => _storage.read(key: key);

  Future<void> write({required String key, required String? value}) async {
    if (value == null) return delete(key: key);
    await _storage.write(key: key, value: value);
  }

  Future<void> delete({required String key}) => _storage.delete(key: key);

  /// 读出全部键（诊断与「换机迁移」用）。密钥库不可读时抛 PlatformException，
  /// 由调用方用 [credentialsUnreadable] 判断。
  Future<Map<String, String>> readAll() => _storage.readAll();
}
