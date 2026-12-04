#!/usr/bin/env bash
# 生成 WhaleBox 的 Android 签名密钥（whalebox.keystore）。
#
# 约定:
#   - keystore 固定放 android/app/whalebox.keystore
#   - key.properties 固定放 android/key.properties（已被 .gitignore 覆盖）
#   - 密码只从环境变量或交互读取，绝不回显、绝不写进仓库
#   - 已存在 keystore 时默认拒绝覆盖（覆盖会导致已发布版本无法升级）
#
# 用法:
#   tooling/gen-keystore.sh            # 交互输入密码
#   WHALEBOX_KEYSTORE_PASSWORD=xxx tooling/gen-keystore.sh   # 环境变量（本地/CI 均可）
#   tooling/gen-keystore.sh --force    # 明确要重建（危险）
#
# 环境变量:
#   WHALEBOX_KEYSTORE_PASSWORD  store 密码（必填，缺失则交互）
#   WHALEBOX_KEY_PASSWORD       key 密码（可选，默认与 store 相同）
#   WHALEBOX_KEY_ALIAS          alias（默认 whalebox）
#   WHALEBOX_KEY_DNAME          dname（默认 CN=WhaleBox, OU=whalebox, O=echorum66, C=CN）
#   JAVA_HOME / KEYTOOL         指定 keytool 位置
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

KS_DIR="$ROOT/android/app"
KS="$KS_DIR/whalebox.keystore"
KEY_PROPS="$ROOT/android/key.properties"
ALIAS="${WHALEBOX_KEY_ALIAS:-whalebox}"
DNAME="${WHALEBOX_KEY_DNAME:-CN=WhaleBox, OU=whalebox, O=echorum66, L=Earth, ST=Earth, C=CN}"
FORCE=0

for arg in "$@"; do
  case "$arg" in
    --force) FORCE=1 ;;
    -h|--help)
      sed -n '2,20p' "$0"
      exit 0
      ;;
    *)
      echo "[error] 未知参数: $arg" >&2
      exit 2
      ;;
  esac
done

# ---- keytool 定位 ----------------------------------------------------------
KEYTOOL_BIN="${KEYTOOL:-}"
if [ -z "$KEYTOOL_BIN" ]; then
  if [ -n "${JAVA_HOME:-}" ] && [ -x "$JAVA_HOME/bin/keytool" ]; then
    KEYTOOL_BIN="$JAVA_HOME/bin/keytool"
  elif [ -n "${JAVA_HOME:-}" ] && [ -x "$JAVA_HOME/bin/keytool.exe" ]; then
    KEYTOOL_BIN="$JAVA_HOME/bin/keytool.exe"
  elif command -v keytool >/dev/null 2>&1; then
    KEYTOOL_BIN="$(command -v keytool)"
  else
    echo "[error] 找不到 keytool，请设置 JAVA_HOME 或 KEYTOOL" >&2
    exit 2
  fi
fi

# ---- 覆盖保护 --------------------------------------------------------------
if [ -f "$KS" ] && [ "$FORCE" -eq 0 ]; then
  echo "[error] $KS 已存在，拒绝覆盖。" >&2
  echo "        覆盖后已发布版本的签名会变，用户无法增量升级。" >&2
  echo "        确认要重建（仅限从未发布过）请加 --force。" >&2
  exit 3
fi

# ---- 密码读取（不回显） ----------------------------------------------------
STORE_PASS="${WHALEBOX_KEYSTORE_PASSWORD:-}"
KEY_PASS="${WHALEBOX_KEY_PASSWORD:-}"

if [ -z "$STORE_PASS" ]; then
  printf '请输入 keystore 密码（输入不回显）: ' >&2
  read -r -s STORE_PASS || true
  printf '\n' >&2
fi

if [ -z "$STORE_PASS" ]; then
  echo "[error] keystore 密码为空" >&2
  exit 2
fi

if [ "${#STORE_PASS}" -lt 6 ]; then
  echo "[error] keystore 密码至少 6 位（keytool 限制）" >&2
  exit 2
fi

if [ -z "$KEY_PASS" ]; then
  KEY_PASS="$STORE_PASS"
fi

if [ "$KEY_PASS" != "$STORE_PASS" ]; then
  echo "[warn] PKCS12 keystore 不支持 store/key 不同密码，key 密码将被忽略" >&2
fi

# ---- 生成 ------------------------------------------------------------------
mkdir -p "$KS_DIR"

echo "[gen] 生成 $KS"
echo "[gen] alias=$ALIAS  validity=10000  keyalg=RSA  keysize=2048"

# 密码走 -storepass/-keypass 参数（本地脚本；CI 用 Secrets 解码，不跑本脚本）
"$KEYTOOL_BIN" -genkeypair -v \
  -keystore "$KS" \
  -storetype PKCS12 \
  -alias "$ALIAS" \
  -keyalg RSA \
  -keysize 2048 \
  -validity 10000 \
  -storepass "$STORE_PASS" \
  -keypass "$KEY_PASS" \
  -dname "$DNAME"

chmod 600 "$KS" 2>/dev/null || true

# ---- key.properties --------------------------------------------------------
umask 077
{
  echo "# 由 tooling/gen-keystore.sh 生成；请勿提交到仓库（.gitignore 已覆盖）"
  echo "storeFile=../app/whalebox.keystore"
  echo "storePassword=$STORE_PASS"
  echo "keyAlias=$ALIAS"
  echo "keyPassword=$KEY_PASS"
} > "$KEY_PROPS"
chmod 600 "$KEY_PROPS" 2>/dev/null || true

echo "[gen] 已写入 $KEY_PROPS"

# ---- git 忽略自检 ----------------------------------------------------------
if command -v git >/dev/null 2>&1; then
  if git -C "$ROOT" rev-parse --git-dir >/dev/null 2>&1; then
    if git -C "$ROOT" check-ignore -q "android/key.properties"; then
      echo "[gen] 自检: android/key.properties 已被 .gitignore 忽略"
    else
      echo "[gen][warn] android/key.properties 未被 .gitignore 忽略，请先补齐 .gitignore" >&2
    fi
    if git -C "$ROOT" check-ignore -q "android/app/whalebox.keystore"; then
      echo "[gen] 自检: whalebox.keystore 已被 .gitignore 忽略"
    else
      echo "[gen][warn] whalebox.keystore 未被 .gitignore 忽略" >&2
    fi
  fi
fi

# ---- 下一步指引 ------------------------------------------------------------
cat <<'NEXT'

下一步：base64 编码后放进 GitHub Secrets

  # 1) 编码（务必 -w0 不换行，否则 Secrets 解码会坏）
  base64 -w0 whalebox.keystore

  # 在仓库根执行时对应路径：
  base64 -w0 android/app/whalebox.keystore > whalebox.keystore.b64

  # PowerShell 等价写法：
  #   [Convert]::ToBase64String([IO.File]::ReadAllBytes("android/app/whalebox.keystore"))

  # 2) 在 GitHub 仓库 Settings -> Secrets and variables -> Actions 新建：
  #   KEYSTORE_BASE64      = 上一步 base64 单行内容
  #   KEYSTORE_PASSWORD    = keystore 密码
  #   KEY_ALIAS            = whalebox
  #   KEY_PASSWORD         = key 密码（与 keystore 密码相同）
  #
  # 3) 上传完立刻删除本地 b64 文件：
  #   rm -f whalebox.keystore.b64

  # 4) 验签（可选）：
  #   keytool -list -v -keystore android/app/whalebox.keystore
NEXT
