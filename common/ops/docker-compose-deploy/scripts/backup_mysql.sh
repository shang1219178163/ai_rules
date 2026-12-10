#!/usr/bin/env bash
# 备份各项目 MySQL：按容器名 + 库名导出为 gzip SQL，带保留天数。
# 密码从容器环境变量 MYSQL_ROOT_PASSWORD 读取，不在脚本里硬编码。
#
# 用法:
#   backup_mysql.sh <user@host> [选项]
#
# 选项:
#   --pairs "robot-mysql:robot,partner-mysql:ai_partner_db"
#   --keep 14              保留天数，默认 14
#   --out-dir <远程目录>   默认 $HOME/backups/mysql
#   --download <本地目录>  备份完成后拉回本地
#
# 示例:
#   backup_mysql.sh root@192.168.150.101 --keep=14 --download ./backups
set -euo pipefail

usage() {
  cat >&2 <<'EOF'
用法: backup_mysql.sh <user@host> [选项]

  --pairs "c1:db1,c2:db2"  容器与库映射
  --keep 14                保留天数
  --out-dir <远程目录>     默认 $HOME/backups/mysql
  --download <本地目录>    拉回本地
EOF
  exit 1
}

HOST=""
PAIRS="robot-mysql:robot,partner-mysql:ai_partner_db"
KEEP=14
OUT_DIR=""
DOWNLOAD=""

need_value() {
  if [ "$#" -lt 2 ]; then
    echo "参数 $1 缺少值" >&2
    usage
  fi
}

while [ $# -gt 0 ]; do
  case "$1" in
    --pairs=*) PAIRS="${1#*=}"; shift ;;
    --pairs) need_value "$@"; PAIRS="${2:-}"; shift 2 ;;
    --keep=*) KEEP="${1#*=}"; shift ;;
    --keep) need_value "$@"; KEEP="${2:-}"; shift 2 ;;
    --out-dir=*) OUT_DIR="${1#*=}"; shift ;;
    --out-dir) need_value "$@"; OUT_DIR="${2:-}"; shift 2 ;;
    --download=*) DOWNLOAD="${1#*=}"; shift ;;
    --download) need_value "$@"; DOWNLOAD="${2:-}"; shift 2 ;;
    -h|--help) usage ;;
    -*)
      echo "未知参数: $1" >&2
      usage
      ;;
    *)
      if [ -z "$HOST" ]; then
        HOST="$1"
      else
        echo "多余参数: $1" >&2
        usage
      fi
      shift
      ;;
  esac
done

if [ -z "$HOST" ]; then
  usage
fi

echo "===== 备份 MySQL：${HOST} ====="

ssh -o BatchMode=yes "$HOST" \
  "PAIRS='${PAIRS}' KEEP='${KEEP}' OUT_DIR='${OUT_DIR}' bash -s" <<'REMOTE'
set -uo pipefail
say() { printf '%s\n' "$*"; }

OUT_DIR="${OUT_DIR:-$HOME/backups/mysql}"
mkdir -p "$OUT_DIR"
chmod 700 "$OUT_DIR"

IFS=',' read -r -a pairs <<< "$PAIRS"
fail=0
for pair in "${pairs[@]}"; do
  [ -z "$pair" ] && continue
  container="${pair%%:*}"
  db="${pair#*:}"

  if ! docker ps --format '{{.Names}}' | grep -qx "$container"; then
    say "❌ 容器未运行: ${container}"
    fail=1
    continue
  fi

  if [ -z "$(docker exec "$container" printenv MYSQL_ROOT_PASSWORD 2>/dev/null)" ]; then
    say "❌ ${container} 没有 MYSQL_ROOT_PASSWORD 环境变量"
    fail=1
    continue
  fi

  ts=$(date +%Y%m%d_%H%M%S)
  file="${OUT_DIR}/${container}_${db}_${ts}.sql.gz"

  if docker exec "$container" sh -c \
      "mysqldump -uroot -p\"\$MYSQL_ROOT_PASSWORD\" --single-transaction --quick --default-character-set=utf8mb4 --databases \"$db\"" \
      | gzip > "$file"; then
    chmod 600 "$file"
    say "  ✅ ${db} → ${file} ($(du -h "$file" | cut -f1))"
  else
    say "  ❌ ${db} 备份失败（${container}）"
    rm -f "$file"
    fail=1
  fi
done

say ""
say "== 清理 ${KEEP} 天前的备份 =="
find "$OUT_DIR" -type f -name '*.sql.gz' -mtime +"$KEEP" -print -delete | sed 's/^/  已删除: /'
say "  当前备份："
ls -lh "$OUT_DIR" | sed 's/^/  /'

exit "$fail"
REMOTE

if [ -n "$DOWNLOAD" ]; then
  mkdir -p "$DOWNLOAD"
  echo "--- 拉回本地: ${DOWNLOAD} ---"
  REMOTE_HOME="$(ssh -o BatchMode=yes "$HOST" 'printf %s "$HOME"')"
  ssh -o BatchMode=yes "$HOST" "tar czf - -C '${REMOTE_HOME}/backups/mysql' ." \
    | tar xzf - -C "$DOWNLOAD"
  echo "✅ 已拉回: $(find "$DOWNLOAD" -name '*.sql.gz' | wc -l | tr -d ' ') 个文件"
fi
