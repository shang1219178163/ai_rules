#!/usr/bin/env bash
# 同步一个 compose 栈目录到服务器。服务器没有 rsync 时用 tar over ssh，零依赖。
# 默认先备份远端目录；自动排除开发机与机器相关文件，保留 .env.prod。
#
# 用法:
#   sync_stack.sh <本地栈目录> <user@host:/远程栈目录> [--dry-run] [--no-backup]
#
# 示例:
#   sync_stack.sh ./docker-compose/ai-partner root@192.168.150.101:/root/ai-partner
set -euo pipefail

usage() {
  cat >&2 <<'EOF'
用法: sync_stack.sh <本地栈目录> <user@host:/远程栈目录> [--dry-run] [--no-backup]

排除项：.git .idea .venv __pycache__ *.pyc .DS_Store ._* node_modules
        .env .env.local .env.dev .env.development .env.bak* *.log *.bak*
        Dockerfile_1 graphify-out .ruff_cache .pytest_cache
保留项：.env.prod
EOF
  exit 1
}

SRC=""
DEST=""
DRY=0
BACKUP=1

for arg in "$@"; do
  case "$arg" in
    --dry-run) DRY=1 ;;
    --no-backup) BACKUP=0 ;;
    -h|--help) usage ;;
    -*)
      echo "未知参数: $arg" >&2
      usage
      ;;
    *)
      if [ -z "$SRC" ]; then
        SRC="$arg"
      elif [ -z "$DEST" ]; then
        DEST="$arg"
      else
        echo "多余参数: $arg" >&2
        usage
      fi
      ;;
  esac
done

if [ -z "$SRC" ] || [ -z "$DEST" ]; then
  usage
fi

SRC="${SRC%/}"
DEST="${DEST%/}"
HOST="${DEST%%:*}"
RPATH="${DEST#*:}"

if [ "$HOST" = "$DEST" ] || [ -z "$RPATH" ]; then
  echo "目标格式应为 user@host:/remote/path" >&2
  exit 1
fi

if [ ! -d "$SRC" ]; then
  echo "本地目录不存在: $SRC" >&2
  exit 1
fi

EXCLUDES=(
  --exclude=.git
  --exclude=.idea
  --exclude=.venv
  --exclude=.venv.*
  --exclude=__pycache__
  --exclude='*.pyc'
  --exclude=.DS_Store
  --exclude='._*'
  --exclude=node_modules
  --exclude=.env
  --exclude=.env.local
  --exclude=.env.dev
  --exclude=.env.development
  --exclude='.env.bak*'
  --exclude='*.log'
  --exclude='*.bak*'
  --exclude=Dockerfile_1
  --exclude=graphify-out
  --exclude=.ruff_cache
  --exclude=.pytest_cache
)

echo "===== 同步 ${SRC} → ${HOST}:${RPATH} ====="

if [ "$DRY" -eq 1 ]; then
  echo "[dry-run] 将上传以下文件（前 60 个）："
  tar czf - -C "$SRC" "${EXCLUDES[@]}" . \
    | tar tzf - \
    | sed 's|^\./||' \
    | grep -v '^\.$' \
    | sort \
    | awk 'NR<=60'
  echo "[dry-run] 未实际传输。"
  exit 0
fi

if [ "$BACKUP" -eq 1 ]; then
  TS="$(date +%Y%m%d_%H%M%S)"
  echo "--- 备份远端目录 ---"
  ssh -o BatchMode=yes "$HOST" \
    "RPATH='${RPATH}' TS='${TS}' BACKUP='${BACKUP}' bash -s" <<'REMOTE'
set -e
if [ "$BACKUP" -eq 1 ] && [ -d "$RPATH" ] && [ -n "$(ls -A "$RPATH" 2>/dev/null)" ]; then
  mkdir -p "$HOME/backups/docker-compose"
  out="$HOME/backups/docker-compose/$(basename "$RPATH")_${TS}.tar.gz"
  tar czf "$out" -C "$(dirname "$RPATH")" "$(basename "$RPATH")"
  echo "已备份: $out ($(du -h "$out" | cut -f1))"
else
  echo "远端目录为空或不存在，跳过备份"
fi
REMOTE
else
  echo "--- 跳过备份（--no-backup）---"
fi

echo "--- 上传（tar over ssh）---"
tar czf - -C "$SRC" "${EXCLUDES[@]}" . \
  | ssh -o BatchMode=yes "$HOST" "mkdir -p '${RPATH}' && tar xzf - -C '${RPATH}'"

echo "--- 校验 ---"
LOCAL_MD5=""
if command -v md5sum >/dev/null 2>&1; then
  LOCAL_MD5="$(md5sum "$SRC/docker-compose.yml" 2>/dev/null | awk '{print $1}')"
elif command -v md5 >/dev/null 2>&1; then
  LOCAL_MD5="$(md5 -q "$SRC/docker-compose.yml" 2>/dev/null || true)"
fi
REMOTE_MD5="$(ssh -o BatchMode=yes "$HOST" \
  "test -f '${RPATH}/docker-compose.yml' && md5sum '${RPATH}/docker-compose.yml' | awk '{print \$1}'" \
  2>/dev/null || true)"

if [ -n "$LOCAL_MD5" ] && [ "$LOCAL_MD5" = "$REMOTE_MD5" ]; then
  echo "✅ docker-compose.yml 一致（md5 ${LOCAL_MD5}）"
else
  echo "⚠️  docker-compose.yml md5 不一致：local=${LOCAL_MD5:-无} remote=${REMOTE_MD5:-无}"
fi

REMOTE_FILES="$(ssh -o BatchMode=yes "$HOST" \
  "find '${RPATH}' -type f ! -path '*/.git/*' | wc -l | tr -d ' '" 2>/dev/null || echo '?')"
echo "✅ 同步完成，远端文件数: ${REMOTE_FILES}"
