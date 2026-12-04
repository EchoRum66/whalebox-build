/// DeepSeek 账号服务（Host 侧 `account/*` Remote 命名空间）的薄客户端。
///
/// 照搬 dsh-go `app/lib/state/account_api.dart` 的**协议与模型**：
/// PKCE、`/oauth/callback` 路由、凭据库、`deepseek-account` 模型路由全在 Host
/// 里，App 只负责发起/取消一次登录、读展示用的 profile 与钱包。token 不进 App。
///
/// ```
/// 线上形状（照 dsh_client 的 DshHttpCarrier）
/// POST /api/account/<method>
/// {"type":"client-request","rpcId":"<uuid>","method":"account/<method>",
///  "payload":{"args":{...}}}
/// 200 {"type":"server-response","rpcId":"<uuid>",
///      "result":{"ok":true,"value":{...}}}          // void 时无 value
/// 200 {"type":"server-response","rpcId":"<uuid>",
///      "result":{"ok":false,"error":{"code","message"}}}
/// ```
///
/// 方法：
/// ```
/// account/getState                                  -> AccountView
/// account/startSignIn {client, callbackOrigin, loginSource} -> AccountView
/// account/cancelSignIn {attemptId}                  -> AccountView
/// account/signOut {client}                          -> AccountView
/// account/getProfile {client}                       -> {status, value} | null
/// account/getBalance {client}                       -> {status, value, bonusWallets} | null
/// account/hasRunningAccountTasks                    -> bool
/// ```
///
/// **和 dsh-go 的唯一差别**：dsh-go 用 `account/watch` 的 mux 流拿状态更新；
/// 鲸盒的通道是 WebView 里的同源 fetch（cookie 只在 WebView 的 jar 里，
/// 原生侧复制不到——`engine_version.dart` 是同一条理由），拿不到长连接流，
/// 所以登录进行中用**轮询 getState** 替代 watch。语义等价：每次都是一个完整
/// 快照，终态（succeeded / failed / cancelled / expired）一出现就停。
library;

import 'dart:async';
import 'dart:convert';
import 'dart:math';

import '../web/web_surface.dart';

// ── 线上取值 ──────────────────────────────────────────────────────────────────

/// `AccountView.status`：存了授权不等于服务端还认。
enum AccountStatus { signedOut, credentialStored }

/// `SignInAttemptView.phase`。
enum SignInPhase {
  initializing,
  waitingBrowser,
  exchanging,
  committing,
  succeeded,
  cancelled,
  expired,
  failed;

  static SignInPhase? fromWire(String? value) => switch (value) {
    'initializing' => initializing,
    'waiting-browser' => waitingBrowser,
    'exchanging' => exchanging,
    'committing' => committing,
    'succeeded' => succeeded,
    'cancelled' => cancelled,
    'expired' => expired,
    'failed' => failed,
    _ => null,
  };

  bool get isActive =>
      this == initializing || this == waitingBrowser || this == exchanging || this == committing;
}

/// `SignInErrorCode`：`no-response` = fetch 没拿到 Response（离线/DNS/超时）；
/// `network` = HTTP 失败；`protocol` = 响应非法或业务拒绝；`expired` = 尝试超时；
/// `storage` = 本地凭据库。
enum SignInErrorCode {
  noResponse,
  network,
  protocol,
  expired,
  storage,
  unknown;

  static SignInErrorCode? fromWire(String? value) => switch (value) {
    null => null,
    'no-response' => noResponse,
    'network' => network,
    'protocol' => protocol,
    'expired' => expired,
    'storage' => storage,
    _ => unknown,
  };
}

/// 哪一端发起的尝试。Host 把它拼进 Platform 的完成地址：`web` 在浏览器标签里
/// 渲染一页「登录失败，关掉这个标签」；`desktop` 回 204。手机上的内嵌 WebView
/// 需要那一页可见，所以鲸盒固定报 `web`。
enum LoginSource {
  web('web'),
  desktop('desktop');

  const LoginSource(this.wire);
  final String wire;
}

class SignInAttempt {
  const SignInAttempt({required this.id, required this.phase, this.authorizeUrl, this.expiresAt, this.errorCode});

  final String id;
  final SignInPhase phase;

  /// Platform 授权页；等浏览器的时候才有。
  final String? authorizeUrl;
  final DateTime? expiresAt;
  final SignInErrorCode? errorCode;

  static SignInAttempt? fromJson(Object? json) {
    final map = _asMap(json);
    final id = _asString(map?['id']);
    final phase = SignInPhase.fromWire(_asString(map?['phase']));
    if (map == null || id == null || id.isEmpty || phase == null) return null;
    final expires = map['expiresAt'];
    return SignInAttempt(
      id: id,
      phase: phase,
      authorizeUrl: _asString(map['authorizeUrl']),
      expiresAt: expires is num ? DateTime.fromMillisecondsSinceEpoch(expires.toInt()) : null,
      errorCode: SignInErrorCode.fromWire(_asString(map['errorCode'])),
    );
  }
}

/// 由 Host 的 `platformOrigin` 推出的浏览器目标；永远不带 token。
class AccountLinks {
  const AccountLinks({required this.usageUrl, required this.topUpUrl});

  final String usageUrl;
  final String topUpUrl;

  static AccountLinks? fromJson(Object? json) {
    final map = _asMap(json);
    final usage = _asString(map?['usageUrl']);
    final topUp = _asString(map?['topUpUrl']);
    if (usage == null || topUp == null) return null;
    return AccountLinks(usageUrl: usage, topUpUrl: topUp);
  }
}

class AccountView {
  const AccountView({required this.status, this.links, this.attempt});

  final AccountStatus status;
  final AccountLinks? links;

  /// 最近一次尝试，包括终态——直到下一次尝试才换掉。
  final SignInAttempt? attempt;

  bool get signedIn => status == AccountStatus.credentialStored;

  static AccountView fromJson(Object? json) {
    final map = _asMap(json);
    if (map == null) throw const AccountProtocolError('account view 不是对象');
    final status = switch (_asString(map['status'])) {
      'credential-stored' => AccountStatus.credentialStored,
      'signed-out' => AccountStatus.signedOut,
      final other => throw AccountProtocolError('未知的 account status：$other'),
    };
    return AccountView(
      status: status,
      links: AccountLinks.fromJson(map['links']),
      attempt: SignInAttempt.fromJson(map['attempt']),
    );
  }
}

/// 展示身份；[contact] 保留 Platform 的打码（`305******08@qq.com`）。
class AccountProfile {
  const AccountProfile({this.id, this.name, this.contact, this.avatarUrl});

  final String? id;
  final String? name;
  final String? contact;
  final String? avatarUrl;

  /// 名字 → 打码联系方式 → 「DeepSeek 账号」（顺序照 DSH 侧栏）。
  String get displayName {
    final n = name?.trim() ?? '';
    if (n.isNotEmpty) return n;
    final c = contact?.trim() ?? '';
    return c.isNotEmpty ? c : 'DeepSeek 账号';
  }

  static AccountProfile fromJson(Object? json) {
    final map = _asMapOrEmpty(json);
    String? text(String key) {
      final v = _asString(map[key])?.trim();
      return v == null || v.isEmpty ? null : v;
    }

    return AccountProfile(id: text('id'), name: text('name'), contact: text('contact'), avatarUrl: text('avatarUrl'));
  }
}

/// 一个钱包；[balance] 是 Platform 的十进制字符串，原样保留（`0E-16`、
/// `5.0000000000000000`）。
class AccountWallet {
  const AccountWallet({required this.currency, required this.balance});

  final String currency;
  final String balance;

  static AccountWallet? fromJson(Object? json) {
    final map = _asMap(json);
    final currency = _asString(map?['currency']);
    final balance = _asString(map?['balance']);
    if (currency == null || balance == null) return null;
    return AccountWallet(currency: currency, balance: balance);
  }
}

/// 充值余额（`normal_wallets`）与赠送余额（`bonus_wallets`），分开存。
class AccountBalance {
  const AccountBalance({this.recharge = const [], this.bonus = const []});

  final List<AccountWallet> recharge;
  final List<AccountWallet> bonus;
}

/// Platform 答不出 profile 或 balance（授权仍然保留）。
class AccountQueryFailed implements Exception {
  const AccountQueryFailed(this.field);
  final String field;

  @override
  String toString() => 'AccountQueryFailed($field)';
}

class AccountProtocolError implements Exception {
  const AccountProtocolError(this.message);
  final String message;

  @override
  String toString() => message;
}

/// 调用方身份；Host 据此补 `x-client-version/-locale/-timezone-offset` 头。
class AccountClientMetadata {
  const AccountClientMetadata({
    required this.version,
    required this.locale,
    required this.timezoneOffsetSeconds,
  });

  factory AccountClientMetadata.current(String version) => AccountClientMetadata(
    version: version,
    locale: 'zh-CN',
    timezoneOffsetSeconds: DateTime.now().timeZoneOffset.inSeconds,
  );

  final String version;
  final String locale;
  final int timezoneOffsetSeconds;

  Map<String, Object?> toJson() => <String, Object?>{
    'version': version,
    'locale': locale,
    'timezoneOffsetSeconds': timezoneOffsetSeconds,
  };
}

// ── RPC ──────────────────────────────────────────────────────────────────────

/// 一次没有结果值的调用也一样会返回 200 + `ok: true`。
class AccountRpc {
  AccountRpc({
    required WebSession session,
    required this.callbackOrigin,
    required this.clientVersion,
    this.onTrace,
  }) : _session = session;

  final WebSession _session;

  /// `http://127.0.0.1:<port>`：这台手机上的浏览器能到达 Host 的
  /// `/oauth/callback`。Host 只收带端口的 loopback HTTP origin。
  final String callbackOrigin;

  final String clientVersion;

  /// 诊断用：每次调用（方法名、耗时、成败）都回给调用方。
  final void Function(String method, Duration cost, bool ok, String? error)? onTrace;

  Map<String, Object?> get client => AccountClientMetadata.current(clientVersion).toJson();

  static final Random _random = Random.secure();

  /// 只要格式像 uuid v4：Host 拿它把响应和请求对上，不校验来源。这里不引
  /// `uuid` 包，自己拼 128 位。
  static String _rpcId() {
    final bytes = List<int>.generate(16, (_) => _random.nextInt(256));
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-${hex.substring(12, 16)}-'
        '${hex.substring(16, 20)}-${hex.substring(20)}';
  }

  /// 发一次 unary 调用，返回 `result.value`（void 方法为 null）。
  Future<Object?> call(String method, [Map<String, Object?> args = const {}]) async {
    final started = DateTime.now();
    final rpcId = _rpcId();
    final envelope = <String, Object?>{
      'type': 'client-request',
      'rpcId': rpcId,
      'method': method,
      'payload': <String, Object?>{'args': args},
    };
    String? failure;
    try {
      final response = await _session.fetchJson(
        '/api/$method',
        method: 'POST',
        body: envelope,
        timeout: const Duration(seconds: 20),
      );
      if (!response.ok) {
        failure = response.error ?? 'HTTP ${response.status}';
        throw AccountProtocolError('$method 失败：$failure');
      }
      final decoded = response.json;
      if (decoded == null) throw AccountProtocolError('$method 回应不是 JSON：${response.body}');
      final type = _asString(decoded['type']);
      if (type != null && type != 'server-response') {
        throw AccountProtocolError('$method 回应类型不对：$type');
      }
      final echoed = _asString(decoded['rpcId']);
      if (echoed != null && echoed != rpcId) {
        throw AccountProtocolError('$method 的 rpcId 对不上');
      }
      final result = _asMap(decoded['result']);
      if (result == null) throw AccountProtocolError('$method 没有 result');
      if (result['ok'] != true) {
        final error = _asMap(result['error']);
        failure = _asString(error?['message']) ?? _asString(error?['code']) ?? '未知业务错误';
        throw AccountProtocolError('$method 被拒绝：$failure');
      }
      return result['value'];
    } finally {
      onTrace?.call(method, DateTime.now().difference(started), failure == null, failure);
    }
  }

  AccountView _view(Object? value) => AccountView.fromJson(value);

  Future<AccountView> getState() async => _view(await call('account/getState'));

  Future<AccountView> startSignIn({LoginSource source = LoginSource.web}) async => _view(
    await call('account/startSignIn', <String, Object?>{
      'client': client,
      'callbackOrigin': callbackOrigin,
      'loginSource': source.wire,
    }),
  );

  Future<AccountView> cancelSignIn(String attemptId) async =>
      _view(await call('account/cancelSignIn', <String, Object?>{'attemptId': attemptId}));

  Future<AccountView> signOut() async => _view(await call('account/signOut', <String, Object?>{'client': client}));

  Future<AccountProfile?> getProfile() async {
    final value = _asMap(await call('account/getProfile', <String, Object?>{'client': client}));
    if (value == null) return null;
    if (value['status'] != 'ready') throw const AccountQueryFailed('profile');
    return AccountProfile.fromJson(value['value']);
  }

  Future<AccountBalance?> getBalance() async {
    final value = _asMap(await call('account/getBalance', <String, Object?>{'client': client}));
    if (value == null) return null;
    if (value['status'] != 'ready') throw const AccountQueryFailed('balance');
    List<AccountWallet> wallets(Object? list) =>
        _asListOrEmpty(list).map(AccountWallet.fromJson).whereType<AccountWallet>().toList(growable: false);
    return AccountBalance(recharge: wallets(value['value']), bonus: wallets(value['bonusWallets']));
  }

  Future<bool> hasRunningAccountTasks() async => await call('account/hasRunningAccountTasks') == true;
}

// ── JSON 小工具 ──────────────────────────────────────────────────────────────

Map<String, Object?>? _asMap(Object? value) => value is Map ? value.cast<String, Object?>() : null;
Map<String, Object?> _asMapOrEmpty(Object? value) => _asMap(value) ?? const <String, Object?>{};
List<Object?> _asListOrEmpty(Object? value) => value is List ? value.cast<Object?>() : const <Object?>[];
String? _asString(Object? value) => value is String ? value : null;

// ── 展示用 ───────────────────────────────────────────────────────────────────

/// Platform Web 的金额格式：两位小数、千分位；正数向下截到分，正数不足一分
/// 显示 `<0.01`；负数四舍五入且最小 0.01。全程按十进制字符串算，`0E-16` 与
/// 18 位小数都不经过 double。
String formatWalletAmount(String raw) {
  final parsed = _Decimal.tryParse(raw);
  if (parsed == null) return raw;
  if (parsed.isZero) return '0.00';
  if (!parsed.negative) {
    final cents = parsed.centsTruncated();
    if (cents == BigInt.zero) return '<0.01';
    return _groupCents(cents);
  }
  var cents = parsed.centsRounded();
  if (cents == BigInt.zero) cents = BigInt.one;
  return '-${_groupCents(cents)}';
}

String currencySymbol(String currency) => switch (currency) {
  'CNY' => '¥',
  'USD' => r'$',
  _ => '$currency ',
};

/// 同币种求和，返回十进制字符串；一个都不匹配时 null。
String? sumWallets(List<AccountWallet> wallets, String currency) {
  _Decimal? total;
  for (final w in wallets) {
    if (w.currency != currency) continue;
    final d = _Decimal.tryParse(w.balance);
    if (d == null) continue;
    total = total == null ? d : total + d;
  }
  return total?.toPlainString();
}

/// 一个钱包列表按币种各一行；空列表读作 0.00 元。
List<String> walletLines(List<AccountWallet> wallets) {
  final currencies = <String>{for (final w in wallets) w.currency}.toList();
  if (currencies.isEmpty) return const <String>['¥0.00'];
  return <String>[
    for (final c in currencies) '${currencySymbol(c)}${formatWalletAmount(sumWallets(wallets, c) ?? '0')}',
  ];
}

String _groupCents(BigInt cents) {
  final whole = (cents ~/ BigInt.from(100)).toString();
  final frac = (cents % BigInt.from(100)).toString().padLeft(2, '0');
  final grouped = StringBuffer();
  for (var i = 0; i < whole.length; i++) {
    if (i > 0 && (whole.length - i) % 3 == 0) grouped.write(',');
    grouped.write(whole[i]);
  }
  return '$grouped.$frac';
}

/// 精确十进制：无符号数值 × 10^-scale。
class _Decimal {
  const _Decimal(this.negative, this.digits, this.scale);

  final bool negative;
  final BigInt digits;
  final int scale;

  static final _grammar = RegExp(r'^(-?)(\d*)(?:\.(\d*))?(?:[eE]([+-]?\d+))?$');

  static _Decimal? tryParse(String raw) {
    final m = _grammar.firstMatch(raw.trim());
    if (m == null) return null;
    final intPart = m.group(2) ?? '';
    final fracPart = m.group(3) ?? '';
    if (intPart.isEmpty && fracPart.isEmpty) return null;
    final exp = int.tryParse(m.group(4) ?? '0') ?? 0;
    var digits = BigInt.parse('${intPart.isEmpty ? '0' : intPart}$fracPart');
    var scale = fracPart.length - exp;
    if (scale < 0) {
      digits *= BigInt.from(10).pow(-scale);
      scale = 0;
    }
    return _Decimal(m.group(1) == '-' && digits != BigInt.zero, digits, scale);
  }

  bool get isZero => digits == BigInt.zero;

  BigInt get _pow => BigInt.from(10).pow(scale);

  BigInt centsTruncated() =>
      scale <= 2 ? digits * BigInt.from(10).pow(2 - scale) : digits ~/ BigInt.from(10).pow(scale - 2);

  BigInt centsRounded() {
    if (scale <= 2) return digits * BigInt.from(10).pow(2 - scale);
    final div = BigInt.from(10).pow(scale - 2);
    final q = digits ~/ div;
    return (digits % div) * BigInt.two >= div ? q + BigInt.one : q;
  }

  _Decimal operator +(_Decimal other) {
    final s = scale > other.scale ? scale : other.scale;
    BigInt signed(_Decimal d) =>
        (d.negative ? -d.digits : d.digits) * BigInt.from(10).pow(s - d.scale);
    final sum = signed(this) + signed(other);
    return _Decimal(sum.isNegative, sum.abs(), s);
  }

  String toPlainString() {
    if (scale == 0) return '${negative ? '-' : ''}$digits';
    final whole = digits ~/ _pow;
    final frac = (digits % _pow).toString().padLeft(scale, '0');
    return '${negative ? '-' : ''}$whole.$frac';
  }
}

/// 展示用的短打码：`sk-…a3f9`。照 dsh-go `api_key_page.dart` 的同名函数。
String maskApiKey(String key) {
  final k = key.trim();
  if (k.isEmpty) return '';
  if (k.length <= 8) return '••••';
  final head = k.startsWith('sk-') ? 'sk-' : k.substring(0, 2);
  return '$head…${k.substring(k.length - 4)}';
}

/// 去掉复制粘贴带进来的空白：key 里不会有空格。
String normalizeApiKey(String raw) => raw.replaceAll(RegExp(r'\s'), '');

/// JSON 文本形式的视图（诊断日志用，不含任何凭据）。
String describeView(AccountView view) => jsonEncode(<String, Object?>{
  'status': view.status.name,
  'phase': view.attempt?.phase.name,
  'hasAuthorizeUrl': view.attempt?.authorizeUrl != null,
  'links': view.links == null ? null : <String, Object?>{'usage': view.links!.usageUrl, 'topUp': view.links!.topUpUrl},
});
