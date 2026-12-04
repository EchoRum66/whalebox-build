#!/usr/bin/env bash
# WhaleBox rootfs 构建入口（结构骨架，可真实运行且幂等）。
#
# 目标:
#   1) 读 runtime/pins.json，按 pin 的 version/url/sha256 下载 proot 与 rootfs
#   2) sha256 校验通过后才解包到 runtime/rootfs/
#   3) 任何前置条件不满足（占位 URL、无网络、缺工具、pins 缺字段）都打印 [skip] 并以 0 退出，
#      绝不把 CI 卡死或判红
#   4) 幂等：rootfs 已存在且 stamp 与 pins 一致时直接跳过；--force 强制重建
#
# 用法:
#   tooling/build-runtime.sh
#   tooling/build-runtime.sh --force
#
# 目录:
#   runtime/pins.json        版本与校验和（唯一真源）
#   runtime/locks/           锁文件（参与缓存 key 的 hash）
#   runtime/cache/           下载缓存（git 忽略）
#   runtime/rootfs/          解包结果（git 忽略，CI 缓存对象）
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

PINS="$ROOT/runtime/pins.json"
CACHE="$ROOT/runtime/cache"
ROOTFS="$ROOT/runtime/rootfs"
STAMP="$ROOTFS/.whalebox-rootfs-stamp"
FORCE=0

for arg in "$@"; do
  case "$arg" in
    --force) FORCE=1 ;;
    -h|--help)
      sed -n '2,19p' "$0"
      exit 0
      ;;
    *)
      echo "[error] 未知参数: $arg" >&2
      exit 2
      ;;
  esac
done

skip() {
  # 统一的“跳过”出口：永远 0，附原因，CI 不中断
  printf '[skip] %s\n' "$*"
  printf '[skip] rootfs 未重建，构建继续（退出码 0）。\n'
  exit 0
}

# ---- pins.json 读取（jq -> python3 -> awk 三级兜底） ----------------------
# 解析器可用性在脚本早期确定一次，避免每个字段都试错。
PINS_ENGINE="awk"
if command -v jq >/dev/null 2>&1; then
  PINS_ENGINE="jq"
elif command -v python3 >/dev/null 2>&1 && python3 -c 'import json' >/dev/null 2>&1; then
  PINS_ENGINE="python3"
fi

pins_get() {
  local key="$1" out=""
  case "$PINS_ENGINE" in
    jq)
      out="$(jq -r --arg k "$key" 'getpath($k | split(".")) // empty' "$PINS" 2>/dev/null || true)"
      ;;
    python3)
      out="$(python3 - "$PINS" "$key" <<'PY' 2>/dev/null || true
import json, sys
path = sys.argv[2].split(".")
try:
    with open(sys.argv[1], "r", encoding="utf-8") as f:
        node = json.load(f)
except Exception:
    print("")
    sys.exit(0)
for part in path:
    if isinstance(node, dict) and part in node:
        node = node[part]
    else:
        print("")
        sys.exit(0)
print(node if isinstance(node, (str, int, float)) else "")
PY
)"
      ;;
    *)
      # awk 兜底：按二级缩进定位 "section": { ... }，再取叶子键的字符串值
      local leaf="${key##*.}" parent=""
      case "$key" in
        *.*) parent="${key%%.*}" ;;
      esac
      if [ -n "$parent" ]; then
        out="$(awk -v sec="$parent" -v leaf="$leaf" '
          $0 ~ "\"" sec "\"[[:space:]]*:[[:space:]]*\\{" { insec=1; next }
          insec && /^[[:space:]]*\}/ { insec=0; next }
          insec && $0 ~ "\"" leaf "\"[[:space:]]*:[[:space:]]*\"" {
            line=$0; sub(/.*:[[:space:]]*"/, "", line); sub(/".*/, "", line); print line; exit
          }' "$PINS" 2>/dev/null || true)"
      else
        out="$(awk -v leaf="$leaf" '
          $0 ~ "\"" leaf "\"[[:space:]]*:[[:space:]]*\"" {
            line=$0; sub(/.*:[[:space:]]*"/, "", line); sub(/".*/, "", line); print line; exit
          }' "$PINS" 2>/dev/null || true)"
      fi
      ;;
  esac
  printf '%s' "$out"
}

sha256_file() {
  if command -v sha256sum >/dev/null 2>&1; then
    sha256sum "$1" | awk '{print $1}'
  elif command -v shasum >/dev/null 2>&1; then
    shasum -a 256 "$1" | awk '{print $1}'
  else
    echo ''
  fi
}

# ---- 0. 前置检查 ----------------------------------------------------------
[ -f "$PINS" ] || skip "找不到 $PINS，跳过 rootfs 构建"

PROOT_VERSION="$(pins_get proot.version)"
PROOT_URL="$(pins_get proot.url)"
PROOT_SHA="$(pins_get proot.sha256)"
DISTRO="$(pins_get rootfs.distro)"
ROOTFS_VERSION="$(pins_get rootfs.version)"
ROOTFS_URL="$(pins_get rootfs.url)"
ROOTFS_SHA="$(pins_get rootfs.sha256)"

[ -n "$PROOT_URL" ]   || skip "runtime/pins.json 缺少 proot.url"
[ -n "$PROOT_SHA" ]   || skip "runtime/pins.json 缺少 proot.sha256"
[ -n "$ROOTFS_URL" ]  || skip "runtime/pins.json 缺少 rootfs.url"
[ -n "$ROOTFS_SHA" ]  || skip "runtime/pins.json 缺少 rootfs.sha256"
[ -n "$DISTRO" ]      || DISTRO="rootfs"

case "$ROOTFS_URL" in
  *example.invalid*|*example.com/placeholder*)
    skip "runtime/pins.json 仍是占位 URL（$ROOTFS_URL），请替换为真实地址与真实 sha256"
    ;;
esac
case "$PROOT_URL" in
  *example.invalid*|*example.com/placeholder*)
    skip "runtime/pins.json 的 proot.url 仍是占位地址（$PROOT_URL），请替换为真实地址"
    ;;
esac

echo "[info] distro=$DISTRO version=$ROOTFS_VERSION arch=$(pins_get rootfs.arch)"
echo "[info] proot=$PROOT_VERSION"

# ---- 1. 幂等检查 ----------------------------------------------------------
if [ "$FORCE" -eq 0 ] && [ -d "$ROOTFS" ] && [ -f "$STAMP" ]; then
  if grep -qx "rootfs_sha256=$ROOTFS_SHA" "$STAMP" 2>/dev/null; then
    echo "[ok] runtime/rootfs 已存在且与 pins.json 一致，跳过重建（--force 可强制）"
    du -sh "$ROOTFS" 2>/dev/null || true
    exit 0
  fi
  echo "[info] runtime/rootfs 存在但 pins.json 已变更 -> 重建"
fi

# ---- 2. 工具可用性 --------------------------------------------------------
DOWNLOADER=""
if command -v curl >/dev/null 2>&1; then
  DOWNLOADER="curl"
elif command -v wget >/dev/null 2>&1; then
  DOWNLOADER="wget"
else
  skip "环境缺少 curl/wget，无法下载 rootfs"
fi

if [ -z "$(sha256_file "$PINS")" ]; then
  skip "环境缺少 sha256sum/shasum，无法校验下载内容"
fi

# ---- 3. 下载 --------------------------------------------------------------
mkdir -p "$CACHE"

fetch() { # $1=url  $2=dest
  local url="$1" dest="$2" part="${2}.part"
  if [ -f "$dest" ]; then
    echo "[cache] 命中已有文件 $dest"
    return 0
  fi
  echo "[fetch] $url"
  if [ "$DOWNLOADER" = "curl" ]; then
    if ! curl -fL --connect-timeout 15 --max-time 1800 --retry 2 -o "$part" "$url"; then
      rm -f "$part"
      return 1
    fi
  else
    if ! wget -q --timeout=20 --tries=2 -O "$part" "$url"; then
      rm -f "$part"
      return 1
    fi
  fi
  mv "$part" "$dest"
  return 0
}

PROOT_TAR="$CACHE/proot-${PROOT_VERSION:-unknown}.tar.gz"
ROOTFS_TAR="$CACHE/${DISTRO}-${ROOTFS_VERSION:-latest}.tar.gz"

if ! fetch "$PROOT_URL" "$PROOT_TAR"; then
  skip "下载 proot 失败（网络不可用或 URL 失效）：$PROOT_URL"
fi
if ! fetch "$ROOTFS_URL" "$ROOTFS_TAR"; then
  skip "下载 rootfs 失败（网络不可用或 URL 失效）：$ROOTFS_URL"
fi

# ---- 4. sha256 校验（不匹配视为真实错误，非 0 退出） ----------------------
verify() { # $1=file  $2=expected
  local file="$1" want="$2" got
  got="$(sha256_file "$file")"
  if [ "$got" != "$want" ]; then
    echo "[error] sha256 不匹配: $file" >&2
    echo "        期望: $want" >&2
    echo "        实际: $got" >&2
    echo "        处置: 删除 runtime/cache 下对应文件后重试，或更新 runtime/pins.json" >&2
    return 1
  fi
  echo "[ok] sha256 通过: $(basename "$file")"
}

verify "$PROOT_TAR" "$PROOT_SHA" || exit 5
verify "$ROOTFS_TAR" "$ROOTFS_SHA" || exit 5

# ---- 5. 解包（先解到临时目录，成功后再替换，避免半成品） ------------------
TMP="$ROOT/runtime/.rootfs.new"
PROOT_TMP="$CACHE/proot-extract"

echo "[unpack] $(basename "$ROOTFS_TAR") -> $ROOTFS"
rm -rf "$TMP"
mkdir -p "$TMP"

if ! tar -xzf "$ROOTFS_TAR" -C "$TMP" 2>"$CACHE/tar.err"; then
  echo "[error] 解包 rootfs 失败，详见 $CACHE/tar.err" >&2
  tail -n 20 "$CACHE/tar.err" >&2 || true
  rm -rf "$TMP"
  exit 6
fi

# proot 二进制放进 rootfs 的 /usr/local/bin
rm -rf "$PROOT_TMP"
mkdir -p "$PROOT_TMP"
if tar -xzf "$PROOT_TAR" -C "$PROOT_TMP" 2>/dev/null; then
  mkdir -p "$TMP/usr/local/bin"
  find "$PROOT_TMP" -type f -name 'proot*' -exec cp -f {} "$TMP/usr/local/bin/" \; 2>/dev/null || true
  chmod +x "$TMP/usr/local/bin/proot" 2>/dev/null || true
else
  echo "[warn] proot 归档解包失败，仅保留 rootfs" >&2
fi
rm -rf "$PROOT_TMP"

# ---- 6. 落盘 + stamp ------------------------------------------------------
rm -rf "$ROOTFS"
mv "$TMP" "$ROOTFS"

{
  echo "rootfs_sha256=$ROOTFS_SHA"
  echo "rootfs_url=$ROOTFS_URL"
  echo "distro=$DISTRO"
  echo "rootfs_version=$ROOTFS_VERSION"
  echo "proot_version=$PROOT_VERSION"
  echo "proot_sha256=$PROOT_SHA"
  echo "built_at=$(date -u +%Y-%m-%dT%H:%M:%SZ)"
} > "$STAMP"

echo "[ok] rootfs 就绪: $ROOTFS"
echo "[ok] stamp: $STAMP"

# ---- 7. 汇报 --------------------------------------------------------------
du -sh "$ROOTFS" 2>/dev/null || echo "[info] du 不可用，跳过体积统计"
