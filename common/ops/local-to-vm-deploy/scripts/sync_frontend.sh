#!/usr/bin/env bash
# 部署前端静态文件：备份 -> 同步 -> 权限归一 -> 可选验证
# 只同步静态资源；nginx 无需 reload，文件落盘即生效。
#
# 用法:
#   sync_frontend.sh <本地frontend目录> <user@host:/远程frontend目录> [--dry-run] [--verify=URL[,URL...]]
#
# 示例:
#   sync_frontend.sh ./frontend root@192.168.150.101:/var/www/ai-partner/frontend \
#     --verify=http://127.0.0.1:8010/,http://127.0.0.1:8010/style.css
set -euo pipefail

SRC=""
DEST=""
DRY=""
VERIFY=""

for arg in "$@"; do
  case "$arg" in
    --dry-run) DRY="yes" ;;
    --verify=*) VERIFY="${arg#*=}" ;;
    -h|--help)
      echo "用法: $0 <本地frontend目录> <user@host:/远程frontend目录> [--dry-run] [--verify=URL[,URL...]]"
      exit 0 ;;
    -*)
      echo "未知参数: $arg" >&2; exit 1 ;;
    *)
      if [ -z "$SRC" ]; then SRC="$arg"
      elif [ -z "$DEST" ]; then DEST="$arg"
      else echo "多余参数: $arg" >&2; exit 1
      fi ;;
  esac
done

if [ -z "$SRC" ] || [ -z "$DEST" ]; then
  echo "用法: $0 <本地frontend目录> <user@host:/远程frontend目录> [--dry-run] [--verify=URL[,URL...]]" >&2
  exit 1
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

PARENT="$(dirname "$RPATH")"
BASE="$(basename "$RPATH")"
PARENT_BASE="$(basename "$PARENT")"
STAMP="$(date +%Y%m%d_%H%M%S)"
if [ -z "$PARENT_BASE" ] || [ "$PARENT_BASE" = "/" ]; then
  BACKUP="/root/backups/${BASE}_${STAMP}.tar.gz"
else
  BACKUP="/root/backups/${PARENT_BASE}-${BASE}_${STAMP}.tar.gz"
fi

EXCLUDES=( '.DS_Store' '.git' '__pycache__' '*.pyc' '.idea' '.ruff_cache' 'node_modules' )

echo "前端部署: ${SRC}/ -> ${DEST}/"
echo "排除: ${EXCLUDES[*]}"

# 1. 备份远端现有目录
if [ "$DRY" = "yes" ]; then
  echo "[dry-run] 将备份远端 ${RPATH} 到 ${BACKUP}"
else
  ssh "$HOST" "mkdir -p /root/backups
if [ -d '${RPATH}' ]; then
  tar czf '${BACKUP}' -C '${PARENT}' '${BASE}' && echo '备份: ${BACKUP}'
else
  echo '远端目录不存在，跳过备份'
fi"
fi

# 2. 同步（优先 rsync，远端没有则 tar over ssh）
REMOTE_HAS_RSYNC="$(ssh "$HOST" 'command -v rsync >/dev/null 2>&1 && echo yes || echo no')"
if [ "$REMOTE_HAS_RSYNC" = "yes" ]; then
  echo "方式: rsync"
  RSYNC_ARGS=(-av)
  [ "$DRY" = "yes" ] && RSYNC_ARGS+=(--dry-run)
  for e in "${EXCLUDES[@]}"; do RSYNC_ARGS+=("--exclude=${e}"); done
  rsync "${RSYNC_ARGS[@]}" "${SRC}/" "${DEST}/"
else
  echo "方式: tar over ssh（远端无 rsync）"
  TAR_ARGS=(-C "$SRC")
  for e in "${EXCLUDES[@]}"; do TAR_ARGS+=("--exclude=${e}"); done
  if [ "$DRY" = "yes" ]; then
    tar czf - "${TAR_ARGS[@]}" . | tar tzf - | sed 's#^\./##' | head -50
    echo "...（以上为前 50 个文件，实际未传输）"
  else
    tar czf - "${TAR_ARGS[@]}" . | ssh "$HOST" "mkdir -p '${RPATH}' && tar xzf - -C '${RPATH}'"
  fi
fi

# 3. 权限归一
if [ "$DRY" != "yes" ]; then
  ssh "$HOST" "chown -R root:root '${RPATH}' && chmod -R 755 '${RPATH}'"
  echo "权限已归一: root:root 755"
fi

# 4. 可选验证（在服务器上 curl，静态文件无需 reload nginx）
if [ -n "$VERIFY" ] && [ "$DRY" != "yes" ]; then
  echo
  echo "验证:"
  FAIL=0
  OLD_IFS="$IFS"; IFS=','
  for u in $VERIFY; do
    code="$(ssh "$HOST" "curl -s -o /dev/null -w '%{http_code}' --max-time 8 '$u'")"
    printf '  %-52s -> %s\n' "$u" "$code"
    [ "$code" = "200" ] || FAIL=1
  done
  IFS="$OLD_IFS"
  [ "$FAIL" = "1" ] && { echo "存在非 200 的地址，请检查 nginx 配置或文件路径" >&2; exit 2; }
fi

echo
echo "完成。"
