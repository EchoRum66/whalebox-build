# 鲸盒 WhaleBox

把 **dsh web 的完整体验**装进 Android 的一个原生壳里：Flutter 负责「点开即用」的那一层（骨架、底栏、原生页、系统能力），WebView 负责呈现完整的 dsh web。

包名 `io.github.echorum66.whalebox`。

---

## 为什么不是「一个 WebView 加个地址」

纯 WebView 壳有三个绕不过去的问题，本项目就是围着这三点设计的：

1. **冷启动**：WebView 的首帧要等服务端把 HTML/CSS/JS 都送过来。不管多快，都慢于一块本地画出来的界面。
2. **手机布局**：dsd web 是桌面优先的三栏界面，直接塞进手机等于每次都要先看一帧桌面布局。
3. **系统能力**：网页拿不到相机、通知、扫码、文件读写。

对应的三个答案：**原生骨架并行加载**、**进程内手机适配层**、**`window.WhaleNative` 原生桥**。

---

## 架构

```
┌──────────────────────────── Flutter ────────────────────────────┐
│  HomeShell                                                      │
│   ├─ Stack                                                      │
│   │   ├─ IndexedStack                                           │
│   │   │    ├─ WebSurface   ← dsh web（127.0.0.1:3080）          │
│   │   │    ├─ TavernPage   ← 原生：角色卡 / 世界书 / PNG·JSON    │
│   │   │    └─ SettingsPage ← 原生：端口 / 主题 / 字号 / 诊断     │
│   │   └─ BootSkeleton      ← 原生骨架（真输入框），网页好了淡出  │
│   └─ NavigationBar（对话 / 酒馆 / 设置）                        │
└─────────────────────────────────────────────────────────────────┘
                    │ runJavaScript        │ JavaScriptChannel
                    ▼                      ▲
┌──────────────────────────── WebView ────────────────────────────┐
│  mobile.css + mobile_boot.js（onPageStarted 注入，早于首帧）    │
│   ├─ 首帧守卫 html.wbx-boot:not(.wbx-ready){visibility:hidden}  │
│   ├─ 44px 触控 / ≥15px 正文 / 代码块横滚 / safe-area            │
│   ├─ 抽屉 transform 兜底（DSH 自己 768px 以下就切抽屉）         │
│   └─ window.WhaleNative ← Promise 化，失败必 reject             │
└─────────────────────────────────────────────────────────────────┘
                    │
                    ▼
          dsh web（本地服务，默认 3080）
```

### 目录

```
lib/
  main.dart                 只做：绑引擎、打点、起 runApp
  app.dart → （在 main.dart 内）WhaleBoxApp：主题 / locale / 文字缩放夹紧
  core/
    boot_clock.dart         冷启动打点（main → first-frame → input-ready → web-visible）
    whale_prefs.dart        偏好 + BootSnapshot（异步读盘与首帧赛跑）
  shell/
    home_shell.dart         骨架 / WebView / 底栏的编排，冷启动顺序都在这里
    boot_skeleton.dart      骨架屏（真 TextField，能先打字）
  web/
    web_surface.dart        WebSession（controller 生命周期、权限、文件选择、导航）
    web_session_provider.dart
    phone_layer.dart        适配层注入器（CSS 内联进 JS，一次注入）
    native_bridge.dart      JS ↔ Dart 的 Promise 桥（白名单 + 超时 + reject 码）
  native/
    native_services.dart    camera / scan / notify / share / clipboard / pickFile / saveFile
    scan_page.dart          mobile_scanner 的扫码页
  pages/
    tavern/                 角色卡（v2/v3）、世界书、PNG 卡编解码、导入导出
    settings/               端口 / 登录入口 / 主题 / 字号 / 缓存 / 诊断
    pet/                    CustomPainter 画的鲸鱼（呼吸、摆尾、被点会跳）
  theme/whale_theme.dart    配色 + 中文字体回退链
assets/
  css/mobile.css            手机适配层样式（作用域 html.wbx-mobile）
  js/mobile_boot.js         注入脚本（桥 + 排版 + 聚焦 + 观察器）
  fonts/WhaleBoxSC.ttf      内置简体中文字体子集
```

---

## 冷启动预算与实现

目标：**点图标 → 可输入 ≤ 2.0s**，热启动 ≤ 0.8s。

六条手法逐条落到代码：

| 手法 | 落点 |
| --- | --- |
| ① 不等网页，先渲染原生骨架 | `HomeShell` 的 `Stack`：骨架在 WebView 之上，首帧画的就是它 |
| ② WebView 预热 | `initState` 里 `unawaited(_session.attach())`，不等首帧、不等偏好 |
| ③ 本地服务随起 | 服务在进程外（proot/rootfs，见 `runtime/`），App 侧只做健康探测与错误页 |
| ④ 记住上次会话 | `WhalePrefs.lastUrl` 在 `onPageFinished` 落盘，启动直接 `loadUrl` 到它 |
| ⑤ HTTP 缓存 + DOM storage | WebView 默认开启（flutter 侧不清缓存，设置页才有「清空」按钮） |
| ⑥ 启动动画 ≤600ms | 骨架最短 320ms、淡出 280ms；网页 2.6s 没好也强制放行 |

关键取舍：**骨架里的输入框是真的**。网页还没就绪时打字、按发送，文字进 `_pendingInput`，`onPageFinished` 后再 `__wbxCompose` 灌进网页 composer。所以「可输入」的判定点在第一帧（约 300–500ms），不是网页首帧。

### 打点

`BootClock` 记四个点，设置页「诊断」直接显示：

```
main → first-frame → input-ready → web-visible
```

外部交叉验证：

```bash
adb shell am start -W -n io.github.echorum66.whalebox/.MainActivity
# 关注 TotalTime，连续 5 次取中位数
```

---

## 原生桥

网页侧：

```js
// 白名单方法
await window.WhaleNative.camera({ attach: true });   // 拍照并直接进附件
await window.WhaleNative.scan();                     // 扫码 → { code }
await window.WhaleNative.notify({ title, body });
await window.WhaleNative.share({ text });            // 或 { filePath }
await window.WhaleNative.clipboard.write('...');
await window.WhaleNative.pickFile({ multiple: true });
await window.WhaleNative.saveFile({ name, base64 });
```

语义保证：

- **白名单**：只有上面 7 个方法会被转发。Dart 侧 `NativeServices.allowedMethods` 与 JS 侧 `METHODS` 由 `test/web/bridge_contract_test.dart` 钉死一致。
- **失败必 reject**：`error.code` ∈ `cancelled` / `denied` / `tooLarge` / `failed`，`error.message` 是中文可读文案。
- **不悬死**：原生 25s、网页 30s 双超时，超时也走 reject。
- **`{attach:true}`**：拍照后 Dart 直接把 base64 交给注入的 `__wbxAttach`，写进页面里现有的 `<input type="file">` 并派发 `change`——不依赖 dsh 内部上传 API。
- **`onPermissionRequest` 已接**：网页 `getUserMedia` 会触发原生权限申请，授予后 `request.grant()`，否则 `deny()`。不接这个，网页相机/麦克风是**静默失败**的。

---

## 手机适配层

`assets/css/mobile.css` + `assets/js/mobile_boot.js`，在 `NavigationDelegate.onPageStarted` 注入——**不是** `onPageFinished`。

为什么能避免「先闪桌面三栏」：

1. 注入发生在文档解析阶段，样式在任何一帧之前就位；
2. `html.wbx-boot:not(.wbx-ready) body { visibility: hidden }` 守门，注入完成才放行；
3. dsh web 的 `viewportWidth` 初值就是 `window.innerWidth`（= 设备 CSS 宽度），768px 以下它自己就把侧栏切成抽屉，第一帧就是单列。

适配层只做「加固 + 补齐」，不重写 dsh 的列求解（另起一套会和它的 ResizeObserver 打架，出现抖动）：

- 布局：`centerCol` 的 400px 保护宽度归零；右侧面板在手机上铺满；抽屉 `will-change: transform`（它本来就是 transform 位移，不重排）
- 输入：`[data-shell-bottom]` 吸底 + `env(safe-area-inset-bottom)`；`focusin` → `scrollIntoView({block:'center'})`
- 触控：`button/input/select` 最小 44×44（紧凑控件豁免）；`touch-action: pan-x pan-y`；`-webkit-touch-callout: none` 屏蔽长按菜单
- 字号：正文 ≥15px（只在比 15 小时抬升，用户调大过就不动）；代码块 `overflow-x:auto` 不折行；表格整表横滚
- 视觉：`color-scheme: light dark` 跟随原生主题；状态栏高度由 Flutter 的 `SafeArea` 让出
- 性能：CSS 一次注入（`#wbx-style` 判重）；`MutationObserver` **只观察消息容器直接子节点**（`subtree: false`），不做全树观察

---

## 构建与出包

```bash
# 本地（WSL2 + Ubuntu 24.04，路径不能带中文）
tooling/gen-keystore.sh                 # 生成 whalebox.keystore + android/key.properties
tooling/build-apk.sh --build-name 0.1.0 # 默认 arm64
tooling/build-apk.sh --emu              # x64，给模拟器

# CI：push → 只出 arm64 artifact（约 25 分钟）
#     workflow_dispatch + release=true → 额外写 GitHub Release
```

CI 要点（`.github/workflows/android.yml`）：

- 释放磁盘后 `df -h` 记进日志与 step summary
- SDK：`platforms;android-36` / `build-tools;36.0.0` / `cmake;3.22.1` / `ndk;28.2.13676358`，并 `export ANDROID_NDK_HOME`
- rootfs 缓存三段式：`cache/restore` → 未命中才 `build-runtime.sh` → **紧接着 `cache/save`**（在编译 APK 之前，编译失败也保得住那 20 分钟），key 绑 `runtime/pins.json` + `runtime/locks/**`
- Release 只在 `workflow_dispatch` 且 `release=true` 时写
- 签名走 Secrets：`KEYSTORE_BASE64` / `KEYSTORE_PASSWORD` / `KEY_ALIAS` / `KEY_PASSWORD`

详见 [docs/build.md](docs/build.md)。

---

## 当前状态

| 阶段 | 内容 | 状态 |
| --- | --- | --- |
| 1 | 壳能跑：WebView 打开 127.0.0.1:3080、原生骨架 + 底栏、记住上次会话 | 完成 |
| 2 | 原生桥：白名单、reject 码、camera `{attach:true}`、`onPermissionRequest` | 完成 |
| 2.5 | 手机适配层：onPageStarted 注入、首帧守卫、44px/≥15px/safe-area | 完成 |
| 3 | 原生页：酒馆（角色卡 / 世界书 / PNG+JSON）、设置、宠物 | 完成 |
| — | 内嵌 rootfs / proot 让服务随 App 起 | 骨架就绪（`runtime/`、`tooling/build-runtime.sh`），需替换 `pins.json` 里的真实 URL 与 sha256 |

### 已知限制

- **模拟器只能验证壳**。WebView + 桥 + 适配层在 x86 AVD 上可用（配 `adb reverse tcp:3080 tcp:3080`）；一旦内嵌 rootfs，x86 模拟器跑不了，必须 arm 真机。
- **首次登录要 token**。dsh web 用 `?token=…` 换 cookie，App 无法凭空拿到它。设置页「登录入口」可粘贴服务启动时打印的完整地址；登录一次后 `lastUrl` 接替，之后不再需要。
- **不要用 MuMu 当验证环境**。装官方 AVD（需硬件虚拟化）或真机。

### 两个「看起来该改但别改」的地方

- `flutter analyze` 会出现十几条 `'package:flutter/material.dart' is deprecated, use package:material_ui/material_ui.dart`。**不要**照做：`material_ui` 是独立的一套 Material 实现，用它 `Theme.of(context)` 拿到的是它自己的默认主题，和 `MaterialApp(theme:)` 不是同一个——表现出来就是酒馆页浅底配深色底栏。保持 `flutter/material.dart`，那十几条 info 忽略即可。
- `locale` / `supportedLocales` 不设、`flutter_localizations` 不引。引了会把冷启动从 1790ms 推到 3200ms（`Localizations` 要等 delegate 全部 load 完才建子树）。界面文案全自己写中文。

---

## 验证

```bash
flutter analyze          # 0 error 0 warning
flutter test             # 64 个用例
adb shell am start -W -n io.github.echorum66.whalebox/.MainActivity
```

`test/` 覆盖：冷启动打点与偏好优先级、桥白名单 Dart/JS 一致性、注入脚本的 Promise 超时与 `subtree:false` 约束、适配层关键锚点、酒馆卡 v2/v3 解析与 PNG chunk 编解码（含 CRC32 标准向量）。

### 实测结论（x86 软件渲染模拟器）

| 指标 | 实测 | 预算 | 判定 |
| --- | --- | --- | --- |
| 冷启动中位数 | 1790 ms（另一轮 2098 ms） | ≤ 2000 ms | 边缘 |
| 热启动中位数 | 624 ms（另一轮 995 ms） | ≤ 800 ms | 边缘 |

模拟器整条渲染管线在 CPU 上跑（`hwui.renderer=emulation`、Impeller/OpenGLES），`libflutter.so` 加载加引擎初始化就吃掉 800ms。**真机复测是唯一能定论的办法**，用 `tooling/measure-coldstart.ps1`。

过程中修掉一个真实性能 bug：指定 `locale: zh_CN` 却没配 `flutter_localizations`，`MaterialLocalizations.of()` 空断言崩在首帧，单这一项就占 570ms。

完整数据、每一项优化的收益、被否决的方案、构建期的六个坑，都在 [docs/verify.md](docs/verify.md)。

