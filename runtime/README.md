# runtime —— rootfs / proot 供应链

本目录描述 WhaleBox 内置 Linux 运行时的**版本真源**和构建产物位置。CI 只缓存产物，不缓存推导过程。

```
runtime/
├── pins.json      # 唯一真源：proot / rootfs / alpine 的 version + url + sha256，以及依赖清单
├── locks/         # 锁文件（参与 rootfs 缓存 key 的 hash；内容变更即视为需要重建）
├── patches/       # 对 rootfs 的补丁（打补丁的步骤由 build-runtime.sh 后续扩展）
├── cache/         # 下载缓存（git 忽略，可随时删除）
└── rootfs/        # 解包后的 rootfs（git 忽略，CI 缓存对象，约 1–2G）
```

## pins.json 里的占位必须替换

初始 `pins.json` 的 `url` 全部是 `https://example.invalid/...`，`sha256` 全是重复字符。
这是**故意**的：`tooling/build-runtime.sh` 检测到占位地址会打印 `[skip]` 并以 **0** 退出，保证 CI 不会被假地址卡死。要真正启用 rootfs 构建，必须：

1. 找到可用的 proot 预编译包与目标发行版 rootfs（arm64）下载地址；
2. 把它们写进 `pins.json` 的 `url`；
3. 用 `sha256sum <file>` 算出**真实** sha256 填进 `sha256`；
4. 本地跑一次 `tooling/build-runtime.sh --force`，确认 `runtime/rootfs/` 生成且 `du -sh` 正常；
5. 提交 `pins.json`（rootfs 本体不进仓库，靠 CI 缓存）。

## 依赖腐化：termux 删除旧 proot 会导致构建失败

这是本目录最需要记住的一条。

`proot` 的上游是 termux/termux-packages。他们的构建产物**不保证长期保留**：旧版本二进制会随着编译脚本更新而被从制品仓库里清掉。一旦我们 pin 的那个 `proot` 版本被删除，下载地址会直接 404，表现为：

- CI 里 `[skip] 下载 proot 失败（网络不可用或 URL 失效）`，rootfs 缓存永远不更新；
- 更糟的情况：缓存命中旧 rootfs，但本地重建时失败，导致「CI 能过、本地不能过」的不对称。

**处置方式（固定流程）：**

1. 查 termux 当前仍在提供的 proot 版本（`pkg` 索引或 releases 页面）；
2. 在 `runtime/pins.json` 里把 `proot.version` / `proot.url` / `proot.sha256` 一起升级——三者必须同时改，只改版本号不改 URL 等于没改；
3. 若新的 proot 改变了运行时依赖（例如 libandroid-shmem 版本），同步改 `deps` 里对应条目；
4. 在 `runtime/locks/` 里落一个锁文件（例如 `proot-<version>.lock`），使缓存 key 的 hash 变化，强制重建；
5. `tooling/build-runtime.sh --force` 本地重建一次并验证；
6. 提交后等 CI 跑绿，确认新的 rootfs 缓存已保存。

缓存 key 带版本前缀 `whalebox-rootfs-v1-`，如果真的需要整体作废缓存，把前缀改成 `v2` 比删缓存更可控。

## 缓存策略（与 android.yml 对应）

| 阶段 | 行为 |
| --- | --- |
| `actions/cache/restore` | key = `whalebox-rootfs-v1-<hashFiles('runtime/pins.json','runtime/locks/**')>`，paths = `runtime/rootfs` |
| `build-runtime.sh` | 仅当 `cache-hit != 'true'` 时执行 |
| `actions/cache/save` | **紧接在 restore/build 之后、编译 APK 之前**，key 与 restore 相同 |

顺序的原因：rootfs 构建约 20 分钟，APK 编译约 3–5 分钟。把 save 提到 APK 之前，即使 APK 编译失败（Dart 编译错误、Gradle 依赖抖动），这 20 分钟的结果也已经落进缓存，下一次重跑直接命中。

## 本地迭代

```bash
# 强制重建
tooling/build-runtime.sh --force

# 只校验 pins 是否被正确解析（不下载）
jq . runtime/pins.json

# 看当前 rootfs 体积
du -sh runtime/rootfs
```

`runtime/cache/` 可以整个删除，只会导致重新下载；`runtime/rootfs/` 删除等价于下次强制重建。
