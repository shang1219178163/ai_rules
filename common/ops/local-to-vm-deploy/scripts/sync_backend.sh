#!/usr/bin/env bash
# 把本地 backend 目录同步到虚拟机/服务器，自动排除跨平台与机器相关文件。
# 优先用 rsync；远端没有 rsync 时自动退回 tar over ssh。
# pyproject.toml 会同步（依赖用平台标记统一）；uv.lock 不同步，由各机器自行解析。
# 用法: sync_backend.sh <本地backend目录> <user@host:/远程/backend> [--dry-run]
set -euo pipefail

if [ $# -lt 2 ]; then
  echo "用法: $0 <本地backend目录> <user@host:/远程/backend> [--dry-run]" >&2
  exit 1
fi

SRC="${1%/}"
DEST="${2%/}"
DRY=""
if [ "${3:-}" = "--dry-run" ]; then
  DRY="yes"
fi

if [ ! -d "${SRC}" ]; then
  echo "本地目录不存在: ${SRC}" >&2
  exit 1
fi

HOST="${DEST%%:*}"
RPATH="${DEST#*:}"
if [ "${HOST}" = "${DEST}" ] || [ -z "${RPATH}" ]; then
  echo "目标格式应为 user@host:/remote/path" >&2
  exit 1
fi

EXCLUDES=(
  '.venv' '.venv.*'
  # .env 是当前机器私有的运行配置；.env.prod / .env.example 等部署模板要同步
  '.env' '.env.local' '.env.dev' '.env.development' '.env.bak*' '.env.mac*'
  'uv.lock' '.python-version'
  '__pycache__' '*.pyc'
  '.idea' '.ruff_cache' '.DS_Store' 'docs'
  '.git' 'graphify-out' 'CHANGELOG.md'
)

echo "同步 ${SRC}/ -> ${DEST}/"
echo "排除: ${EXCLUDES[*]}"

REMOTE_HAS_RSYNC="$(ssh "${HOST}" 'command -v rsync >/dev/null 2>&1 && echo yes || echo no')"

if [ "${REMOTE_HAS_RSYNC}" = "yes" ]; then
  echo "方式: rsync"
  RSYNC_ARGS=(-av)
  [ "${DRY}" = "yes" ] && RSYNC_ARGS+=(--dry-run)
  for e in "${EXCLUDES[@]}"; do
    RSYNC_ARGS+=("--exclude=${e}")
  done
  rsync "${RSYNC_ARGS[@]}" "${SRC}/" "${DEST}/"
else
  echo "方式: tar over ssh（远端无 rsync）"
  TAR_ARGS=(-C "${SRC}")
  for e in "${EXCLUDES[@]}"; do
    TAR_ARGS+=("--exclude=${e}")
  done
  if [ "${DRY}" = "yes" ]; then
    tar czf - "${TAR_ARGS[@]}" . | tar tzf - | sed 's#^\./##' | head -50
    echo "...（以上为前 50 个文件，实际未传输）"
  else
    tar czf - "${TAR_ARGS[@]}" . | ssh "${HOST}" "mkdir -p '${RPATH}' && tar xzf - -C '${RPATH}'"
  fi
fi

echo
echo "完成。下一步在服务器执行:"
echo "  cd ${RPATH} && uv sync --python 3.13 --no-build"
