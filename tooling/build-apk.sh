#!/usr/bin/env bash
# WhaleBox APK 构建入口。
#
# 默认行为（日常出包）:
#   - 只出 arm64-v8a（--target-platform android-arm64 + --split-per-abi）
#   - release 构建；存在 android/key.properties 时用 release 签名，否则警告并退回 debug 签名
#   - versionCode 由 tooling/version-code.sh 生成，versionName 默认取 pubspec.yaml
#
# 用法:
#   tooling/build-apk.sh [--build-name x.y.z] [--emu] [--release] [--out DIR]
#
#   --build-name x.y.z   覆盖 versionName（默认 pubspec.yaml 的 version 前缀）
#   --emu                改出 x86_64 包（模拟器验证用，不用于分发）
#   --release            显式声明 release 构建（默认即 release）
#   --out DIR            APK 额外复制一份到 DIR（默认 build/dist）
#
# 环境:
#   flutter 必须在 PATH 中；版本号规则见 tooling/version-code.sh。
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
cd "$ROOT"

BUILD_NAME=""
EMU=0
RELEASE=1
SPLIT=1
OUT_DIR="$ROOT/build/dist"

usage() {
  cat <<'USAGE'
用法: tooling/build-apk.sh [选项]

  --build-name x.y.z   覆盖 versionName（默认取 pubspec.yaml 的 version 前缀）
  --emu                构建 x86_64 包（模拟器验证用；默认 android-arm64）
  --release            显式声明 release 构建（默认行为）
  --out DIR            APK 复制到 DIR（默认 build/dist）
  -h, --help           显示本帮助

说明:
  - 默认产物是 split-per-abi 的 arm64-v8a 单包。
  - 存在 android/key.properties 时使用 release 签名；否则警告并退回 debug 签名。
  - versionCode 由 tooling/version-code.sh 生成（UTC 分钟数，单调递增，CI/本地一致）。
USAGE
}

while [ "$#" -gt 0 ]; do
  case "$1" in
    --build-name)
      if [ "$#" -lt 2 ]; then echo "[error] --build-name 缺少取值" >&2; exit 2; fi
      BUILD_NAME="$2"
      shift 2
      ;;
    --build-name=*)
      BUILD_NAME="${1#*=}"
      shift
      ;;
    --emu)
      EMU=1
      shift
      ;;
    --no-split)
      # 出单包（不按 ABI 拆）：拆包时 AGP 会给 arm64 加 +2000 的 versionCode 偏移，
      # 与 pubspec 里写的 +2120 对不上，装回旧包就成了「降级」。CI 走这一支。
      SPLIT=0
      shift
      ;;
    --release)
      RELEASE=1
      shift
      ;;
    --out)
      if [ "$#" -lt 2 ]; then echo "[error] --out 缺少取值" >&2; exit 2; fi
      OUT_DIR="$2"
      shift 2
      ;;
    --out=*)
      OUT_DIR="${1#*=}"
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "[error] 未知参数: $1" >&2
      usage >&2
      exit 2
      ;;
  esac
done

# ---- 1. 仓库根校验 ---------------------------------------------------------
if [ ! -f "$ROOT/pubspec.yaml" ]; then
  echo "[error] 未在仓库根找到 pubspec.yaml（推断根目录为 $ROOT）" >&2
  exit 2
fi

if ! command -v flutter >/dev/null 2>&1; then
  echo "[error] flutter 不在 PATH 中，请先配置 Flutter SDK" >&2
  exit 2
fi

# ---- 2. 版本号 -------------------------------------------------------------
if [ -z "$BUILD_NAME" ]; then
  BUILD_NAME="$(sed -n 's/^version:[[:space:]]*\([^+ ]*\).*/\1/p' pubspec.yaml | head -n 1)"
fi
if [ -z "$BUILD_NAME" ]; then
  BUILD_NAME="0.1.0"
fi

# 优先 bash；MinGit 等只有 sh(->bash) 的环境退回 sh
# CI 里 versionCode 取 pubspec 的 +N（与用户本地安装的包同一条单调序列）；
# 没有显式给的时候仍按 UTC 分钟数生成（本机日常出包）。
if [ -n "${WHALEBOX_VERSION_CODE:-}" ]; then
  VERSION_CODE="$WHALEBOX_VERSION_CODE"
elif command -v bash >/dev/null 2>&1; then
  VERSION_CODE="$(bash "$SCRIPT_DIR/version-code.sh")"
else
  VERSION_CODE="$(sh "$SCRIPT_DIR/version-code.sh")"
fi
if ! printf '%s' "$VERSION_CODE" | grep -qE '^[0-9]+$'; then
  echo "[error] version-code.sh 输出非法: $VERSION_CODE" >&2
  exit 3
fi

# ---- 3. 签名模式 -----------------------------------------------------------
KEY_PROPS="$ROOT/android/key.properties"
KEYSTORE_LOCAL="$ROOT/android/app/whalebox.keystore"
FLAVOR="release"

if [ -f "$KEY_PROPS" ]; then
  echo "[sign] 发现 android/key.properties -> release 签名"
  if ! grep -q '^storeFile=' "$KEY_PROPS"; then
    echo "[sign][warn] android/key.properties 里没有 storeFile=，Gradle 可能回退 debug 签名" >&2
  fi
  if [ ! -f "$KEYSTORE_LOCAL" ]; then
    echo "[sign][warn] android/app/whalebox.keystore 不存在，key.properties 的 storeFile 可能指向别处" >&2
  fi
else
  echo "[sign][warn] 未发现 android/key.properties -> 退回 debug 签名（产物不可分发）" >&2
  echo "[sign][warn] 生成密钥: tooling/gen-keystore.sh；CI 侧请配置 KEYSTORE_BASE64 等 Secrets" >&2
  FLAVOR="debug"
fi

# ---- 4. 目标 ABI -----------------------------------------------------------
if [ "$EMU" -eq 1 ]; then
  TARGET_PLATFORM="android-x64"
  ABI="x64"
  echo "[target] --emu: 构建 x86_64 包（仅模拟器验证，不用于分发）"
else
  TARGET_PLATFORM="android-arm64"
  ABI="arm64-v8a"
  echo "[target] 构建 arm64-v8a 包（日常唯一分发目标）"
fi

echo "[build] name=$BUILD_NAME  number=$VERSION_CODE  flavor=$FLAVOR  platform=$TARGET_PLATFORM"

# ---- 5. 构建 ---------------------------------------------------------------
flutter pub get

# shellcheck disable=SC2086
SPLIT_ARGS=()
if [ "$SPLIT" = "1" ]; then
  SPLIT_ARGS+=(--split-per-abi)
fi

flutter build apk \
  "--$FLAVOR" \
  --target-platform "$TARGET_PLATFORM" \
  "${SPLIT_ARGS[@]}" \
  "--build-name=$BUILD_NAME" \
  "--build-number=$VERSION_CODE"

# ---- 6. 定位产物 -----------------------------------------------------------
APK_DIR="$ROOT/build/app/outputs/flutter-apk"
APK="$APK_DIR/app-$ABI-$FLAVOR.apk"

if [ ! -f "$APK" ]; then
  APK="$(find "$APK_DIR" -maxdepth 1 -type f -name "app-$ABI-*.apk" 2>/dev/null | head -n 1 || true)"
fi

# 单包构建（--no-split）时没有 ABI 后缀
if [ -z "$APK" ] || [ ! -f "$APK" ]; then
  APK="$APK_DIR/app-$FLAVOR.apk"
fi

if [ -z "$APK" ] || [ ! -f "$APK" ]; then
  echo "[error] 未找到 APK，检查目录: $APK_DIR" >&2
  ls -l "$APK_DIR" >&2 || true
  exit 4
fi

# ---- 7. sha256 + 复制到 out ------------------------------------------------
sha256_file() {
  if command -v sha256sum >/dev/null 2>&1; then
    sha256sum "$1" | awk '{print $1}'
  elif command -v shasum >/dev/null 2>&1; then
    shasum -a 256 "$1" | awk '{print $1}'
  else
    echo ''
  fi
}

APK_NAME="$(basename "$APK")"
SHA="$(sha256_file "$APK")"
if [ -z "$SHA" ]; then
  echo "[warn] 环境里没有 sha256sum/shasum，跳过哈希计算" >&2
  SHA="unavailable"
fi

mkdir -p "$ROOT/build" "$OUT_DIR"
if [ "$(cd "$(dirname "$APK")" && pwd)" != "$(cd "$OUT_DIR" && pwd)" ]; then
  cp -f "$APK" "$OUT_DIR/$APK_NAME"
fi

{
  echo "# whalebox apk sha256  generated=$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "# build-name=$BUILD_NAME build-number=$VERSION_CODE target=$TARGET_PLATFORM flavor=$FLAVOR"
  echo "$SHA  $APK_NAME"
} > "$ROOT/build/apk-sha256.txt"

# ---- 8. 汇报 ---------------------------------------------------------------
echo
echo "[done] 产物:"
ls -l "$APK" 2>/dev/null || true
if [ -f "$OUT_DIR/$APK_NAME" ] && [ "$OUT_DIR/$APK_NAME" != "$APK" ]; then
  ls -l "$OUT_DIR/$APK_NAME" 2>/dev/null || true
fi
echo "[done] sha256: $SHA"
echo "[done] 哈希已写入: build/apk-sha256.txt"
echo "[done] 大小: $(du -h "$APK" 2>/dev/null | awk '{print $1}' || echo '?')"

if [ "$EMU" -eq 1 ]; then
  echo "[done] 提醒：--emu 产物仅用于模拟器验证，不要上传 Release。"
fi
if [ "$FLAVOR" = "debug" ]; then
  echo "[done] 提醒：本次为 debug 签名，不能用于应用商店或正式分发。"
fi
