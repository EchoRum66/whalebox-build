/// DeepSeek 账号的界面状态。
///
/// 照搬 dsh-go `app/lib/state/account_state.dart` 的**状态机**（phase、stage、
/// failure、browserHint、登录中/成功后刷新），把它的「引擎运行时」换成鲸盒的
/// 实际情况：本机引擎是外部 `dsh web`，App 只知道 WebView 有没有连上、有没有
/// 401，没有可启动的 runtime。
///
/// 为什么是轮询而不是 `account/watch`：见 `account_api.dart` 的说明。
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/app_info.dart';
import '../core/whale_prefs.dart';
import '../web/web_session_provider.dart';
import 'account_api.dart';

/// 账号页现在能说什么。
enum AccountPhase {
  /// 还没问到引擎（WebView 未就绪 / 401）：哪一种都不下结论。
  unknown,
  signedOut,
  signingIn,
  signedIn,

  /// Host 不支持账号服务（老引擎）：只留 API Key 那条路。
  unsupported,
}

/// 登录进行到哪一步（只在 [AccountPhase.signingIn] 有意义）。
enum SignInStage { preparing, waitingBrowser, finishing }

/// 登录失败的种类，翻成人话在 [SignInFailure]。
enum SignInFailureKind { engineDown, engineUnauthenticated, unsupported, noResponse, network, protocol, expired, storage, unknown }

class SignInFailure {
  const SignInFailure(this.kind, {this.detail});

  final SignInFailureKind kind;

  /// 原始错误文本（诊断用，界面只在正文里带一句）。
  final String? detail;

  String get title => switch (kind) {
    SignInFailureKind.engineDown => '连不上引擎',
    SignInFailureKind.engineUnauthenticated => '引擎需要先认证',
    SignInFailureKind.unsupported => '这个引擎不支持账号登录',
    SignInFailureKind.noResponse => '没有拿到回应',
    SignInFailureKind.network => '网络请求失败',
    SignInFailureKind.protocol => '引擎的回应看不懂',
    SignInFailureKind.expired => '这次登录超时了',
    SignInFailureKind.storage => '登录态没能保存',
    SignInFailureKind.unknown => '登录没成功',
  };

  String get message => switch (kind) {
    SignInFailureKind.engineDown =>
      'dsh web 没在 ${detail ?? '本机端口'} 上响应。先把引擎跑起来，再去「主机」里确认地址。',
    SignInFailureKind.engineUnauthenticated =>
      '引擎在，但这次请求被挡在登录外面（HTTP 401）。先在「主机 › 填入口地址」里填一条带 token 的地址。',
    SignInFailureKind.unsupported => '引擎版本较老，没有 account/* 这组接口。这一版先用 API Key。',
    SignInFailureKind.noResponse => '发出去没有回来（离线、DNS 或超时）。检查网络再试一次。',
    SignInFailureKind.network => '引擎回了 HTTP 错误。${detail ?? ''}'.trim(),
    SignInFailureKind.protocol => '回应不是预期的形状，可能是引擎版本不匹配。${detail ?? ''}'.trim(),
    SignInFailureKind.expired => '授权页开着太久，这次尝试已经过期。再点一次登录就行。',
    SignInFailureKind.storage => '授权成功了，但凭据没写进引擎的凭据库。查一下引擎日志。',
    SignInFailureKind.unknown => '没成功，原因不明。${detail ?? ''}'.trim(),
  };
}

/// 浏览器那一步的提示（只在等浏览器时有意义）。
enum BrowserHint {
  none,

  /// 打开过授权页，人已经回来了，但还没看到结果。
  returned,

  /// 授权页没打开（没有可用的浏览器/WebView）。
  notOpened,
}

/// 引擎侧当前能看到的东西。
@immutable
class AccountState {
  const AccountState({
    this.phase = AccountPhase.unknown,
    this.connected = false,
    this.profile,
    this.profileFailed = false,
    this.links,
    this.stage,
    this.authorizeUrl,
    this.attemptId,
    this.failure,
    this.browserHint = BrowserHint.none,
  });

  final AccountPhase phase;

  /// 引擎在这条链路上可用（WebView 就绪且没被 401 挡住）。
  final bool connected;

  final AccountProfile? profile;

  /// 问过 profile 但 Platform 没答（授权还在）。
  final bool profileFailed;

  final AccountLinks? links;
  final SignInStage? stage;
  final String? authorizeUrl;
  final String? attemptId;
  final SignInFailure? failure;
  final BrowserHint browserHint;

  bool get signedIn => phase == AccountPhase.signedIn;
  bool get signingIn => phase == AccountPhase.signingIn;

  AccountState copyWith({
    AccountPhase? phase,
    bool? connected,
    AccountProfile? profile,
    bool? profileFailed,
    AccountLinks? links,
    SignInStage? stage,
    String? authorizeUrl,
    String? attemptId,
    SignInFailure? failure,
    bool clearFailure = false,
    BrowserHint? browserHint,
  }) => AccountState(
    phase: phase ?? this.phase,
    connected: connected ?? this.connected,
    profile: profile ?? this.profile,
    profileFailed: profileFailed ?? this.profileFailed,
    links: links ?? this.links,
    stage: stage ?? this.stage,
    authorizeUrl: authorizeUrl ?? this.authorizeUrl,
    attemptId: attemptId ?? this.attemptId,
    failure: clearFailure ? null : (failure ?? this.failure),
    browserHint: browserHint ?? this.browserHint,
  );
}

/// 一次登录的终态。
enum SignInResult { success, cancelled, failed }

/// 账号 RPC 的入口：把 WebSession 与客户端版本包成 [AccountRpc]。
///
/// `callbackOrigin` 必须是手机能到达的 loopback HTTP origin —— 鲸盒的引擎地址
/// 本来就是 `http://127.0.0.1:<port>`，正好满足 Host 的唯一接受形状。
final accountRpcProvider = Provider<AccountRpc?>((ref) {
  final session = ref.watch(webSessionProvider);
  final prefs = ref.watch(whalePrefsProvider);
  if (prefs == null) return null;
  final origin = prefs.origin;
  return AccountRpc(
    session: session,
    callbackOrigin: origin,
    clientVersion: kWhaleBoxVersion,
    onTrace: (method, cost, ok, error) {
      debugPrint('Account: $method ${ok ? 'ok' : 'fail'} ${cost.inMilliseconds}ms${error == null ? '' : ' ($error)'}');
    },
  );
});

/// 登录轮询的间隔与上限（照 dsh-go 的尝试有效期给 3 分钟）。
const Duration _pollEvery = Duration(milliseconds: 1500);
const Duration _signInDeadline = Duration(minutes: 3);

class AccountController extends Notifier<AccountState> {
  Timer? _poller;
  bool _polling = false;
  Completer<SignInResult>? _waiting;

  @override
  AccountState build() {
    ref.onDispose(() {
      _poller?.cancel();
      final waiting = _waiting;
      _waiting = null;
      if (waiting != null && !waiting.isCompleted) waiting.complete(SignInResult.cancelled);
    });
    // 引擎一就绪就问一次：不轮询，只在页面可见/首次挂载时读。
    final session = ref.watch(webSessionProvider);
    final reachable = session.pageReady && !session.failed && !session.authRequired;
    if (reachable) {
      unawaited(Future<void>.microtask(() => refreshState()));
    } else {
      final failure = session.authRequired
          ? const SignInFailure(SignInFailureKind.engineUnauthenticated)
          : (session.failed ? SignInFailure(SignInFailureKind.engineDown) : null);
      Future<void>.microtask(() {
        state = state.copyWith(
          connected: false,
          phase: state.phase == AccountPhase.unknown ? AccountPhase.unknown : state.phase,
          failure: failure,
          clearFailure: failure == null,
        );
      });
    }
    return const AccountState();
  }

  AccountRpc? get _api => ref.read(accountRpcProvider);

  /// 读一次状态。401 与「没连上」都翻译成失败原因，不当成「未登录」。
  Future<void> refreshState() async {
    final api = _api;
    if (api == null) return;
    try {
      final view = await api.getState();
      state = state.copyWith(
        connected: true,
        phase: view.signedIn ? AccountPhase.signedIn : AccountPhase.signedOut,
        links: view.links,
        clearFailure: true,
        browserHint: BrowserHint.none,
      );
      if (view.signedIn) unawaited(refreshProfile());
      return;
    } on AccountProtocolError catch (error) {
      final kind = _classify(error);
      state = state.copyWith(
        phase: kind == SignInFailureKind.unsupported ? AccountPhase.unsupported : AccountPhase.unknown,
        connected: kind == SignInFailureKind.unsupported,
        failure: SignInFailure(kind, detail: error.message),
      );
    } catch (error) {
      state = state.copyWith(failure: SignInFailure(SignInFailureKind.unknown, detail: '$error'));
    }
  }

  Future<void> refreshProfile() async {
    final api = _api;
    if (api == null) return;
    try {
      final profile = await api.getProfile();
      if (profile == null) {
        state = state.copyWith(phase: AccountPhase.signedOut);
        return;
      }
      state = state.copyWith(profile: profile, profileFailed: false);
    } on AccountQueryFailed {
      state = state.copyWith(profileFailed: true);
    } catch (error) {
      debugPrint('Account: profile 读取失败 $error');
      state = state.copyWith(profileFailed: true);
    }
  }

  /// 余额：读不到就抛，由界面画「—」，不画 0。
  Future<AccountBalance?> balance() async => _api?.getBalance();

  /// 发起一次登录。返回终态，界面据此决定要不要提示。
  ///
  /// [openAuthorizeUrl] 由界面提供（App 内 WebView 白名单页）；它返回 false
  /// 表示授权页没打开，这时 [AccountState.browserHint] 变成 `notOpened`，
  /// 界面给「复制链接」的出口。
  Future<SignInResult> signIn({required Future<bool> Function(String url) openAuthorizeUrl}) async {
    if (_waiting != null) return SignInResult.cancelled;
    final api = _api;
    if (api == null) {
      state = state.copyWith(failure: const SignInFailure(SignInFailureKind.engineDown));
      return SignInResult.failed;
    }
    state = state.copyWith(
      phase: AccountPhase.signingIn,
      stage: SignInStage.preparing,
      clearFailure: true,
      browserHint: BrowserHint.none,
    );
    final waiting = Completer<SignInResult>();
    _waiting = waiting;
    try {
      final view = await api.startSignIn();
      final attempt = view.attempt;
      if (view.signedIn) {
        state = state.copyWith(phase: AccountPhase.signedIn, links: view.links, stage: null);
        await refreshProfile();
        return _settle(SignInResult.success);
      }
      if (attempt == null) {
        state = state.copyWith(
          phase: AccountPhase.signedOut,
          stage: null,
          failure: const SignInFailure(SignInFailureKind.protocol, detail: 'startSignIn 没有返回 attempt'),
        );
        return _settle(SignInResult.failed);
      }
      state = state.copyWith(attemptId: attempt.id, authorizeUrl: attempt.authorizeUrl);
      if (attempt.phase.isActive && attempt.authorizeUrl != null) {
        state = state.copyWith(stage: SignInStage.waitingBrowser);
        final opened = await openAuthorizeUrl(attempt.authorizeUrl!);
        if (!opened) state = state.copyWith(browserHint: BrowserHint.notOpened);
        _startPolling(attempt.id);
        return await waiting.future;
      }
      // 已经在换 token 或提交凭据：直接看结果。
      state = state.copyWith(stage: SignInStage.finishing);
      _startPolling(attempt.id);
      return await waiting.future;
    } on AccountProtocolError catch (error) {
      final kind = _classify(error);
      state = state.copyWith(
        phase: kind == SignInFailureKind.unsupported ? AccountPhase.unsupported : AccountPhase.signedOut,
        stage: null,
        failure: SignInFailure(kind, detail: error.message),
      );
      return _settle(SignInResult.failed);
    } catch (error) {
      state = state.copyWith(
        phase: AccountPhase.signedOut,
        stage: null,
        failure: SignInFailure(SignInFailureKind.unknown, detail: '$error'),
      );
      return _settle(SignInResult.failed);
    }
  }

  SignInResult _settle(SignInResult result) {
    final waiting = _waiting;
    _waiting = null;
    _poller?.cancel();
    _poller = null;
    _polling = false;
    if (waiting != null && !waiting.isCompleted) waiting.complete(result);
    return result;
  }

  /// 人在浏览器里点完回来了：不立刻信「回来了」，但把提示换掉，并马上问一次。
  void noteBrowserReturned() {
    if (!state.signingIn) return;
    if (state.browserHint == BrowserHint.notOpened) return;
    state = state.copyWith(browserHint: BrowserHint.returned);
    unawaited(_pollOnce());
  }

  void _startPolling(String attemptId) {
    _poller?.cancel();
    final deadline = DateTime.now().add(_signInDeadline);
    _poller = Timer.periodic(_pollEvery, (_) {
      if (DateTime.now().isAfter(deadline)) {
        unawaited(cancel());
        return;
      }
      unawaited(_pollOnce());
    });
  }

  Future<void> _pollOnce() async {
    if (_polling) return;
    final api = _api;
    if (api == null) return;
    _polling = true;
    try {
      final view = await api.getState();
      if (!state.signingIn) return;
      final attempt = view.attempt;
      if (view.signedIn) {
        state = state.copyWith(phase: AccountPhase.signedIn, links: view.links, stage: null, clearFailure: true);
        await refreshProfile();
        _settle(SignInResult.success);
        return;
      }
      switch (attempt?.phase) {
        case SignInPhase.exchanging || SignInPhase.committing:
          state = state.copyWith(stage: SignInStage.finishing);
        case SignInPhase.succeeded:
          state = state.copyWith(
            phase: AccountPhase.signedIn,
            links: view.links,
            stage: null,
            clearFailure: true,
          );
          await refreshProfile();
          _settle(SignInResult.success);
        case SignInPhase.cancelled:
          state = state.copyWith(phase: AccountPhase.signedOut, stage: null);
          _settle(SignInResult.cancelled);
        case SignInPhase.expired:
          state = state.copyWith(
            phase: AccountPhase.signedOut,
            stage: null,
            failure: const SignInFailure(SignInFailureKind.expired),
          );
          _settle(SignInResult.failed);
        case SignInPhase.failed:
          state = state.copyWith(
            phase: AccountPhase.signedOut,
            stage: null,
            failure: SignInFailure(_kindOf(attempt?.errorCode), detail: attempt?.errorCode?.name),
          );
          _settle(SignInResult.failed);
        default:
          break;
      }
    } on AccountProtocolError catch (error) {
      state = state.copyWith(failure: SignInFailure(_classify(error), detail: error.message));
      _settle(SignInResult.failed);
    } catch (error) {
      debugPrint('Account: 轮询失败 $error');
    } finally {
      _polling = false;
    }
  }

  Future<void> cancel() async {
    final api = _api;
    final attemptId = state.attemptId;
    if (api != null && attemptId != null) {
      try {
        await api.cancelSignIn(attemptId);
      } catch (error) {
        debugPrint('Account: 取消失败 $error');
      }
    }
    state = state.copyWith(phase: AccountPhase.signedOut, stage: null, browserHint: BrowserHint.none);
    _settle(SignInResult.cancelled);
  }

  /// 退出：清掉引擎侧的授权（API Key 不动）。
  Future<void> signOut() async {
    final api = _api;
    if (api == null) return;
    final view = await api.signOut();
    state = state.copyWith(
      phase: view.signedIn ? AccountPhase.signedIn : AccountPhase.signedOut,
      links: view.links,
      clearFailure: true,
    );
    if (!view.signedIn) ref.invalidate(accountBalanceProvider);
  }

  /// 有在跑的账号任务时退出会取消它们：先问清楚再让人确认。
  Future<bool?> hasRunningAccountTasks() async {
    try {
      return await _api?.hasRunningAccountTasks();
    } catch (error) {
      debugPrint('Account: hasRunningAccountTasks 失败 $error');
      return null;
    }
  }

  void dismissFailure() => state = state.copyWith(clearFailure: true);

  void noteAppResumed() {
    if (state.signingIn) unawaited(_pollOnce());
  }

  static SignInFailureKind _kindOf(SignInErrorCode? code) => switch (code) {
    SignInErrorCode.noResponse => SignInFailureKind.noResponse,
    SignInErrorCode.network => SignInFailureKind.network,
    SignInErrorCode.protocol => SignInFailureKind.protocol,
    SignInErrorCode.expired => SignInFailureKind.expired,
    SignInErrorCode.storage => SignInFailureKind.storage,
    _ => SignInFailureKind.unknown,
  };

  /// 一次 RPC 失败翻成原因：404/`unknown method` 是「这个引擎没有这组接口」，
  /// 401 是「引擎需要先认证」，其余算协议/网络。
  static SignInFailureKind _classify(AccountProtocolError error) {
    final text = error.message;
    final lower = text.toLowerCase();
    if (lower.contains('404') || lower.contains('unknown method') || lower.contains('not found')) {
      return SignInFailureKind.unsupported;
    }
    if (lower.contains('401') || lower.contains('unauthor')) return SignInFailureKind.engineUnauthenticated;
    if (lower.contains('http')) return SignInFailureKind.network;
    return SignInFailureKind.protocol;
  }
}

final accountProvider = NotifierProvider<AccountController, AccountState>(AccountController.new);

/// 余额：读不到时抛，界面画「—」。
final accountBalanceProvider = FutureProvider.autoDispose<AccountBalance?>((ref) async {
  final state = ref.watch(accountProvider);
  if (!state.signedIn) return null;
  return ref.read(accountProvider.notifier).balance();
});
