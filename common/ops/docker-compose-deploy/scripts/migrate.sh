#!/usr/bin/env bash
# 在服务器上执行 Alembic 迁移。alembic 不在运行镜像里，本脚本按优先级选择执行方式：
#   1) backend/.venv/bin/alembic（宿主机已有虚拟环境）
#   2) uv run alembic（宿主机有 uv）
#   3) docker run 运行镜像 + 临时安装 alembic（走 host 网络连 127.0.0.1:<db-port>）
#
# 用法:
#   migrate.sh <user@host:/远程backend目录> [选项]
#
# 选项:
#   --revision head        迁移目标，默认 head
#   --stamp                只打标记（旧库已有表但缺 alembic_version 时用）
#   --database-url URL     显式指定连接串（默认读 .env.prod 并把端口改为 --db-port）
#   --db-port 3307         宿主机映射端口，默认 3307（ai-partner）
#   --image partner-backend:latest   docker 兜底使用的镜像
#
# 示例:
#   migrate.sh root@192.168.150.101:/root/ai-partner/backend
#   migrate.sh root@192.168.150.101:/root/ai-partner/backend --stamp
set -euo pipefail

usage() {
  cat >&2 <<'EOF'
用法: migrate.sh <user@host:/远程backend目录> [选项]

  --revision head        迁移目标（默认 head）
  --stamp                只打标记，不执行迁移
  --database-url URL     显式连接串
  --db-port 3307         宿主机映射端口（默认 3307）
  --image <镜像>         docker 兜底镜像（默认 partner-backend:latest）
EOF
  exit 1
}

DEST=""
REVISION="head"
STAMP=0
DATABASE_URL_IN=""
DB_PORT=3307
IMAGE="partner-backend:latest"

need_value() {
  if [ "$#" -lt 2 ]; then
    echo "参数 $1 缺少值" >&2
    usage
  fi
}

while [ $# -gt 0 ]; do
  case "$1" in
    --revision=*) REVISION="${1#*=}"; shift ;;
    --revision) need_value "$@"; REVISION="${2:-}"; shift 2 ;;
    --stamp) STAMP=1; shift ;;
    --database-url=*) DATABASE_URL_IN="${1#*=}"; shift ;;
    --database-url) need_value "$@"; DATABASE_URL_IN="${2:-}"; shift 2 ;;
    --db-port=*) DB_PORT="${1#*=}"; shift ;;
    --db-port) need_value "$@"; DB_PORT="${2:-}"; shift 2 ;;
    --image=*) IMAGE="${1#*=}"; shift ;;
    --image) need_value "$@"; IMAGE="${2:-}"; shift 2 ;;
    -h|--help) usage ;;
    -*)
      echo "未知参数: $1" >&2
      usage
      ;;
    *)
      if [ -z "$DEST" ]; then
        DEST="$1"
      else
        echo "多余参数: $1" >&2
        usage
      fi
      shift
      ;;
  esac
done

if [ -z "$DEST" ]; then
  usage
fi

DEST="${DEST%/}"
HOST="${DEST%%:*}"
DIR="${DEST#*:}"

if [ "$HOST" = "$DEST" ] || [ -z "$DIR" ]; then
  echo "目标格式应为 user@host:/remote/path" >&2
  exit 1
fi

if [ "$STAMP" -eq 1 ]; then
  ACTION="stamp"
else
  ACTION="upgrade"
fi

echo "===== Alembic ${ACTION} ${REVISION}：${HOST}:${DIR} ====="
echo "（数据库端口按宿主机映射 ${DB_PORT} 访问，容器内服务名不适用于宿主机命令）"

ssh -o BatchMode=yes "$HOST" \
  "DIR='${DIR}' REVISION='${REVISION}' ACTION='${ACTION}' DB_PORT='${DB_PORT}' IMAGE='${IMAGE}' DATABASE_URL_IN='${DATABASE_URL_IN}' bash -s" <<'REMOTE'
set -euo pipefail
cd "$DIR"

URL="$DATABASE_URL_IN"
if [ -z "$URL" ]; then
  if [ -f .env.prod ]; then
    URL=$(grep -E '^DATABASE_URL=' .env.prod | tail -1 | cut -d= -f2- | tr -d '"' | tr -d "'")
    # 文件里若写的是 127.0.0.1:3306（容器内部端口），在宿主机执行时改成映射端口
    URL=$(printf '%s' "$URL" | sed -E "s#@(127\.0\.0\.1|localhost):[0-9]+/#@\1:${DB_PORT}/#")
  fi
fi

if [ -z "$URL" ]; then
  echo "❌ 未拿到 DATABASE_URL：请加 --database-url，或在 .env.prod 中配置" >&2
  exit 1
fi

masked=$(printf '%s' "$URL" | sed 's#//[^@]*@#//***@#')
echo "连接串: ${masked}"

if [ -x .venv/bin/alembic ]; then
  echo "--- 使用 .venv/bin/alembic ---"
  DATABASE_URL="$URL" ./.venv/bin/alembic "$ACTION" "$REVISION"
elif command -v uv >/dev/null 2>&1; then
  echo "--- 使用 uv run alembic ---"
  DATABASE_URL="$URL" uv run alembic "$ACTION" "$REVISION"
else
  echo "--- 使用 docker run（临时安装 alembic）---"
  if ! docker image inspect "$IMAGE" >/dev/null 2>&1; then
    echo "❌ 本地不存在镜像 ${IMAGE}，请先部署该栈" >&2
    exit 1
  fi
  docker run --rm --network host -w /app \
    -e APP_ENV=dev \
    -e DATABASE_URL="$URL" \
    -v "$PWD/alembic:/app/alembic:ro" \
    -v "$PWD/alembic.ini:/app/alembic.ini:ro" \
    --entrypoint sh "$IMAGE" -c \
    "pip install -q -i https://pypi.tuna.tsinghua.edu.cn/simple alembic && alembic ${ACTION} ${REVISION}"
fi

echo "✅ Alembic ${ACTION} ${REVISION} 完成"
REMOTE
