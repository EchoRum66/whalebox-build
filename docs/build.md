# WhaleBox 构建手册

工程：`D:\whalebox`（纯英文路径，禁止放到含中文/空格的目录）。
包名 `io.github.echorum66.whalebox`，应用名 `WhaleBox`。
工具链：Flutter 3.50.1、JDK 17（`D:\jdk\jdk-17`）、Android SDK（`D:\android_sdk`，platform-36 / build-tools 36.0.0）。

---

## 1. 日常出包（push 到 main 自动跑）

推 `main` 即触发 `.github/workflows/android.yml`，产出**只有 arm64**：

- 目标平台：`--target-platform android-arm64` + `--split-per-abi`，产物 `app-arm64-v8a-release.apk`
- 耗时约 **25 分钟**（首次无 rootfs 缓存时）。其中 rootfs 构建约 20 分钟，APK 编译 3–5 分钟
- 结果只上传为 workflow artifact（保留 14 天），**不创建 Release**
- 若仓库没有配置签名 Secrets，会打印 warning 并退回 debug 签名——产物可用于自测，不可分发

命中 rootfs 缓存后，整体约 6–10 分钟。

`tooling/build-apk.sh` 在本地的等价调用：

```bash
tooling/build-apk.sh --build-name 0.1.0 --release
# 产物: build/app/outputs/flutter-apk/app-arm64-v8a-release.apk
# 副本: build/dist/app-arm64-v8a-release.apk
# 哈希: build/apk-sha256.txt
```

versionCode 由 `tooling/version-code.sh` 生成：**当前 UTC 时间距 2026-01-01 的分钟数**。它单调递增、与 CI/本地时区无关，同一分钟内重复构建得到同一个值（可复现）。

---

## 2. 手动出 Release

Actions → `Android APK` → Run workflow → 勾选 `release` → Run。

- 只有 `workflow_dispatch` + `release: true` 才会进 `release` job；push 到 main 永远不会写 Release
- `release` job 使用 `contents: write` 权限，`build` job 只有 `contents: read`
- 上传前会检查产物文件名，出现 `*-debug.apk` 直接失败（防止把 debug 签名包发出去）
- Release 的 tag 形如 `whalebox-build-<run_number>`，附件为 APK + `apk-sha256.txt`

命令行等价：

```bash
gh workflow run android.yml -f release=true
gh run watch
```

---

## 3. 本地迭代（WSL2 + Ubuntu 24.04）

CI 是 Ubuntu 24.04，本地要对齐就在 WSL2 里用同版本发行版，而不是 Git Bash。原因：`tar --numeric-owner`、`chmod`、`sha256sum` 的语义在 Windows 侧不一致，rootfs 里的权限位会被打乱。

**路径纪律（踩过的坑，别重复）：**

- 仓库**不能**放在 `/mnt/d/...` —— 跨 9p/virtiofs 的 I/O 极慢，rootfs 解包能从 20 分钟变成 1 小时；且 `/mnt` 下无法可靠保留 Linux 权限位与符号链接
- 仓库路径**不能**含中文、空格：`~/whalebox` 可以，`~/项目/鲸盒` 不行
- 推荐：`\\wsl$\Ubuntu-24.04\home\<user>\whalebox`，在 WSL 内是 `/home/<user>/whalebox`

```bash
# 在 WSL 内
cd ~/whalebox
sudo apt-get update
sudo apt-get install -y curl jq unzip xz-utils file git

# Android SDK / JDK 走 Linux 原生安装（不要复用 Windows 的 D:\android_sdk）
export JAVA_HOME=/usr/lib/jvm/java-17-openjdk-amd64
export ANDROID_SDK_ROOT=$HOME/android-sdk
export ANDROID_NDK_HOME=$ANDROID_SDK_ROOT/ndk/28.2.13676358
export PATH="$ANDROID_SDK_ROOT/cmdline-tools/latest/bin:$ANDROID_SDK_ROOT/platform-tools:$PATH"

sdkmanager --install "platforms;android-36" "build-tools;36.0.0" "cmake;3.22.1" "ndk;28.2.13676358"

flutter pub get
tooling/build-apk.sh --build-name 0.1.0 --release
```

Windows 侧构建（`D:\whalebox`）只适合快速跑 `flutter analyze` / `flutter test`，不要用来验证 rootfs 或签名链路。

---

## 4. 模拟器 x64 包

模拟器是 x86_64，日常的 arm64 包装不上。验证 UI 时单独出 x64 包：

```bash
tooling/build-apk.sh --emu --build-name 0.1.0
# 产物: build/app/outputs/flutter-apk/app-x64-release.apk
```

- `--emu` 只改 `--target-platform android-x64`，其余流程一致
- **x64 包仅用于模拟器验证，永远不进 Release**（CI 里也没有对应 job）
- 装到模拟器：`adb install -r build/dist/app-x64-release.apk`

---

## 5. 签名密钥管理

密钥**不进仓库**。仓库里只有：`android/key.properties`（模板产物，git 忽略）与 `android/app/whalebox.keystore`（git 忽略）。

### 本地生成

```bash
# 交互输入密码（不回显）
tooling/gen-keystore.sh

# 或走环境变量
WHALEBOX_KEYSTORE_PASSWORD='你的密码' tooling/gen-keystore.sh

# Windows
pwsh -File tooling/gen-keystore.ps1
```

生成 `android/app/whalebox.keystore`（RSA 2048，validity 10000 天，alias `whalebox`）和 `android/key.properties`。

已存在时脚本**拒绝覆盖**——覆盖会让已发布版本无法增量升级，只能卸载重装。确实要从零开始才用 `--force` / `-Force`。

### CI 侧 Secrets

| Secret | 内容 |
| --- | --- |
| `KEYSTORE_BASE64` | `base64 -w0 android/app/whalebox.keystore` 的**单行**结果 |
| `KEYSTORE_PASSWORD` | keystore 密码 |
| `KEY_ALIAS` | `whalebox` |
| `KEY_PASSWORD` | key 密码（PKCS12 下与 keystore 密码相同） |

workflow 的「解码签名密钥」步骤会写回 `android/app/whalebox.keystore` 与 `android/key.properties`，并在 `chmod 600` 后就地使用。缺失 `KEYSTORE_BASE64` 时打 warning、输出 `signed=false`、退回 debug 签名，不中断构建。

`*.keystore`、`*.jks`、`android/key.properties`、`runtime/rootfs/`、`build/`、`.dart_tool/` 均在 `.gitignore` 中。

---

## 6. 缓存命中判定

rootfs 缓存 key：

```
whalebox-rootfs-v1-${{ hashFiles('runtime/pins.json', 'runtime/locks/**') }}
```

| 现象 | 含义 | 处置 |
| --- | --- | --- |
| 日志出现 `Cache restored successfully` / `cache-hit: true` | 命中，跳过 build-runtime | 正常 |
| `cache-hit: false` + 跑 build-runtime | 未命中，重建并回写 | 正常（首次或 pins 变更） |
| 每次都不命中 | `pins.json` 或 `locks/` 被频繁改动，或 key 前缀被改 | 检查是否有步骤在改这两个路径 |
| 命中了但产物是错的 | 缓存里是旧 rootfs | 改 key 前缀 `v1` → `v2`，或 `--force` 重建后提交锁文件 |

`actions/cache/save` 位于 build-runtime 之后、`flutter build apk` 之前，因此 APK 编译失败不会丢掉 rootfs 的 20 分钟成果。

---

## 7. rootfs 重建

```bash
tooling/build-runtime.sh           # 幂等：stamp 与 pins 一致即跳过
tooling/build-runtime.sh --force   # 强制重建
```

- 读 `runtime/pins.json`，`sha256` 不匹配时**非 0 退出**（这是真实错误，需要人工处理）
- 前置条件缺失（占位 URL、无网络、缺 curl/wget/sha256sum、pins 缺字段）时打印 `[skip] 原因…` 并**以 0 退出**，不让 CI 卡死
- 下载缓存在 `runtime/cache/`，解包先落 `runtime/.rootfs.new` 再原子替换，不会留下半成品
- 结束打印 `du -sh runtime/rootfs`

依赖腐化的处理（termux 删掉旧 proot 怎么办）见 [`runtime/README.md`](../runtime/README.md)。

---

## 8. 常见失败处置

| 失败 | 原因 | 处置 |
| --- | --- | --- |
| `未发现 android/key.properties` warning + debug 包 | 未配置签名 | 本地跑 `gen-keystore.sh`；CI 配 4 个 Secrets |
| `keystore 解码为空` | `KEYSTORE_BASE64` 带换行/被截断 | 用 `base64 -w0` 重新生成；Secrets 里只能是一行 |
| Gradle `Keystore was tampered with` / `Failed to read key` | 密码或 alias 与 keystore 不匹配 | 核对 `KEYSTORE_PASSWORD` / `KEY_ALIAS` / `KEY_PASSWORD` |
| `No usable Android SDK` / `sdkmanager: command not found` | cmdline-tools 缺失或路径不对 | 确认 `$ANDROID_SDK_ROOT/cmdline-tools/*/bin/sdkmanager` 存在 |
| `NDK not configured` | `ANDROID_NDK_HOME` 未指向具体版本 | 设 `$ANDROID_SDK_ROOT/ndk/28.2.13676358` |
| `No space left on device` | runner 磁盘不足 | 检查「释放磁盘并记录 df -h」步骤是否生效；必要时加删 `/opt/hostedtoolcache` |
| rootfs 步骤总是 `[skip]` | `pins.json` 还是 `example.invalid` 占位 | 替换真实 url + sha256，见 `runtime/README.md` |
| `保存 rootfs 缓存` 步骤 warning `Path does not exist` | 命中上面的 `[skip]`，`runtime/rootfs` 未生成 | 正常，该 step 已 `continue-on-error`，不阻塞构建；替换真实 pins 后消失 |
| `sha256 不匹配` | 上游重新打包 / 下载被 CDN 缓存污染 | 删 `runtime/cache` 对应文件重下；仍不符则核对上游是否改包 |
| `flutter analyze` 在 CI 红、本地绿 | 版本或 pub 缓存不一致 | 检查 workflow 里 pin 的 Flutter 版本与本地 `flutter --version` |
| `versionCode` 过小导致安装失败 | 设备上已有更高 versionCode 的包 | 用 `adb uninstall io.github.echorum66.whalebox` 后重装；不要手改 version code 规则 |
| arm64 包装到模拟器失败 | ABI 不匹配（模拟器是 x86_64） | 用 `--emu` 出 x64 包 |

---

## 9. 文件职责速查

| 文件 | 作用 |
| --- | --- |
| `tooling/build-apk.sh` | 本地/CI 统一出包入口，默认 arm64 |
| `tooling/version-code.sh` | versionCode 生成（UTC 分钟数） |
| `tooling/gen-keystore.sh` / `.ps1` | 生成 keystore 与 key.properties |
| `tooling/build-runtime.sh` | rootfs/proot 下载、校验、解包 |
| `runtime/pins.json` | 版本与 sha256 唯一真源 |
| `.github/workflows/android.yml` | 出包 + 条件 Release |
| `.github/workflows/ci.yml` | PR/push 的 analyze + test，不碰设备、不上传、不发版 |

---

## 本机（Windows）构建必须设的环境变量

中文用户目录会让部分插件的 CMake/ninja 直接失败（实测：`jni` 插件报
`FindFirstFileExA(c:/users/???/appdata/local/pub/cache/...) : ?????????`，
因为 `C:\Users\陈玺宇\...` 里的非 ASCII 路径被 ninja 的 ANSI API 吃掉）。
把 pub 缓存挪到纯英文路径即可，工程目录本身也必须在英文路径下：

```powershell
$env:PUB_CACHE       = 'D:\pubcache'
$env:JAVA_HOME       = 'D:\jdk\jdk-17'
$env:ANDROID_HOME    = 'D:\android_sdk'
$env:ANDROID_SDK_ROOT= 'D:\android_sdk'
```

换 PUB_CACHE 后要重新 `flutter pub get`（会重新下载一遍依赖，约几分钟）。

## `android/gradle.properties` 里那几行不是随便加的

| 行 | 为什么 |
| --- | --- |
| `org.gradle.daemon=false` | 受限环境下 Gradle daemon 的 `DefaultFileLockContentionHandler.reservePort` 会一直重试，构建挂死且 CPU 不动 |
| `org.gradle.parallel=false` | 与下面一条配合，避免多模块并发写 cacheable 目录 |
| `kotlin.incremental=false` | 否则偶发 `Could not close incremental caches ... class-fq-name-to-source.tab`，整个包出不来 |
| `org.gradle.jvmargs=-Xmx3G` | 模板默认 8G，本机开模拟器 + IDE 时会压到交换区 |

CI（Linux runner）可以把 daemon/parallel/incremental 打开换速度。

## `android/app/build.gradle.kts` 里的三处「必须有」

1. `isCoreLibraryDesugaringEnabled = true` + `desugar_jdk_libs`：
   `flutter_local_notifications` 的 AAR 元数据检查会直接拒绝没有 desugaring 的构建。
2. `ndk { abiFilters }` 跟住 `-Ptarget-platform`：插件的 CMake 默认编全部 ABI，
   时间翻倍且任一 ABI 失败就整包失败。日常只出 arm64。
3. `lint { checkReleaseBuilds = false }`：JDK 17 + AGP 9.3.1 下 `lintVitalRelease`
   会抛 `RuntimeException`（LintDriver），静态检查交给 CI 单独跑。

## 构建挂住时先做什么

`flutter build` 没输出、`java` 进程 CPU 不再增长时：

```powershell
Get-CimInstance Win32_Process -Filter "Name='dart.exe'" |
  Where-Object { $_.CommandLine -match 'whalebox' } |
  Select-Object ProcessId, CommandLine
```

常见原因是残留的 `flutter gen-l10n` / 上一次 `flutter assemble` 进程占着
`.dart_tool` 的锁。确认后杀掉再重跑，通常立刻通过。**不要**直接删 `build/`
（那会把 Gradle 的增量成果一起丢掉，下次要重编 7 分钟）。

---

## 正式密钥（2026-12-03 建立）

| 项 | 值 |
| --- | --- |
| 证书 DN | `CN=WhaleBox, OU=Dev, O=EchoRum66, L=Local, ST=Local, C=CN` |
| 证书 SHA-256 | `DC:90:EC:19:38:AC:F2:50:17:6A:20:61:37:F3:99:53:18:BB:42:13:BA:8B:7F:E2:14:0B:13:BA:17:CB:D7:C2` |
| 证书 SHA-1 | `31:2C:22:E4:5F:94:C5:12:BA:55:5D:16:5F:7C:AC:78:1E:E8:B7:48` |
| alias | `whalebox` |
| keystore | `android/whalebox.jks`（PKCS12，.gitignore 已覆盖 `*.jks`） |
| 签名方案 | APK Signature Scheme v2（minSdk 24 起够用；v1/v3 未启用） |

**这个指纹是版本升级的锚点**：以后任何一次出包，`apksigner verify --print-certs` 的 SHA-256 必须还是这一串，否则老用户装不上（只能卸载重装、数据全丢）。

首包：

- `dist/whalebox-0.1.0-arm64.apk` · 33.8 MB · SHA256 `6E3F78776EDD581DB38D175391E82D56080BA1F6607AE0427E1C168C1A428CAD`

> 密码与 keystore 副本请自己留档（密码管理器 + U 盘/网盘）。仓库里不放密码。
