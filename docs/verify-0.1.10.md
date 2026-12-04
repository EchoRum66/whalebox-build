# 鲸盒 0.1.10 验收记录

- 版本：`0.1.10+2100`（`aapt dump badging`：versionCode **2100** / versionName **0.1.10**）
- 包：**不再进记忆仓**（新规矩：包体走 GitHub Actions / Release）。本地产物：
  `D:\whalebox\dist\whalebox-0.1.10-arm64.apk`，82.9MB，
  sha256 `242FBD96D9F4470BAED912BC5AE2EE08E89AFBFEE36448A43676479647D2BB47`
- 证书 SHA-256：`DC:90:EC:19:…:D7:C2`
- `flutter analyze` 0 error / 0 warning

## 0. 记忆仓与源码同步

- 远端历史被你重写后（把 APK 从历史里剔除，966MB → 97MB），本地那份已对不上。
  按你给的备选路径**整个目录删掉重新 clone**：`git clone https://gitee.com/echorum/memory-repo.git`，
  现在 `.git` 137MB、824 文件，HEAD = `c5dbd0b chore: 包体移出记忆仓，改走 GitHub Release`。
- dsh-go 源码：`git clone https://github.com/ccch1mneyyy/dsh-go.git` 落在
  **`D:\深度求索历史遗迹\dsh-go-src`**（`D:\dsh-go-src` 被系统拒绝：Permission denied），
  10806 文件，`app/lib/remote/`（relay、ssh 两套）、`app/lib/ui/web/`、`package/tavern` 都在。

## 1. dshmarket 装进 web profile（404 已解）

```
cd profiles\web
npm install dshmarket        # 1.86.0（pnpm 在这台机器上不可用：Runtime not found，npm 等效）
# package.json 的 dsh.profile.bundles 追加 "dshmarket"
# 重启 3080
```

实测（带 cookie）：

```
GET /dsh-market/api/v1/capabilities → 200
{"schema":"dsh-market/update-api/v1","apiVersion":1,"stability":"beta","marketVersion":"1.86.0",
 "profile":"web","runtime":"web",
 "features":{"check":true,"update":true,"progress":true,"rollback":true,"restart":true,"updatesSummary":true},
 "restart":{"supported":true,"managedBy":"market"},"operationLimit":50,
 "endpoints":{"updates":"/dsh-market/api/v1/updates","updatesSummary":"/dsh-market/api/v1/updates/summary",
              "operations":"…/operations","rollback":"…/rollback","restart":"…/restart"}}

GET /dsh-market/api/v1/updates/summary → 200
{"schema":"dsh-market/update-api/v1","checked":1,"updatable":0,"packages":[]}
```

市场页已改成真接口：`lib/pages/market/dshmarket_client.dart`（端点从 `capabilities.endpoints` 读、
校验 `schema`、`restart.supported` 进模型），页面顶部状态条显示 `dshmarket 1.86.0 · web · beta`
与 `可更新 0 / 已检查 1`；404/401 给具体原因。取数走 WebView 同源 fetch（`WhaleMarket` 通道 +
`WebSession.fetchJson`），原生不需要复制 cookie。

## 2. remote 协议协商

已完成（协议层）：

- 版本判定从「严格相等」改为区间 `[minSupportedRemoteProtocol, protocolVersion]`；`v` 缺失按本端算；
  越界抛 `UnsupportedVersionError(peerVersion, peerMin)`，文案「对方要求 ≥x，本端 1，请更新鲸盒」。
- 新增 `remoteCapabilities`（noise-ik / compact-history / pairing-v2 / update-api-v1）与 `RemoteMessage.hello()`。
- 解码防守：未知 `type` → 返回 null 由 `rpc_client` 记日志丢弃；`id`/`timestamp` 缺失补默认值；
  只有 JSON 坏掉才断连；`UNSUPPORTED_VERSION` 单独分支先记日志再关，不冒到 UI。
- 新增 `RemoteProtocolInfo`（本端版本、对端版本/最低要求、共同能力、是否降级、不兼容原因），
  `HostLinkStatus` 带 `protocol` 字段（`withNetwork`/`withStep` 都会保留）。
- 主机页新增「协议」组：一行显示 `本端 v1 · 对方 未交换 · 能力 noise-ik/compact-history/pairing-v2/update-api-v1`，
  一行「检查更新」跳到市场页（remote 模块可单独更新是既定方向）。

未做：

- **hello 的真实收发**：`RemoteMessage.hello()` 已就位，但 `tunnel_carrier` 的建链流程里还没插
  「发 hello → 等 hello → 按共同能力决策」。
- **不兼容时的「检查更新」完整交互**：目前只有静态入口，没有在失败态里按错误码触发。
- **remote 模块独立更新与回滚**。
- 真机连远端 Host 未验（本机没有可连的远端）。

## 3. 悬浮条

`PhoneOverlay.kt`（约 220 行，自写最小实现）：`TYPE_ACCESSIBILITY_OVERLAY` 胶囊、
「手机操控 · 运行中 / 已暂停」、暂停/继续 + 停止两个按钮、贴状态栏下沿
（`WindowInsets.statusBars()` 真实高度）、可拖动且锁在状态栏之下；状态由 Service 统一维护，
设置页开关与悬浮条读同一字段（`overlayStatus` / `overlayShow` / `overlayState`）。

**没有搬** dsh-go 的 ControlOverlay(96KB) + OverlayCapsule(68KB) + OverlayLook(36KB) +
OverlayScreen(32KB) + OverlayModel(28KB) + OverlayBall(24KB)：源码已在本地
`dsh-go-src/app/android/.../phone/a11y/`，但它依赖 EdgeBeam / OverlayPrefs / ScreenFormat /
PhoneControl 等十几个文件与 dsh-go 自己的状态机，整包搬不是复制粘贴。要不要下一轮「按依赖闭包硬搬」，
请你定；这轮先用行为达标的最小实现。

**未验**：悬浮条出现 / 暂停 / 停止 / 与设置页同步（收尾时模拟器被系统日历 ANR 抢占前台，没截到）。

## 未验清单（本轮）

- 市场页状态条与 dshmarket 数据（页面已构建，未截图）
- 悬浮条全流程
- remote 协商的真实握手
- 引擎版本动态读取：`/api/version`、`/dsh/api/version`、`/healthz` 均 404；capabilities 只有
  `marketVersion`。需要你给一个真实端点，或允许我从页面 DOM 的 meta 取。

## 包体分发（新规矩已生效）

记忆仓不再放 APK。本轮包只在本地 `dist/`；后续要发版，我按
`https://github.com/EchoRum66/dsh-go-build/actions` 的 workflow 走（需要你确认那个仓库接收鲸盒的
Flutter 工程，还是我另建 workflow 文件放进某个仓）。
