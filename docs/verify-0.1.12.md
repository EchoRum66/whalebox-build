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
