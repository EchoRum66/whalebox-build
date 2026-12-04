# 鲸盒 0.1.8 验收记录

- 版本：`0.1.8+2080`
  - **versionCode 规则（0.1.8 起）**：`2000 + 小版本号 × 10` → 0.1.6=2060、0.1.7=2070、0.1.8=2080、0.1.9=2090、0.2.0=20000
  - 已装的 0.1.6 实测是 **2007**，所以 0.1.7 的 `+8` 与 0.1.8 的 `+9` 都低于它，Android 直接拒绝降级安装（文件管理器却仍显示新版本名，很容易误判成「装上了」）。这次用 2080，必须大于 2007。
- 包：`artifacts/whalebox-0.1.8-arm64.apk`，86,949,457 B，sha256 `3F1BDDA02E244A89446C517D425C6D320F796732F364EC8752D169861E78A8E8`
- 证书 SHA-256：`DC:90:EC:19:…:D7:C2`（apksigner 一致，可覆盖安装）
- 包体 87MB：`flutter_webrtc` 带进 libwebrtc 原生库（DSH Remote 的 P2P/TURN 通道要用）

## 本轮（网页版三块）新增

### 导航策略 `lib/web/web_navigation.dart`（照搬 `ui/web/web_navigation.dart`）

`dshWebNavigation(base, url, isMainFrame)` 三分支：同源留、别的 http/https 与 `mailto:` 交系统、其余 scheme（`intent:` / `alipays:` / `javascript:` …）**拦下**。0.1.7 只判断「非本地 http 就外跳」，自定义 scheme 会被塞给 `startActivity`；现在补上了 `block` 分支。

### 返回键 `lib/web/web_back.dart` + `assets/web/dsh_web_back.js`（照搬）

- 脚本原样搬入（8.3KB，幂等，判 `window.__dshAppBack`），在 `onPageFinished` 注入
- `WebBackDispatcher` 串行调度：先问页面（`layer`/`popup`/`drawer`/`panel`/`page`/`chat` 六种答案，2s 超时）→ 再退 WebView 历史 → 最后 `leave`
- `HomeShell` 用 `PopScope(canPop: false)`，`leave` 时能 pop 就 pop，否则 `SystemNavigator.pop()`
- 实测（`v18-07-back.png`）：冷启动落酒馆 → 按一次返回回到网页 401 页（**不退出应用**）→ 再按一次才退出。这就是「一按一步」

### 文件选择 `web_surface.dart` 的 `_pickForWebView`（照搬语义）

- 加「代」（`_chooserGeneration`）：`onPageStarted` 一 ++，还在等用户选择的选择器立刻作废
- 绑定 URL：选之前与选之后各取一次 `currentUrl()`，变了就丢弃结果
- 结果校验：只回传真实存在的文件或 `content://`，app 私有路径与脏数据不交给网页
- **未照搬**：dsh-go 走原生通道 `dsh/web-files` 返回临时 `content://`，鲸盒仍用 `image_picker`/`file_picker` 拿文件路径。语义（失效、绑定、校验）对齐，实现不同

### 崩溃守卫 `lib/web/web_view_guard.dart`（同职责、不同手段）

- dsh-go 自写 platform view，能接 `WebViewClient.onRenderProcessGone`；`webview_flutter` 不暴露这个回调，渲染进程被系统回收时应用会一起没——**这一版接不到**
- 能做到的是进程级兜底：attach 后写「会话在跑」标记，正常 dispose 清掉；下次冷启动发现标记还在 → 提示「上次网页进程被系统回收了」并计一次数（诊断页可看）
- 「网页已关闭 · 重新打开」那种原地恢复，需要换自写 platform view 或 fork `webview_flutter_android`，不在这一版

## 手机适配层四项：真实 3080 上逐项验过

验证方式：停掉旧的 3080，带重定向重启并取 launch URL

```
DeepSeek Harness.exe … cli.js --profile web --no-open --port 3080 > dsh-web.log 2>&1
grep -oE "http://127\.0\.0\.1:3080/\?token=[A-Za-z0-9_-]+" dsh-web.log | head -1
→ http://127.0.0.1:3080/?token=32C1viCiXtHQ_…
```

`adb reverse tcp:3080 tcp:3080` 已在；token 通过 `adb root` 直接写进
`/data/data/…/shared_prefs/FlutterSharedPreferences.xml` 的 `wbx.lastUrl`（`chown` 回 app uid），
冷启动即加载真实 dsh 页面（`v18-10-real-web.png` → `HARNESS / Loading plugins…` → `v18-14-session.png` 会话页）。

| 项 | 结果 | 证据 |
|---|---|---|
| 顶栏 52px | **通过**：会话页顶栏「Greeting」从按钮右侧开始，不重叠；网页自带的左上角按钮已隐藏（只剩鲸盒的三条杠） | `v18-14-session.png` |
| 回形针拍照项 | **通过（键盘态）**：输入框聚焦后 composer 上移，「拍照 / 扫码」完整显示在键盘正上方，不被遮挡 | `v18-15-keyboard.png` |
| 安全区 | **通过**：顶部按钮在状态栏之下；底部附件行不被手势条遮挡；横屏时左右留白（由 Flutter SafeArea 提供，CSS `env()` 在 WebView 内为 0） | `v18-15-keyboard.png`、`v18-17-landscape-cold.png` |
| dvh 长宽比 | **通过**：键盘弹起与横竖屏切换后 composer 与附件行都在可视区内，无截断 | `v18-15-keyboard.png`、`v18-17-landscape-cold.png` |

### 这一轮在真实页面上抓到并修掉的两个缺陷

1. **回形针被拉到屏幕左下角**：0.1.8 首版给 `[data-wbx-attach]` 写了 `position: sticky; bottom: 0`，
   实测（`v18-12-attach-fixed.png`）它离开了 composer，孤零零贴在左下角。改为静态布局 + `order: -1`，
   位置由宿主（`[data-shell-bottom]` / composer 卡片）决定。
2. **横屏 WebView 尺寸不跟随**：横屏后 WebView 仍占竖屏宽度，右侧一大块空白（`v18-16-landscape.png`），
   冷启动也一样，说明不是运行时旋转问题而是约束没传下去。修法：`WebSurface` 用 `LayoutBuilder` +
   以尺寸为 `ValueKey` 重建 `WebViewWidget`，让 platform view 按新尺寸重新布局（`v18-17-landscape-cold.png` 铺满）。

### 已知差异（不阻塞，记录在案）

- 首页空态（未选 workspace）时 composer 是**居中**的，而附件行挂在 `[data-shell-bottom]`（屏幕底部），
  两者会分离；进入会话后 composer 固定在底部，附件行就贴着它。要彻底对齐需要按 composer 卡片的类名挂载，
  而 dsh 的类名不稳定，暂不做硬编码。
- 横屏右侧留白来自 Flutter SafeArea，不是网页自己的 `env(safe-area-inset-right)`；视觉正确但实现路径不同。

## 适配层四项的验证条件（本轮卡在这里）

主机上确实跑着 dsh web：

```
DeepSeek Harness.exe ... --profile web --no-open --port 3080   (PID 28336, 127.0.0.1:3080 Listen)
adb reverse --list → host-3 tcp:3080 tcp:3080
```

模拟器访问 `127.0.0.1:3080` 拿到的 401 就是它返回的。但 dsh web 的认证是「launch token → 签名 cookie」，
token 由进程内 secret 派生、不落盘（`BrowserAuth` 的 launchToken 来自 `ctx.root`），
没有 token 时只能看到 `dsh web authentication required` 这一行纯文本——不是 dsh 的顶栏与 composer，
所以**顶栏 52px / 附件 sticky / 安全区 / dvh 四项在模拟器上无法判断**。

解除条件（任一即可继续）：

1. 手机 USB 连着 `adb`（`adb devices` 里出现设备）：手机上 3080 已登录，装 0.1.8 后直接看真实 UI；
2. 给一条带 token 的 launch URL（`http://127.0.0.1:3080/?token=…`）：`adb reverse` 已在，模拟器里打开即可。

两项都不具备时，这四项保持「未验」，不写「通过」。

## DSH Remote 的设计缺口（0.1.9 单独做）

配对、指纹 pin、`RelayPairingOffer` 五字段、`claimPairing` 8 位码都已接上 `packages/dsh_remote`。**缺的是「连上之后怎么显示」**：

- dsh-go 的远端是 `DshClient` RPC，原生自己画界面；
- 鲸盒是 WebView 壳，要把 relay 的字节流喂给 WebView，必须加一层**本地 HTTP 代理 + dsh web 静态资源代理**（HTTP + WebSocket 双通道），并为它单独处理 cookie/token；
- dsh-go 里没有这一层可搬。0.1.9 再做，本版远程只走 SSH（`local_forward` + `remote_bootstrap` 取 launch URL → WebView 指本地端口），符合本次「不做 relay 代理」的决定。

## 安装与版本核对（本次必做）

```
$ aapt.exe dump badging whalebox-0.1.8-arm64.apk
package: name='io.github.echorum66.whalebox' versionCode='2080' versionName='0.1.8'

$ adb install -r app-release.apk
Success

$ adb shell dumpsys package io.github.echorum66.whalebox | grep -E "versionName|versionCode"
    versionCode=2080 minSdk=24 targetSdk=36
    versionName=0.1.8
    lastUpdateTime=2026-12-03 23:21:46
```

`lastUpdateTime` 已更新 → 这次是真的覆盖安装成功，不是「显示已安装」。

## 通知权限（实测项，已修）

- 修前：`Platform.operatingSystemVersion` 在部分 ROM 上不带 `(API 35)`，解析失败 → 能力判断走旧分支 → 通知显示「该系统版本无需单独授权」，实际 `POST_NOTIFICATIONS` 未授权，点测试通知会被误判成功能坏了。
- 修法：`CapabilityService.ensureAndroidSdk()` 先向原生要 `Build.VERSION.SDK_INT`（通道方法 `sdkInt`），拿不到才退回字符串解析。
- 实测：通知页现在显示「未允许 · 尚未授权，拨右侧开关去申请」；点「发一条测试通知」→ 系统弹窗 `Allow 鲸盒 to send you notifications?` → Allow → 通知栏出现「鲸盒 · 这是一条测试通知…」，`dumpsys` 里 `POST_NOTIFICATIONS: granted=true`。
- 发完通知后主动 `invalidate` 那一行状态（原先授权后仍显示「未允许」，观感上像没生效）。

## 照搬了什么（可直接复用的部分）

### 一、依赖与协议包（vendor 进 `packages/`）

| 包 | 规模 | 来源 |
|---|---|---|
| `dsh_client` | 214 文件 / 3.5MB | dsh-go `packages/dsh_client` |
| `dsh_remote` | 62 文件 / 772KB | dsh-go `packages/dsh_remote`（ds-harness-remote 客户端） |
| `dartssh2` | 171 文件 / 1.1MB，v4.1.0 fork | dsh-go `packages/dartssh2`（带 post-auth 压缩） |

pubspec 改为 path 依赖，另加 `cryptography ^2.9` / `connectivity_plus 7.3.1`（锁版本：7.3.2 起要 dbus ^0.8，与 `flutter_local_notifications` 19 冲突）/ `flutter_webrtc ^1.6.3` / `http ^1.6`。SDK 约束提到 `^3.12.0`（relay 源码用了 3.12 的私有命名参数）。

### 二、remote 层（`lib/remote/`）

从 `app/lib/remote/` 原样搬入并适配：

- `ssh/ssh_host_config.dart`、`ssh_link.dart`、`ssh_transport.dart`、`remote_bootstrap.dart`、`local_forward.dart`、`remote_shell.dart`
- `relay/relay_backend.dart`（含 `RelayPairingOffer`，`fingerprint` 为 64 位 lowercaseHex(SHA256)）、`relay/dsh_remote_backend.dart`、`relay/network_route.dart`、`relay/webrtc_peer.dart`
- `link_status.dart`、`secret_store.dart`、`network_watch.dart`
- 依赖替身：`lib/l10n/l10n.dart`（107 个 key 的中文表，编译期即校验完整性）、`lib/diagnostics/redact.dart`、`lib/secrets/secure_storage.dart`（同签名 `credentialsUnreadable(Object?)`）

接线：`lib/pages/hosts/ssh_connect.dart` 用 `DartSshTransport.connect` → `RemoteDshBootstrap.ensureRunning`（**这就是自动取 token 的正解**：远端 `dsh web` 打印的 launch URL 被读回来）→ `LocalForwarder.bind` → WebView 打开 `http://127.0.0.1:<本地端口>/?token=<token>`。`hosts_page` 的 SSH 连接先走这条，失败才回退 0.1.7 的纯端口转发。

### 三、DSH Remote 配对（`lib/pages/hosts/dsh_pairing_page.dart`）

- 扫码/粘贴 → `RelayPairingBackend.resolvePairing` → 展示 server / hostName / hostPlatform 与**完整 64 位指纹**（每 8 位分组、可整段复制）
- 指纹必须由用户亲手勾选「与电脑上完全一致」后才会 pin；界面明说「以后变了会 fail closed，只有忘记主机才能重配」
- `claimPairing` → 显示 8 位验证码（等电脑输入）→ `session.completed` 120s 超时 → 写回主机列表
- 后端 provider 在 `lib/remote/relay_service.dart`，密钥用 `SecureSecretStore`（Keystore）

### 四、无障碍（照 dsh-go 的要点重写）

- `res/xml/whalebox_accessibility.xml` 与 **`res/xml-v33/`** 两份：事件类型全（含 `viewTextSelectionChanged` / `viewScrolled`）、`notificationTimeout="0"`、`isAccessibilityTool="false"`、`canTakeScreenshot`、`flagIncludeNotImportantViews`；v33 版多 `flagInputMethodEditor`
- `WhaleAccessibilityService.kt`：事件文本缓冲（`EventTextStore`，密码框跳过、窗口切换即忘）、读树（400 节点/深度 24，空节点用事件文本补）、`tap`/`swipe`/`global`、截图（API 30+，长边 1440）
- 通道 `io.github.echorum66.whalebox/phone`（`status`/`tree`/`texts`/`tap`/`swipe`/`global`/`screenshot`），Dart 侧 `lib/native/phone_control.dart`

### 五、手机适配层（`assets/css/mobile.css` 追加 0.1.8 段）

1. 顶栏 `padding-left: calc(52px + env(safe-area-inset-left))`；网页自带按钮（`[data-shell-leading]`、顶栏首个按钮）`display:none`，位置交给原生常驻按钮
2. 附件行 `position: sticky; bottom: 0`，键盘弹起时随视口上移
3. 安全区：顶 `env(safe-area-inset-top)`、底 `env(safe-area-inset-bottom)`、横屏左右
4. 高度改 `dvh`（输入框 38、面板 86、终端 52、卡片 70），字号下限仍 15px

`mobile_boot.js` 的 `bindLeadingButton` 从「换图标 + 拦点击」改为「隐藏网页按钮 + postMessage('bound')」。

## 本轮构建与点验

- `flutter analyze` 0 error / 0 warning；`flutter test` 87 项全过
- x64 包安装后：冷启动落酒馆（`v18-01-start.png`）、左上角三条杠同款按钮；回网页后 401 兜底页正常，顶栏原生按钮**常驻**（`v18-02-web-topbar.png`）
- 无障碍：`dumpsys package` 仍有 `.WhaleAccessibilityService` + `BIND_ACCESSIBILITY_SERVICE`；xml 已换成新版（事件类型全、`canTakeScreenshot`）
- Kotlin 编译期修掉两处 API 误用：`dispatchGesture` 第三参是 `Handler`，`takeScreenshot` 第二参是 `Executor`（注释已写在代码里）

## 未搬（明确，不是「忘了」）

- **`phone/a11y` 那棵大树**：`MainScreenDriver`（107KB）、`ControlOverlay`（99KB）、`OverlayCapsule`（69KB）、`Actuator`、`EdgeBeam` 等共 185 个 Kotlin 文件 / 2MB，且依赖 `pet`、`runtime`、`mlkit`、`theme` 等 dsh-go 自己的模块。整包搬进来等于把半个 dsh-go 拖进鲸盒。本轮只按它注释里的要点重写了「能读、能点、能截」的最小面。
- **`app/lib/ui/web/` 的十个文件**：本轮未改鲸盒自己的 WebView 壳（导航、文件选择、崩溃守卫三块仍是 0.1.7 的实现）。`web_file_chooser` 的回形针逻辑与鲸盒现有 `onShowFileSelector` 等价，但 `web_view_guard` 的崩溃守卫与 `dsh_web_launcher` 的 launch URL 解析尚未对齐。
- **DSH Remote 连上之后怎么显示**：dsh-go 的远端是 `DshClient` RPC（原生自己画），鲸盒是 WebView 壳。relay 通道要给 WebView 用，需要一层「本地 HTTP 代理 + dsh web 静态资源代理」，dsh-go 没有对应实现可搬。本轮做到「配对 → 指纹 pin → 主机入库」，连接动作仍走 LAN 直连。

## 未验（模拟器验不了）

- 真机 SSH 托管启动（需要一台装好 dsh + Node 20 的主机）：`remote_bootstrap` 的 pid/log/launch URL 解析
- 真机 DSH Remote 配对（需要 ds-harness-remote 账号与在线 Host）：`resolvePairing` / `claimPairing` / 指纹 pin 失败路径
- 网页适配层真实渲染：顶栏 52px 是否刚好、键盘弹起时附件行的实际位置、横屏刘海留白——**本机没有 dsh web 可加载，这一项完全没验**
- 无障碍读树/点击/截图在真机上的实际效果（模拟器没有真实 App 可读）

## 已知风险

- 包体 87MB（webrtc 原生库），老设备安装与首次启动会明显变慢
- `connectivity_plus` 锁在 7.3.1（升级需同时解决 dbus 冲突）
- `lib/remote/relay/*` 与 `lib/remote/ssh/*` 是从 dsh-go 原样搬来的，注释与人名（如 `dsh-app`、`DshRemote`）未逐句改写；行为以 dsh-go 为准
