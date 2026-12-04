# 鲸盒 0.1.7 验收记录

- 版本：`0.1.7+8`（versionName 0.1.7 / versionCode 8）
- 包名：`io.github.echorum66.whalebox`
- 证书 SHA-256：`DC:90:EC:19:38:AC:F2:50:17:6A:20:61:37:F3:99:53:18:BB:42:13:BA:8B:7F:E2:14:0B:13:BA:17:CB:D7:C2`（apksigner 校验一致，老用户可覆盖安装）
- 产物：`artifacts/whalebox-0.1.7-arm64.apk`（49,155,449 字节，sha256 `F39D933EE0786FD4E047154D4AC1CA634F3684CE8026A05BE8808E560AE48D4D`）
- 验证环境：官方 AVD `sdk gphone64 x86 64`（Android 15 / API 35），x64 release 包；**未用 MuMu / 雷电**
- 验证方式：`adb install -r` + 逐屏截图 + `dumpsys` 取证。模拟器上 `input tap` 对 Flutter 无效（只产生 DOWN 不产生 MOVE），点击一律用 `input swipe x y x+1 y+1 80` 代替

## 十项对照

| # | 要求 | 结果 | 证据 |
|---|---|---|---|
| 1 | 引导三屏（欢迎 / 选方式 / 权限勾选），账号余额不入引导 | 通过 | `v17-01-welcome.png`、`v17-02-mode.png`、`v17-03-permission.png` |
| 2 | 登录两种：网页登录 + API Key，存 secure storage | 通过（UI 与存储路径） | `v17-08-settings.png` 账号卡下两个按钮；`v17-16-model.png` |
| 3 | 五项权限走系统弹窗、拒绝回弹并提示、启动校正 | 通过 | `v17-20-permission-dialog.png`（系统弹窗「Allow 鲸盒 to take pictures…」）、`v17-21-permission-denied.png`（开关回弹 + SnackBar「相机：尚未授权…去系统设置」） |
| 4 | 无障碍注册，系统列表出现「鲸盒」 | 通过 | `v17-14-accessibility.png`：系统设置 → 无障碍 → Downloaded apps → **鲸盒手机操控**；`dumpsys package` 显示 `.WhaleAccessibilityService` + `BIND_ACCESSIBILITY_SERVICE` |
| 5 | 入口按钮：网页接管左上角；酒馆/主机同款；设置与市场不挂；**不做左下角悬浮** | 通过（原生侧） | 酒馆与主机页左上角均为三条杠 `WhaleEntryButton`（`v17-04-startup-tavern.png`、`v17-12-hosts.png`）；`HomeShell` 已删除左下角悬浮按钮；网页内 JS 接管见「未验」 |
| 6 | 设置页：返回钮 + 大标题 + 搜索 + 账号卡 + 六组 | 通过 | `v17-08-settings.png`（账号卡 + 六组开头）、`v17-09~11`（能力/外观/通用/主机/帮助）、`v17-15-search.png`（搜索「ai」命中 3 项） |
| 7 | 启动时进入（工作 / 酒馆），冷启动按它落点 | 通过 | 引导选「和角色聊天」后 `v17-04-startup-tavern.png`；`am force-stop` 后冷启动仍直接进酒馆 |
| 8 | 每个设置项真实二级页；远程主机页五段；添加 SSH 主机字段齐全 | 通过 | `v17-12-hosts.png`（当前设备卡 / 正在使用卡 / DSH Remote / SSH 主机 / 连接设置，更多在下方）、`v17-13-ssh-host.png`（基本信息 / 登录方式 / DSH / 底部固定双按钮；指纹段在下方）、`v17-16-model.png` |
| 9 | launch token 自动获取，失败才兜底 | 通过（兜底形态） | `v17-07-auth.png`：「自动获取失败 · HTTP 401」+ 原因 + 重试 / 网页登录 / 高级手填 / 设置 / 主机。按总表口径不再在手机拉起 dsh web |
| 10 | 0.1.6 → 0.1.7、versionCode +1、签名不变 | 通过 | `dumpsys package`：versionName=0.1.7 versionCode=8；apksigner SHA-256 一致 |

## 总表逐条状态

- 品牌外观：名称/包名 ✅；adaptive icon 深海底 `#0B1B29` 无 monochrome ✅；内置简体字体 ✅；主色换深海蓝 + 单一鲸蓝 ✅（`WhalePalette`）；线性图标 + 圆角 14 色块 ✅（`WhaleRow` 全量改 outlined，批量替换 17 个文件）；卡片圆角 20 + 组内细分隔线 ✅（`WhaleCard`）；180ms 淡入 + 开关回弹 ✅（`WhaleFadeIn` / `_BouncySwitch`）
- 形态：WebView 装 dsh ✅；原生负责能力桥/设置/主机/市场/酒馆 ✅；无双界面切换 ✅；无宠物 ✅；只 DeepSeek ✅
- 引导与登录：三屏 ✅；余额只在设置 ✅；两路登录 ✅；**不做粘 token 主路径** ✅（入口地址降级为「高级」折叠项）；两个都失败才兜底 ✅
- 权限与能力：六项系统弹窗 ✅；拒绝回弹+去设置 ✅；启动校正 ✅（`resumed` 全量回读）；SAF ✅（file_picker / `ACTION_*_DOCUMENT`）；悬浮窗跳设置 ✅；无障碍注册 ✅；手机操控状态改走 `getEnabledAccessibilityServiceList` ✅
- 入口按钮：网页接管（JS 命中后 postMessage 'bound'，原生不再画兜底）✅；面板四项 ✅；酒馆/主机同款 ✅；设置/市场不挂 ✅；无左下角悬浮 ✅
- 设置页：结构 ✅；六组条目 ✅；能力组按已装插件显示数量 ✅；启动时进入 ✅；每行真实二级页 ✅
- 主机：远程主机页五段 ✅；添加 SSH 主机页字段齐全 ✅；三种连接类型（LAN / SSH 隧道 / DSH Remote 扫码）✅；认证按 cookie 持久化 ✅；不拉起 dsh web ✅
- 插件市场：topic 源 ✅；PluginSource 三实现 ✅；Tab（已安装 / 市场）✅；搜索 + 卡片 + 风险标签 ✅；详情页安装到私有目录（仅 .zip、zip-slip 防护、原子替换）✅；启用/停用/卸载/更新提示 ✅
- 酒馆：角色卡 / 世界书 / 对话 / PNG+JSON 导入导出 ✅（本轮未改，回归通过）
- 回形针：capture 输入拦截 → 原生相机/相册/文件 → 回填；>8MB 先压（maxWidth 1600 / quality 85）✅（代码未改）
- 性能：三个打点仍在（首帧 / 可输入 / 网页可见），诊断页可导出 JSON 诊断包 ✅

## 本轮修掉的真实缺陷

1. **引导页点不动（严重）**：`RootGate` 在偏好未就绪时先建 `HomeShell`，WebView platform view 被销毁后残留一层覆盖，触摸全被吃掉。改为纯 Flutter 的 `_PreparingView`，未 onboarded 不建任何原生视图。
2. **连不上 dsh 时白屏无出口**：新增 `ConnectionErrorView`（重试 / 设置 / 主机），否则用户连改端口的地方都进不去。
3. **认证兜底页没有设置/主机入口**：补两个按钮。
4. **粘 token 是主路径**：改成「自动 → 网页登录 → 高级手填」。
5. **左下角悬浮按钮**：删除，改为网页顶栏原位兜底热区（仅在 JS 未接管时出现）。
6. **设置页返回后键盘自动弹起**：搜索框不再 autofocus，进页面主动 unfocus，点空白收键盘（否则下一次滚动会被输入法当成滑行输入，往搜索框灌字母）。
7. **账号卡状态误报**：401 时显示「需要认证」而不是「运行中」。

## 未验（模拟器验不了，必须真机）

- 拍照：`image_picker` 真实相机路径
- 扫码：`mobile_scanner` + DSH Remote 配对码
- 无障碍服务真正生效后的「手机操控」代点
- SSH 隧道真实连通（需要一台真 SSH 主机）
- 网页内 JS 接管左上角按钮（需要真实 dsh web 在跑；本轮环境 127.0.0.1:3080 只返回 401）
- 回形针注入「拍照 / 扫码」在真实网页附件区的表现
- 通知实际到达通知栏

## 已知遗留

- 401 兜底页内容顶部对齐，下方留白偏多（视觉，不影响功能）
- `ConnectionErrorView` 与 `AuthErrorView` 都挂在 `HomeShell` 的 Stack 上，若同一时刻两者都成立，401 优先

---

# 鲸盒 0.1.11 验收记录

- 版本：`0.1.11+2110`（模拟器 `dumpsys package`：versionCode **2110** / versionName **0.1.11**）
- 包：不推记忆仓（规矩：包走 GitHub Actions / Release）
  - 本地 arm64：`D:\whalebox\dist\whalebox-0.1.11-arm64.apk`（83.2MB，sha256 `3325E01A…952C`）
  - 模拟器验证用的是临时 x64 包（验证后未留存）
- 证书 SHA-256：`DC:90:EC:19:…:D7:C2`（沿用 `android/whalebox.jks`）
- `flutter analyze`：0 error / 0 warning（45 条 info 全是工程既有基线：`package:flutter/material.dart` deprecated 等）

## 一、悬浮条硬搬 dsh-go（本轮主线）

自写的 `PhoneOverlay.kt`（220 行）**已删除**，换成 dsh-go 的 a11y 悬浮条整组：

```
whalebox/a11y/ControlOverlay.kt   2055 行  胶囊 / 卡片 / 球 / 确认卡 / 边缘光束的主控
whalebox/a11y/OverlayCapsule.kt   1506 行  胶囊与卡片形态、拖动与展开动画
whalebox/a11y/OverlayLook.kt       836 行  配色与绘制原语（含 OverlayPalette / OverlayMotion）
whalebox/a11y/OverlayScreen.kt     780 行  后台屏窗口（本轮不启用，保留完整依赖）
whalebox/a11y/OverlayModel.kt      588 行  状态、步骤历史、CapsulePlacement
whalebox/a11y/OverlayBall.kt       587 行  小球形态
whalebox/a11y/EdgeBeam.kt          482 行  屏幕边缘光效
whalebox/a11y/EdgeBeamModel.kt     377 行  光效模型与配色
whalebox/a11y/ScreenFormat.kt      ——     未搬（依赖读树/技能链，见下）
whalebox/a11y/OverlayPrefs.kt       93 行  透明度 / 自动收起 / 边缘光效 / 系统岛 偏好
whalebox/a11y/EdgeSnap.kt          186 行  贴边吸附（dsh-go pet/EdgeSnap.kt 整份）
whalebox/a11y/PetFrameLite.kt      ——      FramePx + PetFrames.windowAt/restOf（真身依赖宠物包）
whalebox/a11y/PhoneShim.kt         适配层  PhoneControl / PhoneRegistry / UserGate / PhoneThoughts /
                                          PromptPresentation / LiveActivity / ThemeAccent / AppStrings 等
whalebox/a11y/StatusOwnership.kt / FoldClock.kt / EventClock.kt(未搬) / OverlayPreviewDecoder.kt
                      / OverlayPreviewQueue.kt / CaptureVisibility.kt
```

**适配做法**：ControlOverlay 原依赖 dsh-go 的「手机操控任务链」（PhoneControl 1355 行 + runtime + skills 共 380 多文件）。
鲸盒没有那条链也不需要，因此按同名同签名写 `PhoneShim.kt`，状态源换成鲸盒自己的 `WhaleTaskControls`：
暂停 / 继续改状态并回报设置页，停止即收起。UI 与动画全部是 dsh-go 原码。

**配色**：`OverlayPalette.island()` 从 dsh-go 的 `#17181D` 灰岛改为鲸盒的深海蓝
（底 `#0B1B29`、浮起 `#1B324B` / `#0E2134`、文字 `#E8EFF8` / `#93A6BC`、hairline/ripple 走鲸蓝 `#9FC3FF`），
强调色仍由 `ThemeAccent.notificationColor()`（鲸蓝 `#2F7CF6`）派生。

**文案**：从 dsh-go `values-zh` 抽出被引用的 59 条 string + 2 组 plurals，落 `res/values/phone_overlay_strings.xml`，
`DSH` 全部改为「鲸盒」；副标题 `overlay_dsh_working` 改「随时可停」。id 资源落 `res/values/ids.xml`（5 个 overlay_action_*）。

**顺带修的两个坑**：
- `A11yKeeper.hasRoot()` 原来在主线程 `exec("which su").waitFor()` **无超时**，已加 400ms 超时 + 结果缓存；
  `runAsRoot` 的 `su` 同样加 3s 超时。这是设置页打开即卡死的隐患。
- `ControlOverlay.openUnlocks()` 原本跳 dsh-go 的 `dshgo://open/phone-unlocks`（鲸盒没有该页），改回启动鲸盒主界面。

## 二、模拟器实机验证（emulator-5554，Android 15，x86_64）

截图存 `D:\whalebox\shots\`（下列编号为最终一轮）。

| 项 | 结果 | 证据 |
|---|---|---|
| 装包与版本 | ✅ | `dumpsys package` versionCode=2110 / versionName=0.1.11 |
| 无障碍服务绑定 | ✅ | `dumpsys accessibility` → `Service[label=鲸盒手机操控…]`；logcat `accessibility service connected` |
| 悬浮条出现 | ✅ | `sw.png`：状态栏下胶囊「鲸盒正在操作 / 随时可停 · 0:22」+ 暂停、停止按钮 |
| 暂停 | ✅ | `t1.png`：主标题变「暂停」，按钮变 ▶，**屏幕四边出现蓝色光效（EdgeBeam 生效）** |
| 继续 / 展开 | ✅ | `t2.png`：显示「已暂停」卡片形态，▶ 继续 + ↶ 停止 |
| 停止 | ✅ | `sx.png`：胶囊收缩为「已停止」，随后自动淡出（`sy.png` 已无窗口） |
| 设置页同步（运行中） | ✅ | `sv.png`/`sz.png`：设置 › 手机操控 › 悬浮条「当前：运行中」 |
| 文案本地化 | ✅ | 全部中文，无 DSH 字样，无日文字形 |
| 拖动 / 折叠成球 / 贴边吸附 | ⚠️ 未验 | `adb input swipe` 只能模拟快速滑动，触发不了长按→拖动；需真机手指操作 |
| 后台屏预览窗 / 系统灵动岛 | ⚠️ 未验 | 鲸盒无后台屏镜像，`LiveActivity.islandShows` 恒 false，按设计不出现 |

## 三、另三件事

### 1. remote 模块独立更新与回滚（子代理完成 + 复核）

- `lib/remote/remote_module_store.dart`（763 行）：`manifest.json` + `module.sha256` + `source.txt` 三件套，
  目录三态 `staging / current / previous`，切换靠目录 rename；`stage()` 四道校验（摘要格式→摘要相符→manifest 可解析→字段合法），
  落盘后重算摘要防截断；`activate()`/`rollback()` 失败都回滚并保留旧包。
- `lib/remote/link_status.dart`：`RemoteFailureKind`（versionTooNew / versionTooOld / handshakeTimeout / authFailed /
  tlsOrCert / networkUnreachable / unknown），三条映射入口（`fromErrorCode` → `fromHostLinkError` → `fromMessage`），
  `HostLinkStatus.failure` + `failedWith()`；`withStep` 进下一步清空旧原因。
- `hosts_page.dart`：建链 30s 超时落 handshakeTimeout；失败卡「标题 → 人话原因 → 技术原文 → 检查更新 + 重试」；
  协议组多一行「remote 模块 版本 · 来源」，面板有检查更新 / 回滚（无 previous 时置灰）。
- **AOT 限制写进注释与 UI**：更新的是运行期配置（协议兼容表 / bootstrap 脚本 / 能力清单），不是 Dart 字节码。
- 自检：`flutter test test\remote` 55 passed，全量 `flutter test` 150 passed。

### 2. 引擎版本改从 `/api/version` 读（子代理完成 + 复核）

- 新增 `lib/core/engine_version.dart`：`EngineVersionController` + `parseEngineVersion`，取数走
  `WebSession.fetchVersionJson()` → `fetchJson('/api/version')`（复用既有 `WhaleMarket` 通道，页面上下文
  `fetch(..., {credentials:'same-origin'})`，带 cookie）。
- 兼容顺序：`version` > `engineVersion` > `data.version` > `data.engine.version`。
- 失败分支全部落「未知」+ 原因（401 未认证 / 404 / 超时 / 响应无版本字段），不崩不白屏；`freshFor=30s` 内存缓存，不轮询。
- 写死的引擎版本已清：`ai_pages.dart` 那句 `DSH $kWhaleBoxVersion` 删掉，`settings_page.dart` 的 `v0.1.7` 改 `v$kWhaleBoxVersion`。
- 实机看到的效果：设置页账号卡「本机引擎 · 运行中 · **DSH 未知**」（401 未认证，符合预期）。
- 自检：`test/core/engine_version_test.dart` 8 passed。

### 3. 酒馆三个小文件（子代理完成 + 复核）

- `lib/pages/tavern/slash/tavern_slash.dart`：5 条斜杠命令，`word/takesText/别名表/tavernSlashOf()` 逐字照搬
  （含「词不认识 / 缺内容 / 不该带内容却带了 → 当普通一行发」三条规则）。
- `lib/pages/tavern/slash/tavern_dice.dart`：`TavernDice`（notation/lowest/highest/copyWith/parse/roll）、
  `TavernRoll`、`tavernRollLine()`（`🎲 2d6+1 掷出 9（3 + 5 + 1）`）。
- `lib/pages/tavern/slash/tavern_quick_replies.dart`：preferences key 仍 `tavern.quickReplies`，
  `_settled` 语义与 set/add/replaceAt/removeAt 全保留。
- `tavern_chat_page.dart` 接入托盘：输入 `/` 列命令胶囊；否则快捷回复行（单击发送 / 长按填入）+ 掷骰面板；
  `_send()` 按源码顺序分派 `/sys /send /continue /regen /imp`；旁白气泡居中斜体。
- 未能照搬：引擎侧掷骰（`TavernRollIntent`）、节点级 `/regen` 撤销、卡脚本按钮 / 群聊成员 / 导演建议、ST 快捷回复导入、触感。
- `flutter analyze lib/pages/tavern`：0 error / 0 warning（5 条 info 为工程基线）。

## 四、未验 / 待办

- 悬浮条**拖动、折叠成球、贴边吸附**：模拟器手势模拟不出来，需真机手动点一遍。
- remote **真握手**：本机没有可连的远端 host（`localhost / DSH Remote · pairing` 是历史残留条目），失败态与分类只能靠单测自证。
- 包推 GitHub：本地无 CI 凭据，按规矩包只走 Actions artifact / `ci-latest` Release；本轮产物在 `dist/`。
- 市场页状态条（dshmarket `可更新 N / 已检查 N`）：需 dsh web 的 web profile 装着 dshmarket 才有数据，本轮未截到。


---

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

