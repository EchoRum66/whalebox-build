#!/usr/bin/env bash
# 生成 Android versionCode。
#
# 规则：当前 UTC 时间距 2026-01-01T00:00:00Z 的分钟数（向下取整）。
#   - 单调递增：时间前进则值必增，且 1 分钟内不会产生两个不同值（同版本重复构建可复现）
#   - CI 与本地一致：都用 UTC，不受本机时区影响
#   - 2026-01-01 起 1 天 = 1440，1 年 ≈ 525600，远小于 versionCode 上限 2100000000
#
# 用法:
#   tooling/version-code.sh            # 打印 versionCode
#   tooling/version-code.sh --explain  # 附带人类可读说明（stderr）
set -euo pipefail

BASE_ISO='2026-01-01T00:00:00Z'
EXPLAIN=0

for arg in "$@"; do
  case "$arg" in
    --explain) EXPLAIN=1 ;;
    -h|--help)
      echo "用法: tooling/version-code.sh [--explain]"
      exit 0
      ;;
    *)
      echo "[error] 未知参数: $arg" >&2
      exit 2
      ;;
  esac
done

# GNU date（Ubuntu / Git for Windows / busybox 均可）；BSD date 走 fallback。
now_epoch=$(date -u +%s)

if base_epoch=$(date -u -d "$BASE_ISO" +%s 2>/dev/null); then
  :
else
  # BSD/macOS 形式
  base_epoch=$(date -u -j -f '%Y-%m-%dT%H:%M:%SZ' "$BASE_ISO" +%s 2>/dev/null || echo '')
fi

if [ -z "${base_epoch:-}" ]; then
  echo "[error] 无法解析基准时间 $BASE_ISO（date 不支持 -d/-j）" >&2
  exit 3
fi

diff=$((now_epoch - base_epoch))
code=$((diff / 60))

# 基准时间之前（时钟回拨/机器时间错）时兜底为 1，保证大于 0
if [ "$code" -lt 1 ]; then
  code=1
fi

if [ "$EXPLAIN" -eq 1 ]; then
  echo "versionCode=$code  (= ($now_epoch - $base_epoch) / 60, 基于 $BASE_ISO)" >&2
fi

printf '%s\n' "$code"
