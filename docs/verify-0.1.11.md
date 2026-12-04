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
