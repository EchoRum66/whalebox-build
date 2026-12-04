/// 远程链路的文案表（鲸盒自己的中文）。
///
/// 这些 key 是从 dsh-go 的 `app/lib/l10n` 里按调用点逐个对齐来的：搬过来的
/// remote/ssh 代码只认 `appL10n.<key>`，值由鲸盒自己写。少一条就会在编译期
/// 直接报错，所以这张表是「搬运是否完整」的显式清单。
class AppL10n {
  const AppL10n();

  // ── 通用 ──────────────────────────────────────────────
  String get commonNotConnected => '未连接';
  String get commonConnectionFailed => '连接失败';
  String get commonSignIn => '登录';
  String get harmonyCredentialsUnreadableHint => '系统密钥库读不出凭据，请重新填一次';

  // ── 步骤 / 路径 ───────────────────────────────────────
  String get remoteStepConnect => '建立连接';
  String get remoteStepVerifyHostKey => '核对主机指纹';
  String get remoteStepStartDsh => '启动 dsh';
  String get remoteStepTunnel => '打通隧道';
  String get remoteCheckingDsh => '检查远端 dsh';
  String get remoteConnecting => '连接中';
  String get remoteConnected => '已连接';
  String get remoteReconnecting => '正在重连';
  String remoteReconnectAttempt(int attempt) => '正在重连（第 $attempt 次）';
  String get remoteConnectionStopped => '连接已停止';
  String get remoteUnavailable => '远程不可用';
  String get remoteOffline => '离线';
  String get remoteOnline => '在线';

  String get remotePathLan => 'LAN 局域网';
  String get remotePathP2p => 'P2P 直连';
  String get remotePathDirect => '直连';
  String get remotePathTurn => 'TURN 中继';
  String get remotePathRelay => 'Relay 中继';

  // ── 托管启动（remote_bootstrap）────────────────────────
  String get remoteBootstrapStarting => '正在远端拉起 dsh web';
  String remoteBootstrapReusePort(int port) => '复用远端已在跑的 dsh（端口 $port）';
  String get remoteDshStarted => '远端 dsh 已启动';
  String get remoteDshReused => '复用远端已有的 dsh';
  String get remoteDshAttached => '已接入远端 dsh';
  String get remoteStartCommandExample => '例如：dsh web --port 3080';

  // ── 错误 ──────────────────────────────────────────────
  String remoteErrorDetail(String message, String detail) => '$message\n$detail';
  String remoteRetryCount(int count) => '已重试 $count 次';
  String remoteExitCode(int code) => '退出码 $code';
  String get remoteHostFallback => '远程主机';
  String remoteQuotedHostName(String name) => '「$name」';

  String get remoteErrInvalidServer => '服务器地址不对';
  String get remoteErrHostNotFound => '账号里没有这台主机';
  String get remoteErrHostNotInAccount => '这台主机不在当前账号下，重新扫码配对';
  String get remoteErrHostNotOwned => '这台主机不属于当前账号';
  String get remoteErrHostOffline => '主机离线';
  String remoteErrHostRemoved(String name) => '主机「$name」已被移除';
  String get remoteErrHostUnreachable => '连不到主机';
  String get remoteErrHostRejected => '主机拒绝了这次连接';
  String get remoteErrConnectionReplaced => '连接被另一台设备接管';
  String get remoteErrTooManyRequests => '请求太频繁，稍后再试';
  String get remoteErrUpdateNeeded => '需要升级鲸盒';
  String get remoteErrVersionIncompatible => '版本不兼容';
  String get remoteErrHistoryModeChanged => '历史模式变了，重连一次';
  String get remoteErrSharedInstance => '这台主机被共享实例占用';

  String get remoteErrEmailPassword => '邮箱或密码不对';
  String get remoteErrUsernamePassword => '用户名或密码不对';
  String get remoteErrSignInTimeout => '登录超时';
  String get remoteSignInCancelled => '已取消登录';
  String get remoteErrRelaySignInExpired => '登录已过期，重新登录';
  String get remoteErrDshSignIn => 'dsh 登录失败';
  String get remoteErrDshSignInExpired => 'dsh 登录已过期';
  String get remoteErrBrowserSignInUnsupported => '这台主机不支持网页登录';
  String get remoteErrAttachSettings => '读取 dsh 设置失败';
  String get remoteErrNoFingerprint => '拿不到主机指纹';
  String get remoteErrIdentityKeyChanged => '设备身份变了';
  String get remoteErrIdentityUnconfirmed => '还没确认设备身份';
  String get remoteErrFingerprintChanged => '主机指纹变了，已停止连接';
  String get remoteErrFingerprintUnconfirmed => '主机指纹还没确认';
  String get remoteErrFingerprintUntrusted => '主机指纹不可信';
  String get remoteErrReadFingerprint => '读取主机指纹失败';
  String remoteHostKeyMismatchDetail(String expected, String actual, String type) =>
      '主机指纹不一致\n期望 $expected\n实际 $actual（$type）';
  String get remoteHostTrustCancelled => '你取消了主机信任';

  String get remoteErrNoShell => '远端没有可用 shell';
  String remoteErrCommandNotFound(String command) => '远端找不到命令：$command';
  String get remoteErrDshMissing => '远端没装 dsh（npm i -g @deepseek-ai/dsh）';
  String get remoteErrCommandTimeout => '命令超时';
  String get remoteErrDshStart => 'dsh 启动失败';
  String get remoteErrDshExited => 'dsh 进程退出了';
  String get remoteErrDshStopped => 'dsh 已停止';
  String get remoteErrDshStartTimeout => '等 dsh 打印地址超时';
  String get remoteErrDshTokenRejected => 'dsh 不认这个 token';
  String get remoteErrDshPort => 'dsh 端口不可用';
  String get remoteErrDshTunnel => 'dsh 隧道建不起来';

  String get remoteErrSshConnection => 'SSH 连接失败';
  String get remoteErrSshDisconnected => 'SSH 断开了';
  String get remoteErrSshHandshakeTimeout => 'SSH 握手超时';
  String get remoteErrSshInterrupted => 'SSH 被中断';
  String get remoteErrSshNetworkChanged => '网络变了，SSH 重连中';
  String get remoteErrSshUnresponsive => 'SSH 没有响应';
  String remoteErrSshHostNotFound(String host) => '找不到 SSH 主机 $host';
  String remoteErrSshAddressUnresponsive(String where) => 'SSH 地址无响应：$where';
  String remoteErrAddressRejected(String where) => '地址被拒绝：$where';
  String remoteErrAddressUnresponsive(String host, int port) => '$host:$port 无响应';

  String get remoteErrPrivateKeyMissing => '还没选私钥';
  String get remoteErrPrivateKeyRejected => '私钥被拒绝';
  String get remoteErrKeyUnreadable => '私钥读不出来';
  String get remoteErrKeyNeedsPassword => '私钥有口令';
  String get remoteErrKeyPassword => '私钥口令不对';
  String get remoteErrPasswordMissing => '还没填密码';
  String get remoteErrRemoteConnection => '远程连接出错';

  String remotePrivateKeyFormats(String error) => '私钥格式不支持（$error）';
  String remoteAuthorizedKeysHelp(String user, String error) =>
      '把公钥加到远端 ~$user/.ssh/authorized_keys（$error）';

  // ── 配对 ──────────────────────────────────────────────
  String get remotePairErrInvalidCode => '配对码无效';
  String get remotePairErrOtherServer => '配对码来自另一个服务器';
  String get remotePairErrUnsupported => '这台主机不支持扫码配对';
  String get remotePairErrExpired => '配对码已过期';
  String get remotePairErrCancelled => '已取消配对';
  String get remotePairErrFailed => '配对失败';
  String get remotePairErrNetwork => '配对时网络出错';
  String get remotePairErrIdentity => '设备身份校验失败';
  String get remotePairErrPinSave => '保存主机指纹失败';
  String get remotePairErrCodeRejected => '配对码被拒绝';
  String get remotePairErrHostLimit => '主机数量已达上限';
  String get remotePairErrAccountConflict => '这个账号已绑定别的主机';
}

/// 全局单例（dsh-go 里是 InheritedWidget，这里够用）。
const AppL10n appL10n = AppL10n();
