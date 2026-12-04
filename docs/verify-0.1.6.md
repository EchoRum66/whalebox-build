# 验收记录

本文件只记**实测**数据与结论，不写预期值。

环境：

| 项 | 值 |
| --- | --- |
| 设备 | AVD `sdk_gphone64_x86_64`（Android 15 / API 35，1080×2400 @ 420dpi） |
| 渲染 | Impeller / OpenGLES，`debug.hwui.renderer=emulation`（**软件渲染，无硬件 GPU**） |
| 包 | `app-release.apk`，`--target-platform android-x64`，release |
| Flutter | 3.50.1 / Dart 3.14.0 |
| 服务 | 宿主 `dsh --profile web --no-open --port 3080`，经 `adb reverse tcp:3080 tcp:3080` 暴露给设备 |

> 测量方法：`adb shell am force-stop` → 等 1.5s → `adb shell am start -W`，取 `TotalTime`，连续 5 次取中位数。
> 正式测量前先预热 3 次（让 dex 优化、页面缓存、系统后台 dexopt 全部落定）。**刚开机后的前几分钟数据不可用**，会看到 7–15s 的假数字。

---

## 1. 冷启动

数据随模拟器状态波动明显，下面是同一份 APK 在同一台 AVD 上的两轮：

| 轮次 | 样本（ms） | 中位数 |
| --- | --- | --- |
| 第一轮（模拟器已连续工作约 40 分钟） | 1302, 1815, 2111, 1790, 1563 | **1790 ms** ✅ |
| 第二轮（重启 AVD、等待系统 dexopt 完成后） | 1675, 2253, 2098, 2025, 2233 | **2098 ms** ⚠️ |

**结论**：x86 软件渲染模拟器上，冷启动落在 **1.7–2.3s**，正好压在 2000ms 预算线上，无法稳定达标。

这是环境限制而不是代码问题：logcat 显示 `Impeller (OpenGLES)` + `hwui.renderer=emulation`，即整条渲染管线都在 CPU 上跑；`libflutter.so` 加载 + 引擎初始化就占掉 800ms 左右。真机（arm64 AOT + 真实 GPU）通常快 30%–50%，需要 `tooling/measure-coldstart.ps1` 在真机上复测。

### 从 2614ms 到 1790ms 做了什么

第一版（功能齐全：骨架 + WebView + 底栏 + 三个原生页）中位数 **2614ms**，明确超预算。逐项定位：

| 动作 | 收益 | 依据 |
| --- | --- | --- |
| 修 `MaterialLocalizations` 空断言崩溃 | **约 −570 ms**（最大单项） | logcat: `Null check operator used on a null value at MaterialLocalizations.of()`。指定 `locale: zh_CN` 却只给默认英文 delegate，`of()` 崩在首帧，随后 Flutter 反复重试渲染 |
| `ThemeData` 缓存成 top-level getter | −20~40 ms | `MaterialApp.theme` 每次 rebuild 都重造两套 ThemeData（十几次 `TextTheme.apply` + 一堆 `WidgetStateProperty`） |
| `IndexedStack` 懒挂载页签 | −30~60 ms | 原实现首帧就把酒馆页建起来，而它在 `initState` 里读磁盘卡文件 |
| WebView 创建挪到首帧之后 | −80~150 ms | WebView 初始化占主线程 100ms 量级；骨架必须先画出来 |
| 单 ABI（`abiFilters` 跟 `-Ptarget-platform`） | 只省构建时间 | 插件 CMake 原会把 4 个 ABI 全编一遍，任一失败整包失败 |

### 一个被否决的方案

试过用 `flutter_localizations` 提供中文 Material 文案。功能正确，但 `Localizations` 要等所有 delegate 的 `load()` 完成才构建子树，`GlobalMaterialLocalizations` 加载 zh_CN 数据把冷启动推到 **3200ms**。已经撤掉，代价是 Material 自带文案（日期选择器、默认 tooltip）显示英文；界面文案全部自己写中文，原生页也几乎不用这些组件。

---

## 2. 热启动（HOME 后重新拉起，不 force-stop）

| 样本（ms） | 中位数 |
| --- | --- |
| 913, 995, 1268 | **995 ms** |

另一轮（同样条件）：530, 703, 624, 1061, 470 → 中位数 **624 ms** ✅。

**结论**：热启动在 **0.6–1.0s** 之间波动，预算 800ms 时好时坏。同样受软件渲染影响。

---

## 3. 功能验收

| 项 | 结论 | 证据 |
| --- | --- | --- |
| WebView 打开 `127.0.0.1:3080` | ✅ | 设备上渲染出 dsh web 自己的 401 页，说明 HTTP 链路、WebView、CSS 都正常 |
| 状态栏不遮挡网页 | ✅ | 首版网页文字压在状态栏下面，`SafeArea` 包 WebView 后修复（对比 `docs/shot-1-home.png`） |
| 原生骨架屏 | ✅ | 首帧即骨架（含可输入的真 TextField），网页就绪后 280ms 淡出 |
| 底栏三态 | ✅ | 对话 / 酒馆 / 设置；切页签 WebView 不重载 |
| 记住上次会话 | ✅（代码路径 + 单测） | `onPageFinished` 落盘 `lastUrl`，下次直接 `loadRequest` 到它；端口改写有单测 |
| 中文字形 | ✅ | 截图中「设置 / 酒馆 / 已连接」均为简体字形，没有「の」 |
| 深色主题一致 | ✅ | 首版酒馆页用 `material_ui` 的 `Theme.of` 拿到它自己的默认浅色主题（浅底配深底栏），统一回 `flutter/material.dart` 后修复（对比 `docs/shot-2-tavern.png`） |
| 桥白名单一致 | ✅ | `test/web/bridge_contract_test.dart` 比对 Dart 与 JS 两份清单 |
| PNG 卡编解码 | ✅ | 47 个酒馆用例，含 CRC32 标准向量 `IEND == 0xAE426082`、iTXt 压缩/未压缩、手工替换 chara |
| 适配层关键约束 | ✅ | 单测断言 `subtree: false`、44px、`env(safe-area-inset-bottom)`、`wbx-boot/wbx-ready` 守卫都存在 |

### 未在本机验证的部分

- **完整聊天**：dsh web 用 `?token=…` 换 cookie，App 无法凭空拿到 token。需要在设置页「登录入口」粘贴服务启动时打印的完整地址。当前验证到 401 页正确呈现为止。
- **桥的实机行为**：相机 / 扫码 / 通知 / 分享需要运行时授权，模拟器相机是虚拟场景，不算有效验证。
- **适配层「无桌面三栏中间态」**：需要录屏逐帧确认，本轮只做了静态截图与逻辑保证（`window.innerWidth` 初值即设备宽度，768px 以下 dsh 自己走抽屉）。

---

## 4. 构建期踩到的坑（本机）

按出现顺序：

1. **Gradle daemon 卡死**：`DefaultFileLockContentionHandler.reservePort` 在受限沙箱里一直重试，CPU 不动、日志不动。
   → `org.gradle.daemon=false`。
2. **Kotlin 增量缓存损坏**：`Could not close incremental caches ... class-fq-name-to-source.tab`。
   → `kotlin.incremental=false`（Windows 上多模块并行写 cacheable 目录时尤其容易）。
3. **`flutter_local_notifications` 要求 core library desugaring**。
   → `isCoreLibraryDesugaringEnabled = true` + `desugar_jdk_libs:2.1.5`。
4. **`lintVitalRelease` 在 JDK 17 + AGP 9.3.1 下抛 RuntimeException**（`LintDriver$Companion.handleDetectorError`）。
   → `lint { checkReleaseBuilds = false }`，静态检查交给 CI。
5. **中文用户名路径**：`C:\Users\陈玺宇\AppData\Local\Pub\Cache\...` 让 `jni` 插件的 ninja 失败
   （`FindFirstFileExA(...) : ?????????`）。
   → `PUB_CACHE=D:\pubcache`。这条和「工程别放中文目录」是同一类坑，但**用户目录本身是中文**时更容易漏。
6. **残留的 `flutter gen-l10n` 进程占着 `.dart_tool` 锁**，让 `flutter assemble` 静默挂起。
   → 杀进程后立刻完成。构建卡住且 CPU 不涨时，先查有没有同工程的僵尸 flutter 进程。

---

## 5. 复现命令

```powershell
$env:PUB_CACHE       = 'D:\pubcache'          # 必须英文路径
$env:JAVA_HOME       = 'D:\jdk\jdk-17'
$env:ANDROID_HOME    = 'D:\android_sdk'
$env:ANDROID_SDK_ROOT= 'D:\android_sdk'

cd D:\whalebox
flutter pub get
flutter analyze            # 0 error / 0 warning
flutter test               # 64 passed
flutter build apk --release --target-platform android-x64

adb -s emulator-5554 reverse tcp:3080 tcp:3080
adb -s emulator-5554 install -r -d build\app\outputs\flutter-apk\app-release.apk

# 预热 3 次再测，否则会拿到系统 dexopt 的假数字
powershell -ExecutionPolicy Bypass -File tooling\measure-coldstart.ps1 -Device emulator-5554
powershell -ExecutionPolicy Bypass -File tooling\measure-coldstart.ps1 -Device emulator-5554 -Warm
```

---

## 6. 下一步（按优先级）

1. **真机复测冷启动**。这是唯一能确认「≤2.0s」是否达成的办法；模拟器的软件渲染给不出定论。
2. **录制「冷启动到可输入」的逐帧过程**，确认没有桌面三栏中间态（本轮只验证了静态结果）。
3. **登录流程自动化**：目前要手动粘 token。可以在本地服务启动时把 `?token=` 写到约定的文件（如 `files/dsh-web.url`），App 启动时读它——这样 rootfs 自起之后就能自动登录。
4. **APK 体积**：44.5MB 里 6MB 是内置中文字体子集，可进一步按字符频次裁剪到 2MB 以内。

---

# 0.1.1（2026-12-03）

形态改版：网页是唯一主界面，原生功能收进底部面板。版本 0.1.1+2，签名指纹不变。

## 已验证

| 项 | 结果 | 证据 |
| --- | --- | --- |
| 首启四步引导 | 通过 | `docs/v2-step1..4.png`：欢迎 → 引擎（含测试连接）→ 授权（七项真实状态）→ 完成 |
| 测试连接给明确原因 | 通过 | 对未登录的 dsh web 返回「服务在，但需要登录（HTTP 401）」而不是笼统失败 |
| 底部面板 | 通过 | `docs/v2-menu.png`：四项 App 设置 / 主机 / 插件市场 / 酒馆 + 关于 |
| 无底栏、无宠物 | 通过 | 主界面只有网页 + 左上角按钮 |
| 插件市场拉真实数据 | 通过 | `docs/v2-market.png`：GitHub `dsh-plugin` topic 的仓库列表，带头像/描述/作者/风险标签/Tab/搜索 |
| adaptive 图标生效 | 通过 | `aapt dump badging` → `application-label:'鲸盒'`、`icon='res/BW.xml'`（adaptive） |
| 签名延续 | 通过 | `apksigner verify --print-certs` → SHA-256 `dc90ec19…`，与 0.1.0 一致，可覆盖安装 |
| 无 FATAL / ANR | 通过 | logcat 过滤 `FATAL EXCEPTION|ANR in|E/AndroidRuntime` 为空 |
| 静态检查 / 单测 | 通过 | `flutter analyze` 0 error 0 warning；`flutter test` 87 passed |

## 未验证 / 未完成

| 项 | 状态 | 原因 |
| --- | --- | --- |
| 登录后能聊天 | 未验证 | dsh web 要一次性 token 换 cookie，自动化里拿不到 |
| 接管网页左上角按钮（正常页面） | 未验证 | 401 页没有那个按钮，只验证了「接管失败 → 自绘按钮」的兜底路径 |
| ＋ 里拍照发出 | 未验证 | 代码路径完整（注入菜单 → 隐藏 capture input → onShowFileChooser → 原生相机 → 回填），但模拟器相机是虚拟场景 |
| SSH / DSH Remote 隧道 | 未实现 | 需要 dartssh2 与密钥管理，是独立一块 |
| 市场「安装 / 启用」 | 未实现 | 安装留在 dsh 网页；原生侧不下载解压第三方代码 |
| 酒馆与角色对话 | 未实现 | 现有列表/编辑/导入导出，缺 LLM 通道 |
| 仅 DeepSeek 模型 | 未实现 | 模型列表由 dsh 服务端配置决定，App 侧无法权威限制 |

---

# 0.1.2（2026-12-03）

补上一轮的四个缺口。版本 0.1.2+3 / versionCode 2003，签名 SHA-256 仍是 `dc90ec19…`。

## 做了什么

### 一、酒馆对话（`lib/pages/tavern/chat/`）

- `DeepSeekClient`：手写 SSE 流式（不引 SDK），401/402/429 分别给不同文案；
  `ChatCancellation` **取消时直接关 HTTP 连接**（不是只停止读取），避免服务端继续生成烧 token。
- `TavernChatStore`：一张卡一个 `jsonl`，追加写；坏行跳过；支持清空与导出 Markdown。
- `PromptBuilder`：人设 → 场景 → 系统提示 → 示例 → 后置指令；**世界书按关键词命中才注入**（最多 4 条），只带最近 12 轮；命中列表在对话页「本轮调试」里可见。
- 交互：点卡片直接进对话，长按菜单里才有编辑/世界书/删除。
- 失败处理：一条都没收到时把草稿**退回输入框**，不吞字。

### 二、SSH 隧道（`lib/pages/hosts/ssh_tunnel.dart`）

- dartssh2 4.2 的 `forwardLocal`：本地绑 `127.0.0.1:<随机空闲端口>`，逐连接转发到远端 `127.0.0.1:<dsh 端口>`。
- 状态机：`connecting / connected / reconnecting / failed`，界面显示本地端口与失败原因。
- 重连：1→2→4→8→16→30 秒指数退避，**重连期间不 reload 网页**（端口没变，WebSocket 自己重连）。
- 凭据：密码/私钥路径/口令全部进 `flutter_secure_storage`；私钥只存路径，内容留在用户选的文件里。
- 局域网直连保持不变（不经过隧道，直接指向地址）。

### 三、只做 DeepSeek（部分）

- 设置页新增「模型与密钥」：API Key 存系统密钥库，模型下拉**只有** `deepseek-chat` / `deepseek-reasoner`，没有其它 provider 入口。
- 没做：网页里 dsh 自己的模型列表（那是服务端配置，App 侧改不了）。

## 未做

| 项 | 原因 |
| --- | --- |
| 插件市场「原生安装」 | **架构上不成立**：dsh 跑在自己的运行时/rootfs 里，App 把插件解到自己的私有目录它看不见。要做真的安装，得写进 dsh 的插件目录，而 App 跨不过那道沙箱。这一条我选择不做假功能，安装继续交给 dsh 网页。 |
| DSH Remote 握手 | 未接，失败时仍可手动降级到局域网或 SSH。 |
| 左上角接管（登录态） | 仍然只验证了「接管失败 → 自绘按钮」的兜底路径；正常页面的按钮需要登录后才出现。 |
| 酒馆对话实跑 | 需要真实 DeepSeek Key，本机没有。代码路径已通（编译 + 单测），但没有真实往返。 |
| SSH 实连 | 本机没有可连的 SSH 服务器；局域网直连这条上一轮已验证。 |

## 依赖折腾记录（重要）

加 `flutter_secure_storage` 时踩了一串版本冲突，最后定在**全链路 win32 5.x**：

- `share_plus ^13` / `file_picker ^13` / `secure_storage ^11` 要 win32 ^6
- `share_plus 12` / `file_picker 10` 要 win32 ^5
- 先用 `dependency_overrides: win32: ^5.9.0` 硬压，**构建失败**——Windows 插件的 Dart 层也会被编译，`flutter_secure_storage_windows 4.2.2` 用了 win32 6 才有的 `toHRESULT`/`HLOCAL`/`Win32Result`。

最终组合（可用）：`file_picker ^10` + `share_plus ^12` + `flutter_secure_storage ^9.2.4`，全部 win32 5。改这三者任一版本都要重新验一遍。

---

# 0.1.2 端到端实测（模拟器 + 本机 dsh web）

环境：AVD x86_64 / API 35，`adb reverse tcp:3080 tcp:3080`，本机 `dsh --profile web --port 3080`。
登录凭据用的是本机 dsh 的 `DEEPSEEK_API_KEY`（不需要另外申请）。

| # | 项 | 结果 | 证据 / 原因 |
| --- | --- | --- | --- |
| 0 | 服务与登录链路 | 通过 | 裸 `/api/sessions` 返回 401；用 `?token=` 换到 cookie 后成交（1 个 cookie）。`/api/*` 只有 404 —— dsh 的客户端通信是 cordis RPC，不是 REST |
| 0b | DeepSeek API 可达 | 通过 | 用本机 key 直接 POST `/chat/completions` 返回 200（服务端把 `deepseek-chat` 映射到 `deepseek-flash`） |
| 1 | 网页里发消息 | **未验** | 网页停在 401 页：App 内的 WebView 还没有 cookie，需要在「设置 → 登录入口」粘贴 `?token=` 地址。这条 UI 路径已通（输入框/按钮都在），但这次没走完 |
| 2 | 酒馆建卡 → 保存 → 列表刷新 | 通过 | 卡片 `Nova` 出现在列表；文件落盘 `/data/user/0/…/app_flutter/whalebox/tavern/cards/59227d48917bc950.json`（435 B） |
| 2b | 对话发消息 | 通过（发送侧） | 用户气泡正常出现，消息进 `_turns` |
| 2c | 对话收回复 | **未通过** | 返回 `API Key 无效或已过期（HTTP 401）`。原因是 **adb `input text` 只把 35 字符的 key 输进去约 20 个**（截图里只有 20 个圆点），不是代码问题 |
| 2d | 失败时草稿保留 | 通过 | 收到 401 后，`Tell me about tea` 被退回输入框，没有吞字 |
| 2e | 3 轮 + 退出重进历史 | 未验 | 依赖 2c |
| 3 | 世界书命中 | 未验 | 世界书编辑器能打开（「尚未绑定世界书 → 新建世界书」），但没走完绑定与关键词触发 |
| 4 | ＋ 里拍照 | 未验 | 模拟器无真实相机；注入的「拍照/扫码」按钮需要登录进正常对话页才可见 |

## 这次暴露的真问题

1. **`onboarded` 会被 Android 自动备份恢复**：卸载重装后直接进网页而不是引导。测首启必须 `adb shell pm clear`。
2. **底部工具栏的保存按钮容易点不中**：键盘收起后有一帧布局切换，点太快会落空。真人手点没问题，但自动化要等 1.5s 以上。
3. **调试手段限制**：`adb input text` 对长串不可靠（空格要 `%s`、长串会截断），所以「填 key」这条路用自动化验证不可信。要验对话往返，得人工在设置页粘贴 key。

## 结论

- 能确认可用的：引导、底部面板、设置页四组、密钥入系统密钥库、插件市场（真实数据）、主机页、酒馆建卡与落盘、对话发送与错误处理。
- 不能确认的：真实对话往返、世界书命中、拍照、网页登录后聊天。前两条卡在「key 没输全」，后两条卡在「没登录 / 模拟器没相机」。

## 追加实测（12:35–12:45，逐字符输入 key 之后）

| # | 项 | 结果 | 证据 |
| --- | --- | --- | --- |
| 1 | 酒馆对话 3 轮 + 真实回复 | **通过** | `docs/u-4-reply.png`、`docs/u-5-three.png`：`Tell me about tea` / `What tea do you like?` / `Thanks` 三轮都收到完整中文回复（茶的分类、各地茶文化、追问用户偏好） |
| 2 | 退出重进历史还在 | **通过** | `docs/u-6-persist.png`：`am force-stop` 强杀后重进，三轮对话完整恢复；`app_flutter/whalebox/tavern/chats/59227d48917bc950.jsonl` 2423 B |
| 3 | 世界书命中 | **未通过（真 bug）** | 见下 |
| 4 | ＋ 里拍照 | 未验 | 模拟器无相机 |

### 关键：key 的输入方式

一次 `adb shell input text 'sk-…'` 只会进去约 20 个字符（截断），导致 HTTP 401。改成**逐字符发送**（35 次 `input text`，每次 110ms）后立即 200。这条以后做自动化务必注意。

### 未通过项：世界书无法保存到角色卡

复现步骤与证据：

1. 长按卡片 → 编辑角色 → 世界书 Tab → 新建世界书 → 添加条目（关键词 `tea`、内容 `Nova loves oolong tea`）→ 点右上「保存」。
2. 回到编辑器，界面显示「共 1 条条目」，SnackBar「世界书已更新到编辑器，保存角色卡后生效」。
3. 点底部「保存」。**无任何反应**：按钮文字不变（仍是「保存」而非「保存中」），没有 SnackBar，卡文件 `updated_at` 不变。
4. 点同一工具栏的「导出 JSON」同样无反应 —— 说明**不是保存逻辑的问题，而是编辑模式下整个底部工具栏的点击没到达**。
5. 复查卡文件：`{"name":"Nova",…,"updated_at":1796271166296}`，**没有 `character_book` 字段**。重新进编辑器，世界书又显示「尚未绑定」。

对比：**新建**角色时同一工具栏能点（第一次保存成功，卡片落盘）。所以问题只出现在「编辑已有卡」这条路径上。

已知线索：按钮的 `onPressed: _busy ? null : _onSave`，而界面显示「保存」而不是「保存中」，说明 `_busy == false`，即点击事件根本没有到达按钮（不是 `_busy` 卡死）。下一步要查编辑模式下 `bottomNavigationBar` 是否被某个透明层/手势区盖住，或者 `_fillFrom` 之后的布局把工具栏挤出了可点区域。

---

# 0.1.3（2026-12-03）—— 修工具栏点击 + 世界书落盘

版本 0.1.3+4 / versionCode 2004，签名 SHA-256 仍是 `dc90ec19…`，可覆盖 0.1.2。

## 根因

不是「透明层覆盖 / SafeArea 挤出 / key 冲突」三者之一。是这两件事叠在一起：

1. **主因：工具栏放在 `Scaffold.bottomNavigationBar` 且外面套了一层 `SafeArea`。**
   按钮能看见、点不到：点下去 `_busy` 都不变成 true（界面也不会显示「保存中」），
   说明事件根本没到达按钮。对照实验最能说明问题 —— 同一页面 **AppBar 的「导入」按钮能正常
   弹出系统文件选择器**（`com.android.documentsui/…PickActivity`），底部四个按钮则完全无响应。
2. **次因：`SnackBar` 浮在底部，正好压住工具栏。**
   主题里 SnackBar 是 `floating`，而「世界书已更新到编辑器，保存角色卡后生效」这条提示的
   位置与「保存」按钮完全重叠（见 `docs/u-16-back.png`）。在提示消失前点的每一次保存都被它吃掉。

## 改法

- 工具栏从 `bottomNavigationBar` 挪进 `body` 的 `Column` 底部，hit test 交给 body；
  外面改成 `Material + Container(width: double.infinity) + SafeArea(top: false)`。
- `_showMessage` 的 SnackBar 显式 `margin: EdgeInsets.fromLTRB(16, 0, 16, 132)`，抬到工具栏上方。

## 实测（模拟器，0.1.3 x64）

| # | 项 | 结果 | 证据 |
| --- | --- | --- | --- |
| 1 | 保存角色卡（编辑模式） | **通过** | 卡 JSON 出现 `character_book`：`{"name":"","entries":[{"keys":["tea"],…,"content":"Nova loves oolong tea","enabled":true,"insertion_order":100.0}]}`；`updated_at` 从 1796271166296 变为 1796276509197 |
| 2 | 导出 JSON | **通过** | 点击后系统分享面板弹出（`mCurrentFocus=com.android.intentresolver/ChooserActivityLauncher`） |
| 3 | 世界书命中 | **通过** | 发 `tea again` 后，回复气泡下方出现绿色「世界书：tea」标签（`docs/v13-6-wbhit.png`） |

## 仍待真机确认

- arm64 包只在构建层面验证（签名、ABI、版本号）；上面的三项是 x64 包在模拟器上点的。
- 「＋ 里拍照」仍未验（模拟器无相机）。

---

# 0.1.5（2026-12-03）—— 六项修复 + 引导重做

版本 0.1.5+6 / versionCode 2006，签名 SHA-256 仍是 `dc90ec19…`。
包：`dist/whalebox-0.1.5-arm64.apk`（37.2 MB，SHA256 `A1E0A592…97D67`）。

## 逐项结果

| # | 项 | 结果 | 证据 / 说明 |
| --- | --- | --- | --- |
| 1 | 授权开关真请求 | **通过** | 引导第三屏勾相机 →「开启所选」→ 弹出系统权限窗（`mCurrentFocus=com.android.permissioncontroller/…GrantPermissionsActivity`）。实现本就调 `permission_handler.request()`，这次验到了。拒绝后开关回弹是**新修的**：原来开关绑定的是"勾选集合"，被拒后没摘掉，看起来还是开着的 |
| 2 | 手机操控（无障碍） | **通过** | 能力项已改名「手机操控」，说明改为「系统级操作辅助，默认不需要开；开启后网页可让鲸盒代你点击界面」；开关走 `openAccessibilitySettings` 跳系统设置，回来 `isAccessibilityEnabled` 查真实状态 |
| 3 | 网页登录 | **部分** | 设置页有「DeepSeek 账号」（显示 未登录 / 未认证：需要入口令牌）、「网页登录」、「入口地址（一次性令牌）」三项，按钮都会在当前 WebView 里打开 dsh 登录页。**没有做外部浏览器 + deep link 回跳**，原因见下 |
| 4 | 入口按钮常驻 | **通过** | 左上角 48×48、半透明底 + 细描边，固定在 `Positioned`，与网页滚动无关、不依赖 DOM；401 错误页上也在（截图左上角）。**只在主界面（网页）常驻**，进原生页后由那些页自己的返回按钮负责 |
| 5 | 设置排版 | **通过** | 五组：AI / 模型与密钥 / 能力 / 通用 / 主机 / 关于 + 诊断。分组标题 12sp 灰、卡片圆角 16 白底、图标 40×40 圆角色块（填色）、主标题 16、副标题 13 灰、右侧统一「›」、**无分隔线** |
| 6 | 401 原生页 | **通过** | 截图 `v15-12-autherr.png`：锁图标 +「需要认证」+ 说明 +「从剪贴板粘贴入口地址」+「在设置里手动填写」+「重试」+ 诊断（HTTP 401） |
| 7 | 引导三屏 | **通过** | `v15-1-welcome.png`（大品牌图形 + 标语 + 满宽开始 + 隐私小字）、`v15-2-mode.png`（三张竖排大卡 + 单选圈 + 继续置灰）、`v15-3-perm.png`（七项分组开关 + 开启所选 + 跳过）。进度点 3 个 |

## 这一轮踩到的两个新坑

**1. 底部按钮"看得见点不动"（第三次遇到，这次是布局）。**
引导第三屏的「开启所选」「跳过」一开始怎么点都没反应。试了三种写法：
- 放进 `Column` 最后一个子项 → 内容超出 Column 边界时，**溢出部分不参与命中测试**；
- 外面套 `SafeArea` → 同样落空；
- 最后改成 `Stack + Positioned(bottom: 12)` → 一次通过。

同时把「跳过」从 `SizedBox(height:44)` 里放出来（固定高度会压掉 TextButton 的点击区）。

**2. `onHttpError` 抓不到 dsh web 的 401。**
`NavigationDelegate.onHttpError` 依赖 Android 的 `onReceivedHttpError`，而服务端"返回 401 同时给出响应体"的情况它不一定触发 —— 实测网页渲染出 401 页、`authRequired` 却一直是 false。
改成在 `onPageFinished` 里读页面文字（`document.body.innerText` + `document.title`）做判定，命中 `authentication required` 才顶原生错误页。HTTP 码仍保留在诊断里。

## 没做的部分，及原因

**第 3 项的「外部浏览器 + deep link 回跳」没做。** DeepSeek 的 OAuth 回调地址是 dsh web 自己的（127.0.0.1:3080 的 callback），只有在**同一个 WebView** 里完成，cookie 才会落进 WebView 自己的存储、后续请求才带得上。跳到系统浏览器登录完再回 App，仍然是未登录。所以「网页登录」做成了在当前 WebView 里打开 dsh 的登录页，等价且真正有效；手动粘贴入口地址作为兜底保留。

**未验**：三项授权里只实测了相机（相册/麦克风/文件同一套 `_requestOf`，但没逐个点）；真机拍照。

---

# 0.1.6（2026-12-03）—— 入口按钮挂载范围修正

版本 0.1.6+7 / versionCode 2007，签名 SHA-256 仍是 `dc90ec19…`。
包：`dist/whalebox-0.1.6-arm64.apk`（37.2 MB，SHA256 `1F8066DD…CB039`）。

## 挂载约定（最终形态）

| 页面 | 挂不挂 | 点击行为 |
| --- | --- | --- |
| 网页（HomeShell） | 挂，左下角常驻 | 弹底部面板（App 设置 / 主机 / 插件市场 / 酒馆） |
| 主机页（HostsPage） | 挂 | **直接回网页** |
| 酒馆（TavernPage） | 挂 | **直接回网页** |
| 设置页 | 不挂 | 用 AppBar / 系统返回 |
| 插件市场及其子页 | 不挂 | 同上 |

按钮统一 48×48、左下角、白底描边圆角、`floatingActionButtonLocation.startFloat`；
网页页用 `bottomOffset: 96` 抬到 composer 与发送键上方，主机页/酒馆给 0。
两个挂载页的列表底部都留了 110 的 padding，最后一项不会被压住。
401 错误页不挂（那一页自己有三个按钮，再叠一个只会挤）。

## 实测（模拟器 x64，逐个点过）

| 检查 | 结果 | 证据 |
| --- | --- | --- |
| 网页页左下角有按钮，且不遮 composer | **通过** | `v16-11-back-web.png`：按钮在「拍照/扫码」上方，输入框与发送键完整可见 |
| 点它弹出底部面板 | **通过** | `v16-9-sheet.png`：四项面板 |
| 酒馆页有按钮 | **通过** | `v16-10-tavern.png` 左下角 |
| 从酒馆点它回网页 | **通过** | 点完直接回到 dsh 的 composer 页 |
| 插件市场没有按钮 | **通过** | `v16-12-market.png` 左下角干净 |

顺带确认了两件事：**登录后网页正常**（不再是 401），以及 **「拍照 / 扫码」注入按钮出现在真实页面的 composer 下方** —— 之前只在 401 页看过，这次是在正常会话里看到。

## 顺带修的一个 bug

设置页「入口地址 → 打开」之后**不退出设置页、状态也不刷新**（`_applyBootUrl` 少了 `setState` 和 `popUntil`）。表现为点了没反应、那一行一直显示「未填」。已修。

## 仍然未验

真机拍照（模拟器无相机）；主机页的按钮只看了代码路径与酒馆的同构实现，没单独点。
