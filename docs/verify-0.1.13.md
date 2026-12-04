# 鲸盒 0.1.13 验收

- 版本：`0.1.13+2130`（`aapt dump badging` 核对：versionCode **2130** / versionName **0.1.13**）
- 包：`D:\whalebox\dist\whalebox-0.1.13-arm64.apk`，83.5 MB，
  sha256 `610FF998771D4C6A4452329916529D09BEE65990E2E376D8B4611F474B247F43`
- 证书 SHA-256：`dc90ec19…cbd7c2`（恒定证书，未变）
- `flutter analyze`：0 error / 0 warning（78 条 info 是工程基线）
- 截图：`docs/verify/0.1.13/`（13a–13g）

## 一、无障碍检测：开了显示未开（已修）

**照 dsh-go 抄的三处**（路径按最新 clone 核对过行号）：

| dsh-go | 内容 | 鲸盒对应 |
|---|---|---|
| `phone/PhoneCore.kt:16` | `enum class A11yState { CONNECTED, ENABLED_NOT_CONNECTED, DISABLED }` | `WhaleAccessibilityService.state()` 返回同名字符串 |
| `phone/PhoneControl.kt:1251` | `a11yState()`：driver 非空 → CONNECTED；`a11yEnabledInSettings()` → ENABLED_NOT_CONNECTED；否则 DISABLED | 同上，`instance != null` 先判 |
| `a11y/PhoneA11yService.kt:222` | `isEnabled()` 读 `ENABLED_ACCESSIBILITY_SERVICES`，按 `:` 拆开比 ComponentName | `WhaleAccessibilityService.isEnabled()` 同一逻辑 |

**额外按任务单第 2 条补的一处**：先读总开关 `Settings.Secure.ACCESSIBILITY_ENABLED`，
为 0 直接判 DISABLED——列表里的残留项不算数，这正是「显示开着但从来没绑定」的来源。

**Dart 侧**：
- `lib/native/phone_control.dart` 的 `status()` 多返回 `state`（connected / enabled_not_connected / disabled）
- `lib/pages/permissions/phone_control_page.dart` 按三态显示：
  `已开启` / `已开启，等待系统绑定` / `未开启`；「防止系统关掉无障碍」那行同步显示 `已绑定 / 未绑定 / 未开启`
- `enabled_not_connected` 时点开关 = 重试（重读状态），不再把用户甩去系统设置
- 每次进页面、每次 `AppLifecycleState.resumed` 都重读（原有 `didChangeAppLifecycleState` 已接）

**实测**：

| 场景 | 结果 | 截图 |
|---|---|---|
| 无障碍没开 | 「未开启」 | `13f-a11y-off.png` |
| `settings put secure …` 开好后回前台 | 「已开启」，开关变蓝，「防止系统关掉无障碍 · 已绑定」 | `13g-a11y-on.png` |

## 二、401 不再叫「获取失败」（已改）

`lib/shell/auth_error_view.dart`：标题 `自动获取失败` → **`服务已就绪，需要认证一次`**，
正文里「登录一次」改成「认证一次」。实测首次进首页就是这一页（`13d-home.png`，`HTTP 401` 徽标在标题下面）。

任务单要求的「首次连接页：剪贴板读带 token 的地址 / 网页登录一次」两件在这一页本来就有
（「重试自动获取」+「网页登录」+「高级：手动填写入口地址」+ 设置/主机出口），本轮只改了措辞，
没有新增第二个页面——避免又出现「两个入口说两套话」。

## 三、初始页照搬 dsh-go（外壳与三屏）

**搬进来的**（`lib/onboarding_ui/`，两文件 400 余行）：

| 文件 | 来源 | 说明 |
|---|---|---|
| `onboarding_scaffold.dart` | `ui/onboarding/onboarding_scaffold.dart`（301 行） | `OnboardingProgress` / `OnboardingStepBar`（120×3dp，gap 6，当前格进场填）/ `OnboardingSwitcher`（24dp 横移淡入）/ `OnboardingHeader` / `OnboardingFact` / 440dp 阅读列、56dp 顶栏、24 边距——数值全部照抄 |
| `backdrop.dart` | `ui/theme/backdrop.dart`（1489 行） | **只取「竖渐变 + 两团光晕」这一层**：真身还带壁纸烘焙、图片纹理、riverpod 帧时钟与 theme pack 联动，引导页用不到。光晕参数照抄（主色 0.34 / 暮紫 0.26） |

**流程与三屏**：`lib/onboarding/onboarding_flow.dart` 改成用 `AppBackdrop` + 56dp 顶栏里的
`OnboardingStepBar`，内容仍是鲸盒的三屏（欢迎 / 怎么用 / 给哪些能力），顺序照 dsh-go
`onboarding_flow.dart` 的 `welcome → runtime → access → apiKey`。

**只换品牌**：鲸鱼 logo、「鲸盒」、标语「把 DeepSeek Harness 装进口袋」、鲸蓝主色；三张卡的副标题改成鲸盒实情
（「不占额外空间 · 需要 dsh web 已在运行」，不是 dsh-go 的 750MB）。

**实测**（首次安装 `pm clear` 后完整走完，中途没弹「获取失败」）：

```
13a-onboard.png   欢迎页：进度条第 1 段 + 鲸鱼 logo + 「开始」
13b-mode.png      怎么用鲸盒：进度条第 2 段 + 本机/远程主机/和角色聊天 三卡 + 「继续」（未选时禁用）
13c-access.png    给鲸盒哪些能力：进度条第 3 段 + 七项权限 + 「开启所选」/「跳过」
13d-home.png      跳过 → 首页（401 页，文案已是「服务已就绪，需要认证一次」）
```

**没搬的**（如实记，不假装做到）：

- `connect_page.dart` / `api_key_page.dart` / `local_install.dart` / `runtime_setup_page.dart` / `setup_progress.dart`
  这五个依赖 dsh-go 的 riverpod 状态层（`state/onboarding_state`、`state/account_state`、`runtime/runtime_state`、
  `runtime/runtime_bridge`、`state/hosts_state`）与 `provider_form_page` / `account_widgets` / `progress_halo` /
  `engine_status` 等二十来个文件，是一整套「App 内跑 PRoot 装引擎」的运行时。
  鲸盒的本机引擎是外部 `dsh web`（不走 App 内安装），把这些搬过来等于搬入一整套用不上的安装器。
  本轮用鲸盒现有能力等价实现：引导三屏不动业务、401 页提供「重试 / 网页登录 / 手填地址」。
- 因此「连接失败停在 connect_page 给原因」这条没有独立页：失败原因在 401 页正文与「高级」里给出。

## 四、构建与发布

```
flutter analyze      0 error / 0 warning
flutter test         158 passed（本轮未加测试，既有全绿）
arm64 APK            83.5 MB / versionCode 2130 / 签名 dc90ec19…
GitHub               已推 EchoRum66/whalebox-build（commit 1e2df23，tag v0.1.13）
ci-latest            由 tag 触发，产物见 https://github.com/EchoRum66/whalebox-build/releases/tag/ci-latest
```

## 五、这一轮没做的（按任务单「只修三件事」）

- 没跑 0.1.12 的十二项验证（任务单明确「停止一切测试」）
- 没改酒馆、悬浮条、市场、remote
- 真机项（触感、相机、扫码）仍留给手机端

## 六、补验：「网页登录」到底能不能用（2026-12-05 02:20）

用户追问后补验的两件事，结论要改一处：

| 问题 | 结论 | 证据 |
|---|---|---|
| 引导走完是否还会弹「获取失败」 | **不会**。冷启动直接落在 401 页，标题是「服务已就绪，需要认证一次」 | `14a-before-login.png` |
| 点「网页登录」是否能真的打开页面 | **不能，点了画面不动** | `14b-web-login.png` 与点击前是同一帧（sha256 相同） |

**原因**（代码 + curl 两路对过）：

```dart
// lib/shell/auth_error_view.dart:167
Future<void> _webLogin(BuildContext context, WidgetRef ref) async {
  final prefs = ref.read(whalePrefsProvider);
  if (prefs == null) return;
  await ref.read(webSessionProvider).loadExternal('${prefs.origin}/?login=1');
}
```

- `?login=1` 不是 dsh web 的登录入口：`curl 'http://127.0.0.1:3080/?login=1'` 与根路径一样返回 **401**。
- 它让主 WebView 重新加载 `origin/?login=1`，加载完仍然 401 → `AuthErrorView` 的显示条件不变 → 用户看到的就是「点了没反应」。

也就是说这个按钮现在是**死按钮**。验收文档原来写「剪贴板 + 手填 + 网页登录本来就在这页」，只证了「有出口」，没证「能用」——这里更正。

**两条修法（下一轮做，本轮不改代码）**：

1. **401 的正解**：「网页登录」改成打开「手填带 token 的地址」（这个输入框已有，只是藏在「高级」里）——dsh web 的认证就是 token 换 cookie，没有别的登录页。
2. 若「网页登录」的本意是 **DeepSeek 账号**（余额 / 模型列表用），应照 dsha 的
   `DeepSeekOAuthNavigation`（白名单只放行 `platform.deepseek.com/dsh/authorize`）开一个独立 WebView 走 OAuth，
   登录态给原生页用；它解决的是账号，**不是** dsh web 的 401，两件事不能混。

## 七、connect_page / api_key_page 到底搬没搬

**没搬。** 鲸盒现在这几页都是自己写的：

| 位置 | 鲸盒现有实现 | 来源 |
|---|---|---|
| 连接主机 | `lib/pages/hosts/hosts_page.dart`（远程主机页）+ `ssh_host_page.dart`（添加 SSH 主机）+ `dsh_pairing_page.dart`（扫码配对） | 鲸盒自写（0.1.7–0.1.11 逐步加的） |
| API Key 登录 | `lib/pages/settings/ai_pages.dart:663` 的 `ApiKeyPage` | 鲸盒自写（0.1.x 早期） |

dsh-go 的 `connect_page.dart`（地址输入 + 测试连接 + 扫码入口**合在一页**）与 `api_key_page.dart`
（输入框 + 粘贴 + 保存 + 校验的成套件）没有搬——上一轮验收第三节「没搬的」里列了这五个文件，
原因写在那一节：它们依赖 dsh-go 的 riverpod 状态层与 `provider_form_page` / `account_widgets` /
`progress_halo` / `engine_status` 二十来个文件，是一整套「App 内跑 PRoot 装引擎」的运行时。

所以严格说：0.1.13 的「初始页照搬」只搬了**外壳与三屏流程**，`connect_page` 与 `api_key_page` 没搬，
鲸盒仍用自己那两套页面。这一点上一轮说清楚了，但「连接主机 / API Key 登录长什么样」没有给出对应文件位置，这里补齐。

