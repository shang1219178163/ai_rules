#!/usr/bin/env bash
# 在服务器上构建并启动一个 compose 栈，等待容器与 healthcheck 就绪，再验证 URL。
# 失败时自动打印 docker compose ps 和最近日志，以非 0 退出。
#
# 用法:
#   deploy_stack.sh <user@host:/远程栈目录> [选项]
#
# 选项:
#   --services a,b       只重建指定服务（默认整个栈）
#   --health url[,url]   启动后在服务器本机验证的 URL，非 200 判失败
#   --timeout 180        等待容器就绪的秒数，默认 180
#   --no-build           不重新构建镜像（只重启）
#   --skip-health        跳过 URL 验证
#
# 示例:
#   deploy_stack.sh root@192.168.150.101:/root/ai-partner \
#     --health "http://127.0.0.1:8010/,http://127.0.0.1:8010/api/presets"
set -euo pipefail

usage() {
  cat >&2 <<'EOF'
用法: deploy_stack.sh <user@host:/远程栈目录> [选项]

  --services a,b       只重建指定服务
  --health url[,url]   验证 URL（非 200 失败）
  --timeout 180        等待秒数，默认 180
  --no-build           不构建镜像
  --skip-health        跳过 URL 验证
EOF
  exit 1
}

DEST=""
SERVICES=""
HEALTH=""
TIMEOUT=180
BUILD=1
CHECK_HEALTH=1

need_value() {
  if [ "$#" -lt 2 ]; then
    echo "参数 $1 缺少值" >&2
    usage
  fi
}

while [ $# -gt 0 ]; do
  case "$1" in
    --services=*) SERVICES="${1#*=}"; shift ;;
    --services) need_value "$@"; SERVICES="${2:-}"; shift 2 ;;
    --health=*) HEALTH="${1#*=}"; shift ;;
    --health) need_value "$@"; HEALTH="${2:-}"; shift 2 ;;
    --timeout=*) TIMEOUT="${1#*=}"; shift ;;
    --timeout) need_value "$@"; TIMEOUT="${2:-}"; shift 2 ;;
    --no-build) BUILD=0; shift ;;
    --skip-health) CHECK_HEALTH=0; shift ;;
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

UP_ARGS="up -d"
if [ "$BUILD" -eq 1 ]; then
  UP_ARGS="$UP_ARGS --build"
fi
if [ -n "$SERVICES" ]; then
  UP_ARGS="$UP_ARGS ${SERVICES//,/ }"
fi

echo "===== 部署 ${HOST}:${DIR} ====="
echo "--- 配置校验 ---"
ssh -o BatchMode=yes "$HOST" "cd '${DIR}' && docker compose config -q" \
  || { echo "❌ docker compose config 校验失败" >&2; exit 1; }

echo "--- ${UP_ARGS} ---"
ssh -o BatchMode=yes "$HOST" "cd '${DIR}' && docker compose ${UP_ARGS}" \
  || { echo "❌ docker compose up 失败" >&2; exit 1; }

echo "--- 等待容器与 healthcheck 就绪（最多 ${TIMEOUT}s）---"
ssh -o BatchMode=yes "$HOST" \
  "DIR='${DIR}' TIMEOUT='${TIMEOUT}' bash -s" <<'REMOTE'
set -uo pipefail
cd "$DIR" || exit 1

deadline=$((SECONDS + TIMEOUT))
ok=0
while [ "$SECONDS" -lt "$deadline" ]; do
  services=$(docker compose config --services 2>/dev/null || true)
  if [ -z "$services" ]; then
    ok=0
  else
    ok=1
    for svc in $services; do
      id=$(docker compose ps -a -q "$svc" 2>/dev/null | head -1)
      if [ -z "$id" ]; then
        ok=0
        continue
      fi
      state=$(docker inspect -f '{{.State.Status}}' "$id" 2>/dev/null || echo missing)
      [ "$state" = running ] || ok=0
      health=$(docker inspect -f '{{if .State.Health}}{{.State.Health.Status}}{{end}}' "$id" 2>/dev/null || true)
      if [ -n "$health" ] && [ "$health" != healthy ]; then
        ok=0
      fi
    done
  fi
  [ "$ok" -eq 1 ] && break
  sleep 3
done

if [ "$ok" -ne 1 ]; then
  echo "❌ 容器未在 ${TIMEOUT}s 内全部 running/healthy"
  echo "--- docker compose ps ---"
  docker compose ps
  echo "--- 最近日志 ---"
  docker compose logs --tail=80
  exit 1
fi

echo "✅ 容器全部 running/healthy"
docker compose ps
REMOTE

if [ "$CHECK_HEALTH" -eq 1 ] && [ -n "$HEALTH" ]; then
  echo "--- 验证 URL ---"
  ssh -o BatchMode=yes "$HOST" "HEALTH='${HEALTH}' bash -s" <<'REMOTE'
set -uo pipefail
fail=0
IFS=',' read -r -a urls <<< "$HEALTH"
for url in "${urls[@]}"; do
  [ -z "$url" ] && continue
  code=$(curl -s -o /dev/null -w '%{http_code}' --max-time 10 "$url" 2>/dev/null || echo 000)
  if [ "$code" = "200" ]; then
    echo "  ✅ ${code}  ${url}"
  else
    echo "  ❌ ${code}  ${url}"
    fail=1
  fi
done
exit "$fail"
REMOTE
fi

echo "✅ 部署完成: ${HOST}:${DIR}"
