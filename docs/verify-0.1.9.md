# 鲸盒 0.1.9 验收记录

- 版本：`0.1.9+2090`（`aapt dump badging` 核对：versionCode 2090 / versionName 0.1.9；2090 > 0.1.8 的 2080，可覆盖）
- 包：`artifacts/whalebox-0.1.9-arm64.apk`，82.9MB，sha256 `B2214FCF78846C88F970B644CD00205FAB984E2F36B434107EBC61C66AF587A1`
- 证书 SHA-256：`DC:90:EC:19:…:D7:C2`（apksigner 一致）
- `flutter analyze` 0 error / 0 warning

## 二、手机操控：根因修复 + 设置页（本轮完成的部分）

### 「开了又关」的根因与判据（**重要，之前一直误判**）

APK 里服务类路径本来就是对的（`.WhaleAccessibilityService` + `@string/whalebox_accessibility_label`），
`isMinifyEnabled = false` 也没有 R8 裁剪问题。真正卡住的是**看错了 dumpsys 字段**：

```
Bound services:{Service[label=鲸盒手机操控, feedbackType[FEEDBACK_GENERIC], capabilities=161,
  eventTypes=[TYPE_VIEW_TEXT_CHANGED, TYPE_WINDOW_STATE_CHANGED, TYPE_WINDOW_CONTENT_CHANGED,
              TYPE_VIEW_SCROLLED, TYPE_VIEW_TEXT_SELECTION_CHANGED, TYPE_WINDOWS_CHANGED],
  notificationTimeout=0, requestA11yBtn=false]}
Enabled services:{{io.github.echorum66.whalebox/io.github.echorum66.whalebox.WhaleAccessibilityService}}
Binding services:{}      ← 这个字段只在 bind 进行中才有内容，绑定完成后本来就空
Crashed services:{}      ← 空 = 服务没有崩
```

`logcat` 同时有：

```
I WhaleA11y: accessibility service connected
```

所以「Binding services 为空」不等于没绑上。正确的三条判据是：**`Bound services` 里有本服务**
+ **logcat 有 `accessibility service connected`** + **`Crashed services` 为空**。
（验证命令：`adb shell dumpsys accessibility | grep -A3 "Bound services"`）

之前我的 Service 里没有这行 `Log.i`，所以从日志完全看不出绑没绑——这次补上了
`onServiceConnected` / `onUnbind` / `onDestroy` 三条日志，并在 `onServiceConnected` 里启动守夜人。

### 新增：A11yKeeper（`A11yKeeper.kt`）

系统会在省电清理、划掉应用、休眠时悄悄关掉无障碍。三档手段，都写清楚了，不假装能自取 Shell 权限：

| 档 | 行为 |
|---|---|
| `self`（默认） | 每 8 秒检查一次；被关只记录原因，界面提示「重新打开鲸盒才能恢复」 |
| `root` | 检测到 su 时用 `settings put secure enabled_accessibility_services …` 写回 |
| `shizuku` / `adb` | 不自己执行，只给「复制授权命令」，由用户在外面授权一次 |

### 新增：手机操控设置页（`phone_control_page.dart`）

主项（手机操控 + 状态：已开启 / 未开启 / 需要授权）→ 更多设置：自动恢复无障碍（含「要关闭请到鲸盒里关」说明）、
授权方式三选一（Shizuku / 自连 ADB / root）+ 未授权显示「需授权」、「防止系统关掉无障碍」（显示 keeper 最近结果与绑定状态）、
确认方式（始终免确认 / 每次确认 / 本任务免确认）、诊断（导出 JSON：版本、设备、a11y 状态、崩溃计数，明确不含 Key 与令牌）。
设置页「能力 → 手机操控」已改为跳这一页。

### 未做（照实说）

- **悬浮条**：需要 dsh-go 的 `ControlOverlay` + `OverlayCapsule`（约 168KB Kotlin，还依赖 OverlayLook/Ball/Model 等十余个文件）。
  本版**没有**渲染悬浮条，也就没有那个开关——不放一个只记录偏好、什么都不做的假开关。
- **确认方式**只落偏好，还没有真正接到动作执行链（读树/手势是桥方法，网页侧还没按这个策略询问）。
- 手机操控页的**截图未取到**（收尾时 App 停在空白页，没完成逐屏点验）→ 标「未验」。

## 一、插件市场接 dshmarket：本轮未做

先做了实测：当前 3080 上

```
GET /?token=… → 200（换到 cookie）
GET /dsh-market/api/v1/capabilities → 404
GET /dsh-market/api/v1/plugins      → 404
```

即 **web profile 里没有装 dshmarket 插件**（`.dsh-market/state.json` 只在 `profiles/desktop` 下存在）。
没有 API 可测，也没有 `UPDATE-API-V1.md` 可对照（本机未找到该文档），本轮不凭猜测写客户端——
写一个对不上契约的客户端比不写更糟。市场页仍是 0.1.8 的实现（GitHub topic + 本地安装）。

## 三、remote 协议版本协商 + 可更新：本轮未做

`packages/dsh_remote` 的握手仍是原样（未加 `protocolVersion` / `capabilities` / `minPeerVersion` 交换），
主机页也没有「本端/对方版本、协商结果、是否降级」的展示。解码侧的防守策略（未知帧丢弃、字段默认值、解析失败重连）
是 dsh_remote 现有的行为，未改动。

## logcat

本轮验证期间未见 FATAL / ANR（`logcat -d | grep -E "FATAL|ANR"` 为空；`Crashed services:{}`）。

## 下一轮建议顺序

1. 先把 dshmarket 真正装进 3080 的 profile（或给一条可用的 `/dsh-market/api/v1/capabilities` 响应样本 + UPDATE-API-V1.md），再写客户端；
2. remote 的协商字段与 fail-soft 提示（改动集中在 `packages/dsh_remote` 的握手 + 主机页展示，可独立验）；
3. 悬浮条与确认方式的执行链接（需要 ControlOverlay 那套，或自己写一个更小的悬浮窗）。
