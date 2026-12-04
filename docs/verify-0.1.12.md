# 鲸盒 0.1.12 验收记录

- 版本：`0.1.12+2120`（`aapt dump badging`：versionCode **2120** / versionName **0.1.12**）
- 包：`D:\whalebox\dist\whalebox-0.1.12-arm64.apk`，83.5MB，
  sha256 `1553D851E23F895D03CF2577F3EE84D320F9EC204AB2C57552F589ABB6E9742F`
- 证书 SHA-256：`dc90ec19…cbd7c2` = `DC:90:EC:19:…:D7:C2`（一致）
- `flutter analyze`：0 error / 0 warning（74 条 info 全是 `package:flutter/material.dart` deprecated 基线）
- `flutter test`：**158 passed**

## 零、规则澄清的落地

| 范围 | 视觉来源 |
|---|---|
| 设置页、插件市场、主机页、酒馆入口页 | 鲸盒自己的（未动） |
| **酒馆内部（含界面组件）** | **dsh-go 整块照搬** |
| 悬浮条 | dsh-go（0.1.11 已搬） |

酒馆子树现在整个包在 `TavernTheme` 里（`DshColors` / `DshSurfaces` / 排版 / 形状 / 玻璃材质全部按 dsh-go 装配），
所以「一半 M3 一半自定义 chip」的割裂没有了。

## 一、地基：`lib/tavern_ui/`（32 文件 / 10,323 行）+ `lib/feel/`（2 文件 / 636 行）

```
theme/app_theme.dart      574   ThemeData 装配真身（extensions: [DshColors, DshSurfaces, DshThemeStyle]）
theme/theme_pack.dart    2499   主题包（零外部依赖，整份）
theme/theme_style.dart    712   组件级样式
theme/page_transitions.dart 616 页面转场
theme/app_icons.dart      531   AppIcons（字体 DshIcons）
theme/dsh_glyphs.dart     487   Phosphor 子集字形表
theme/semantic_colors.dart 473  DshColors
theme/accent.dart         460   7 套强调色
theme/palette.dart        439   调色板
theme/glass.dart          406   GlassSurface（模糊 + 分层阴影 + even-odd 裁投影）
theme/surfaces.dart       315   GlassTier / DshSurfaces
theme/motion.dart         229   AppMotion
theme/typography.dart     223   AppType（含 tabular）
theme/highlight_theme.dart 207  ThemeSyntaxColors
theme/ink_glow.dart       167   ink glow
theme/sheet_recede.dart   145   sheet 退让
theme/oklch.dart          109   OKLCH 色彩空间
theme/shapes.dart          91   AppShape
theme/squircle.dart        32   连续圆角
theme/tavern_theme.dart    59   tavernThemeData() / TavernTheme ← 新增（唯一的包装层）
pressable.dart            215   Pressable
sheet_title_bar.dart      198   SheetTitleBar
sheet_navigator.dart       87   SheetNavigator
ui_trace.dart              77   uiTrace
rolling.dart              102   RollingCount + rollingCountValue
smooth_size.dart           46   SmoothSize
sheet_dismissal.dart       18   SheetDismissal
sheet_card.dart            65   SheetCard + StepKey（StepKey.size = 44 对齐原 NumberFieldSheet.keySize）
settings_tiles.dart       292   SettingsTile / SettingsSection / SettingsGroup / SettingsIcon …
empty_view.dart           106   EmptyView
text_lite.dart             21   替代 l10n 的两处（AccentLabels + tavernIsEnglish）
feel/feel.dart            483   Feel.tick/tap/thud + FeelPrefs（MethodChannel 'dsh/feel' 原样）
feel/feel_patterns.dart   153   Haptic / Cue / Beat
```

为编译做的裁剪（每一处都只动「不属于本包的基础设施」，不动视觉与交互）：
l10n 文案 → 构造参数或中文字面量（取自 `tavern_zh.arb` 原句）；`AppLocale.isEnglish` → `tavernIsEnglish`；
`context.l10n.commonBack/close` → `backLabel = '返回'` / `closeLabel = '关闭'`；`AppIcons.back/close` → `Icons.arrow_back/close`；
`groupTitleStyle` 整份复制进 `sheet_title_bar.dart`。

## 二、五项自造项逐条改（任务单表格）

| 项 | 上一轮 | 这一轮 |
|---|---|---|
| 快捷回复管理 | 底部面板（`_manageQuick` 里 159 行内联 UI） | **`TavernQuickRepliesPage` 独立页**（`lib/pages/tavern/chat/tavern_quick_replies_page.dart`，200 行）：标题 + 返回 + 空态 EmptyView + SettingsSection/Tile 列表 + 末尾「加一条」+ AlertDialog 编辑器 |
| 胶囊组件 | M3 `ActionChip` | **`CapsuleChoiceChip`**：托盘（斜杠命令行、快捷回复行、掷骰/全部/管理）、掷骰面板骰面行全部换掉 |
| 继续 / 重生成 | 三条中文指令串散在 chat_page 顶部 | **`lib/pages/tavern/chat/tavern_engine_ops.dart`**：`TavernEngineOp` 枚举 + `TavernEngineOpSpec`（instruction / keepsHistory）+ `TavernEngineOps.of()`。业务层不再出现指令文本（`grep 接着写 lib/pages/tavern/chat/tavern_chat_page.dart` 只剩 UI 标签） |
| 掷骰 | 自己设计的面板（`_DiceSheet`，已删） | **`TavernDiceSheet`**（307 行）：SheetTitleBar + SheetCard 里 RollingCount 大号结果 + 骰面胶囊行 + 两个 StepKey 步进器 + 源码同款按钮组；560ms/70ms 翻滚、落定 `Feel.tap()`、`AppMotion.reduced` 直接落定 |
| 触感 | 没搬 | **`Feel`** 整模块搬入；托盘胶囊、管理页删除（`Feel.thud()`）、掷骰落定（`Feel.tap()`）都已接 |

## 三、依赖设施不具备的，留空位并标「未实现」

界面上如实写出来，不是静默缺失：

- 「全部」面板底部一行：`未实现：卡脚本按钮（需卡片脚本运行时）、群聊成员与导演建议（需群聊设施）、从角色卡导入 SillyTavern 快捷回复（需卡导入管线对接点）。`
- 掷骰面板底部一行：`这里的掷骰只在本机进行：结果不会记进会话，也不能事后重查。`（对应源码走 `TavernRollIntent` 的引擎掷骰分支，已整条删除，没留永远走不到的状态位）

托盘尾部按源码：「掷骰」→「全部」；**一条回复都没有时**末尾那颗是「管理」（源码的管理入口在设置页酒馆分组，鲸盒没有那层设置索引，不放这里就进不去加第一条）。

## 四、模拟器验证（emulator-5554，Android 15，x86_64）

截图在 `D:\whalebox\shots\`：

| 项 | 结果 | 证据 |
|---|---|---|
| 装包与版本 | ✅ | `dumpsys package` → versionCode 2120 / versionName 0.1.12 |
| 酒馆入口页 | ✅ | `u3.png` 空态、`u8.png` 卡片列表、`u9.png` 对话页 |
| 托盘胶囊 | ✅ | `w2.png`：「掷骰」「管理」两颗 `CapsuleChoiceChip`（圆角胶囊 + 图标，选中态见掷骰面板） |
| 掷骰面板 | ✅ | `v1.png`：标题栏「掷骰」+ ×、玻璃卡里大号 `1d20`、d4…d100 胶囊行（d20 选中白底）、「个数 1」「加值 0」两个 StepKey 步进器、「掷」按钮、底部未实现说明 |
| 掷骰结果 | ✅ | `v2.png`：大号 `17` + `1d20`，按钮变「再掷一次」+「放进输入框」 |
| 结果进输入框 | ✅ | `v3.png`：输入框出现 `🎲 1d20 掷出 17` |
| 快捷回复独立页 | ✅ | `w3.png`：「快速回复」+ 返回 + 空态（圆底图标 + 「还没有快速回复」+ 说明 + 「加一条」） |
| 加一条 / 改 / 删、列表行 | ⚠️ 未验 | 模拟器反复出现 System UI / Pixel Launcher ANR（`hide_error_dialogs` 对 SystemUI 无效），点「加一条」时设备掉线；只有 widget 测试覆盖（4 条冒烟） |
| 轻震动 | ⚠️ 未验 | 模拟器无振子；`Feel` 的 MethodChannel 调用已就位，需真机 |

**顺带修的坑**：dsh-go 的 `AppIcons` 用自建图标字体 `DshIcons`（`0xe0xx` 码位），
鲸盒原来没有这个字体，打包时 Flutter 会警告 `Expected to find fonts for {DshIcons}`、图标全是空框。
已把 `DshIcons.ttf`（54KB）与 `JetBrainsMono-Regular.ttf` 放进 `assets/fonts/` 并写进 `pubspec.yaml` 的 `fonts:`。

## 五、0.1.11 三笔欠账的结果

| 欠账 | 结果 |
|---|---|
| 市场页状态条（已装 / 可更新数） | **未验**。本轮 WebView 连 `127.0.0.1:3080` 直接 `ERR_CONNECTION_REFUSED`（本机 dsh web 没跑），进不了网页页。代码侧 `dshmarket_client` 走的是 `capabilities.endpoints` + `updates/summary`，0.1.10 实测过 200，本轮没拿到新的截图证据 |
| 悬浮条六步 | **五步已验证**（0.1.11：显示 / 暂停 / 继续 / 停止 / 设置页同步，截图 `sw.png` `t1.png` `t2.png` `sx.png` `sz.png`）。**拖动仍未验**：`adb input swipe` 只能快速滑动，触发不了「长按→拖动」，模拟器也给不了多指长按 |
| remote 真握手 | **未验**。本机没有可连的远端 host（`localhost · DSH Remote · pairing` 是历史残留条目），失败态与错误码分类只有单测（55 条）自证 |

## 六、硬约束核对

```
versionName   0.1.12         ✅
versionCode   2120           ✅ aapt + dumpsys 双核对
证书 SHA-256  DC:90:EC:19:…  ✅ apksigner 实测一致
包            只推 GitHub     —— 本地无 CI 凭据，产物在 dist\
文档          推记忆仓 code/  ✅
子代理        用 fork          ✅ 两个都用了 fork（tavern-ui-kit / tavern-pages）
验证          没验的标未验    ✅ 见上表
```

## 七、新踩的坑

```
【新】dsh-go 图标字体 DshIcons 必须进 pubspec fonts，否则 AppIcons 全是空框
      （打包只有一行警告：Expected to find fonts for {DshIcons}）
【新】TavernTheme 不能包在 MaterialApp 外层 —— MaterialApp 自带 Theme 会盖掉，
      DshColors.of(context) 直接崩。要么 MaterialApp(theme: tavernThemeData(...))，
      要么把 TavernTheme 包在 push 进来的 route 里
【新】模拟器 System UI / Pixel Launcher 的 ANR 弹窗会吞掉所有 input 事件，
      settings put global hide_error_dialogs 1 只挡第三方 App 的，挡不住 SystemUI；
      能救的手段是冷启动模拟器（kill qemu + emulator -no-snapshot）
```

## 八、GitHub 推送与 CI（本轮补做）

目标仓库：`EchoRum66/whalebox-build`（原来是空仓库，0.1.12 首次推入）。
本地工程 `D:\whalebox` 不是 git 仓库，且沙箱不允许在它下面写 `.git`，
所以走「克隆到工作区 → robocopy 同步 → commit/push」。

推上去的 7 个 commit：

```
25d50a2 鲸盒 0.1.12：酒馆整块照搬 dsh-go 视觉件 + 快捷回复独立页 + 掷骰面板；悬浮条硬搬
51715be ci: flutter analyze 不把 info 级提示当失败
2d57504 ci: 静态分析门槛改成 0 error / 0 warning（info 级提示不挡）
e12d661 build: 把 gradlew / gradlew.bat / gradle-wrapper.jar 入库
caa7946 ci: versionCode 取 pubspec 的 +N（0.1.12=2120）；推 v* tag 也发 Release
156644b ci: 修 workflow 里重复的 push: 键
922fca9 ci: 构建并发按 commit sha 分组
```

### 推的过程里修掉的四个真实阻断

| 现象 | 原因 | 修法 |
|---|---|---|
| CI「静态分析」失败 | `flutter analyze` 有 74 条 info 也返回非零 | 步骤改成抓输出、只把 `error` / `warning` 行当失败 |
| Android APK「构建 arm64 APK」失败 | `android/.gitignore` 忽略了 `gradlew` / `gradlew.bat` / `gradle-wrapper.jar`，CI 上没有可执行的 gradle | 三个文件强制入库，`.gitignore` 里那三行注释掉 |
| artifact 名是 `…-485714` | `tooling/version-code.sh` 用 UTC 分钟数当 versionCode | `build-apk.sh` 支持 `WHALEBOX_VERSION_CODE` 覆盖；workflow 从 `pubspec.yaml` 的 `+2120` 取 |
| workflow 显示成 `.github/workflows/android.yml`（无效） | 加 tag 触发时在同一个 `on:` 下写了两个 `push:` 键 | 合并成一个 `push:`（`branches` + `tags` + `paths-ignore`） |

### 现在的状态

```
CI                success
Android APK       success（artifact：whalebox-apk-arm64-2120，88.1 MB）
Publish Release   failure —— 卡在「校验产物（拒绝 debug 签名的包）」
```

**Release 卡住的唯一原因**：仓库还没配签名 Secrets，CI 出的包是 debug 签名，
`android.yml` 里那段保护逻辑拒绝把 debug 包发出去（这是对的，不该放宽）。

配好下面 4 个 Secrets 后，推一个 `v*` tag（或手动 dispatch 勾 `release=true`）就会出 ci-latest Release：

```
KEYSTORE_BASE64     base64 -w0 <android/ 下那个 keystore> 的单行输出
KEYSTORE_PASSWORD   android/key.properties 的 storePassword
KEY_ALIAS           android/key.properties 的 keyAlias
KEY_PASSWORD        android/key.properties 的 keyPassword
```

keystore 与 `android/key.properties` 都在 .gitignore 里，没有入库（仓库里只有模板 `key.properties.example`）。


## 九、出包现状（2026-12-04 18:20 核对）

三个地方各是什么，别混：

| 位置 | 有没有 | 能不能装 |
|---|---|---|
| `D:\whalebox\dist\whalebox-0.1.12-arm64.apk` | 有，83.5MB | **能**，release 签名 `dc90ec19…cbd7c2`，sha256 `1553D851…9742F` |
| GitHub Actions artifact `whalebox-apk-arm64-2120` | 有，88.1MB ×2 | **不能**，是 debug 签名（缺 Secrets 时 workflow 自己打的 warning：`未配置 KEYSTORE_BASE64，本次将退回 debug 签名，产物不可分发`） |
| GitHub Release（ci-latest） | **没有** | —— `Publish Release` job 在「校验产物（拒绝 debug 签名的包）」处按设计拒绝 |

Actions 现状（`EchoRum66/whalebox-build`）：

```
CI              success    2026-12-04T07:45Z（922fca9，concurrency 改成按 sha 之后稳定绿）
Android APK     success    同上，artifact 名字带 2120，说明 versionCode 已改对
Publish Release failure    只在 tag / dispatch 触发时跑，卡在 debug 签名校验
releases        none
```

### 待办（只差这一步）

在 `whalebox-build` 配 4 个 Secrets，然后推 `v*` tag 或手动 dispatch 勾 `release=true`：

```
KEYSTORE_BASE64     base64 -w0 android/ 下那个 keystore 的单行输出
KEYSTORE_PASSWORD   android/key.properties 的 storePassword
KEY_ALIAS           android/key.properties 的 keyAlias
KEY_PASSWORD        android/key.properties 的 keyPassword
```

当前这台机器只有 Windows 凭据管理器里的 git 推送凭据，没有写 repo secrets 的权限，
所以这一步要么在网页上配，要么给一个有 `repo` scope 的 token / 用 `gh auth login` 登一次。

### 远端 tag 现状

```
v0.1.12       workflow 修好之前打的，那次 run 无效（YAML 重复 push: 键）
v0.1.12-r2    修好后打的，build 成功、Release 被 debug 签名校验拦下
```

`v0.1.12` 要清掉的话得手动 `git push --delete origin v0.1.12`（沙箱不允许代删远端 ref）。


## 十、ci-latest Release 已出（2026-12-04 19:50 核对）

Secrets 由用户在 18:2x 配好后，Release 链路通了，但中间又挖出两个真 bug，都修了：

| 现象 | 根因 | 修法 |
|---|---|---|
| 包能出，但 versionCode 是 **4120** 不是 2120 | `build-apk.sh` 用 `--split-per-abi`，AGP 给 arm64 包加 +2000 偏移（2120+2000） | 加 `--no-split`，CI 出单包；`version-code.sh` 的超时戳路径保留给本机 |
| 包能出，但签名每次都不一样（先 `cf5408…`、又 `ad6200…`） | CI 写的 `storeFile=../app/whalebox.keystore`，而 `app/build.gradle.kts` 用 `rootProject.file(storeFile)` 解析（rootProject 是 `android/`）→ 落到 `<repo>/app/…`（不存在）→ `hasReleaseKeystore=false` → 整体退回 **debug 签名**（CI 每次新建 debug keystore，所以指纹每次都变） | keystore 解到 `android/whalebox.jks`，`storeFile=whalebox.jks`（与本地 key.properties 一致） |
| `Publish Release` 步骤报错但看不到原因 | softprops/action-gh-release 在 `ci-latest` 已存在时失败 | 改用 `gh` CLI：存在则删旧附件→上传→改标题，不存在则创建 |

### 现在 ci-latest 里的东西（已下载逐项校验）

```
Release   WhaleBox ci-latest（build 19）
asset     app-release.apk            83.5 MB
          sha256 872A9EF76BF612AB73B1FBD920EA5BBF06B16E2B04A06882EE6DD9B45D8EF0A8
          versionCode 2120 / versionName 0.1.12   ✅
          signer SHA-256 dc90ec19…cbd7c2          ✅（与恒定证书一致）
          native-code  arm64-v8a / armeabi-v7a / x86_64
```

### 遗留两件

1. **Release 里还挂着一个旧包** `app-arm64-v8a-release.apk`（52.5MB，versionCode 4120，签名 `cf5408…`）。
   是「清旧附件」那版 workflow 生效之前传上去的。删它一条命令：

   ```
   gh release delete-asset ci-latest app-arm64-v8a-release.apk -y
   ```

   之后每次成功的构建都会自动清空 ci-latest 再上传，不会再堆。

2. **r8 / r9 两次 `Build arm64 APK` 失败**（r7 同一个 build step 是成功的）：
   失败点都在第 13 步，代码与 r7 无差异（r8/r9 只改了 release job），判为 runner 侧抖动（Gradle/磁盘/网络）。
   要看具体原因得取日志（需要 token）：

   ```
   gh run view <run-id> --log-failed
   ```

   `gh run list --limit 5` 能查 id。


## 十一、CI 网络问题收口（r8/r9 的真实原因）

用户拉到日志后确认：r8/r9 不是代码问题，是 runner 拉不到插件：

```
Error resolving plugin [id: 'dev.flutter.flutter-plugin-loader']
Repository Gradle Central Plugin Repository is disabled due to earlier error
Gradle threw an error while downloading artifacts from the network
```

两条修法都加了，但第一条第一版写错了，本地复现出来才改对：

| 尝试 | 结果 | 原因 |
|---|---|---|
| init.gradle 里用 `allprojects { repositories { maven … } }` | 直接失败 | `RepositoriesMode.PREFER_SETTINGS`：往项目层加仓库会被拒，报 `repository 'maven' was added by project`。本地 ``gradlew --init-script … help --offline`` 一次就复现 |
| 改成只加 settings 层：`beforeSettings { settings.pluginManagement.repositories {…}; settings.dependencyResolutionManagement.repositories {…} }` | 通过 | 插件与依赖都在 settings 层解析，与 `settings.gradle.kts` 的优先模式一致 |

镜像用阿里云三条：`gradle-plugin` / `public` / `google`，官方仓库留作兜底。
另外构建步骤套了 `nick-fields/retry@v3`（`max_attempts: 3`、`timeout_minutes: 45`），网络抖动不用再人肉重推 tag。

### 最终 ci-latest（build 26，已下载逐项校验）

```
Release   WhaleBox ci-latest（build 26）
asset     app-release.apk            83.5 MB
          sha256 A52C9A409861C6F9F7896D00110347413845A0A59CD1E6B315C6BD1571BAAA26
          versionCode 2120 / versionName 0.1.12      ✅
          signer SHA-256 dc90ec19…cbd7c2             ✅
release 里只有这一个 apk + apk-sha256.txt（旧包已清）
```

地址：`https://github.com/EchoRum66/whalebox-build/releases/tag/ci-latest`


## 十二、模拟器验证（2026-12-04 21:00–21:45，emulator-5554 / Android 15 / x86_64）

包：0.1.12+2120（`dumpsys package` 核对）。截图在 `docs/verify/0.1.12/`。

### 12.1 酒馆六项

| 项 | 结果 | 证据 |
|---|---|---|
| 快捷回复是独立页，不是底部面板 | ✅ | `tavern-quick-replies.png`：「快速回复」+ 返回 + 空态（圆底图标 +「还没有快速回复」+ 说明 +「加一条」）；加/改/删的对话框未截到（模拟器输入事件不稳） |
| 胶囊用 CapsuleChoiceChip / SheetCard | ✅ | `tavern-tray.png`：「掷骰」「管理」两颗圆角胶囊；`tavern-dice-panel.png`：骰面行 d4…d100（d20 选中白底）+ SheetCard 包着结果 |
| 继续/重生成走引擎侧指令常量，业务层看不到中文指令串 | ✅（静态） | `tavern_chat_page.dart` 里已无指令文本，全部走 `TavernEngineOps.continueReply/regenerate/impersonate.instruction`；运行时没点「接着写」（要先有一条 assistant 回复且配 Key） |
| 掷骰面板与 dsh-go 一致 | ✅ | `tavern-dice-panel.png` 面板结构；`tavern-dice-result.png` 掷出 `17`、按钮变「再掷一次 / 放进输入框」；`tavern-dice-into-composer.png` 输入框得到 `🎲 1d20 掷出 17` |
| 点胶囊/掷骰有轻震动 | ⚠️ 未验 | `Feel.tick()` / `Feel.tap()` 代码已接（托盘胶囊、删除、掷骰落定），模拟器没有振子，体感要真机 |
| 未实现项在界面上标「未实现」 | ✅ | `tavern-dice-panel.png` 底部：「这里的掷骰只在本机进行：结果不会记进会话，也不能事后重查。」「全部」面板底部那行（卡脚本按钮 / 群聊成员 / 导演建议 / ST 导入）未截到 |

### 12.2 市场状态条

**未验**。面板打开后点「插件市场」几次都没跳转（input tap 落在 WebView 合成层上被吞），没拿到页面截图。
代码侧 0.1.10 实测过 `/dsh-market/api/v1/capabilities` 与 `updates/summary` 都是 200，这一轮没能复现页面。

### 12.3 悬浮条六步

**沿用 0.1.11 的验证结果**（`shots/sw.png`、`t1`、`t2`、`sx`、`sz`：显示 / 暂停 / 继续 / 停止 / 设置页同步）。
0.1.12 没有改动悬浮条代码（只在 0.1.12 加了 DshIcons 字体、改了酒馆），本轮没重跑。
**拖动 / 折叠成球 / 贴边**依旧未验——`adb input swipe` 触发不了「长按→拖动」。

### 12.4 引擎版本显示

✅ `设置页 → 账号卡`：「本机引擎 · 运行中 · **DSH 未知**」。
本轮用带 cookie 的方式直接探对端，确认 `/api/version` 与 `/api/health` 在**本机这版 dsh 上是 404**（不是 401）：

```
GET http://127.0.0.1:3099/?token=…        -> 200，拿到 cookie dsh-auth-…
GET http://127.0.0.1:3099/api/version     -> 404
GET http://127.0.0.1:3099/api/health      -> 404
```

所以「未知」是真实结果，不是读失败兜底写错。

### 12.5 remote：对端造出来了，但直连在 UI 上不可达

**造对端（成功）**：

```
dsh --profile remote-test --port 3099 --no-open
  -> dsh web: http://127.0.0.1:3099/?token=oqk1…
  -> GET /?token=… -> 200（拿到 dsh-auth cookie）
```

`remote-test` profile 是复制 `profiles/web`（跳过 node_modules，用目录联接指回 web 的 node_modules）+ 改 package.json 的 name，第一次起时包 manifest 带了 BOM 导致 `Unexpected token '﻿'`，用 UTF-8(no BOM) 重写后正常。

**手机侧连不上，两个原因都踩了**：

1. 模拟器里的 `127.0.0.1` 是它自己，不是宿主。要 `adb reverse tcp:3080 tcp:3080` / `tcp:3099 tcp:3099`，**reboot 后映射会丢**——之前看到的 `ERR_CONNECTION_REFUSED` 就是这个，不是引擎没起。
2. 补上 reverse 后网页正常（`web-session-loaded.png`：Greeting 会话、Turn usage、输入框、拍照/扫码入口），但**鲸盒没有「局域网直连」的添加入口**：主机页只有「扫码添加电脑」和「添加 SSH 主机」，代码里 `kind: 'lan'` 只能由配对页或 prefs 注入创建。

**prefs 注入也走不通**：手工往 `FlutterSharedPreferences.xml` 写 `wbx.hostsJson`（一条 lan 主机指向 3099）后，
App 启动会把它覆盖掉（读不到就写回空），试了两轮，主机页始终只显示原有的 localhost/本机两条。

**因此这几项未验**：

- 握手字段交换（protocolVersion / capabilities / minPeerVersion）——直连走 WebView 加载，根本不经过 remote 协议；DSH Remote 才握手，而电脑端没有 DSH Remote 服务（`dsh` 只有 web/tui/headless profile，没有 remote 宿主）
- 版本协商降级（把对端版本报低）——同上，没有协议通道
- 拔掉对端后的「检查更新」/ 重连提示——同上

**这是一个产品缺口，不是环境问题**：验收标准里写的「主机页添加局域网直连 → http://IP:端口」，界面上没有这个入口。
要验 remote，要么补一个「手动输入地址」的添加方式（HostsPage 加一行 + `RemoteHost(kind: 'lan')`），要么等电脑端 DSH Remote 可用。

### 12.6 本轮模拟器环境记录

```
本机 dsh 3080（web profile）与 3099（remote-test）同时在跑；
模拟器上 SystemUI / Pixel Launcher 反复 ANR（EGL app_time_stats avg 2.1s，max 20s），
hide_error_dialogs 挡不住 SystemUI，只能用 pkill com.android.systemui 或冷启动恢复；
input tap 在网页/Flutter 合成层上偶发被吞，同一个坐标有时生效有时不生效 —— 这也是「插件市场」没点进去的原因。
真机项（拍照、扫码、触感、悬浮条拖动）留给手机端。
```

