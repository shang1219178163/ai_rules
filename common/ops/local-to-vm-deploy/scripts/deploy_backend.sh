#!/usr/bin/env bash
# 通用后端部署：安装依赖 -> 重启 uvicorn -> 启动日志 -> 健康检查
# 可选先调用 sync_backend.sh 同步本地代码。
#
# 用法:
#   deploy_backend.sh <user@host:/remote/backend> [选项]
#
# 选项:
#   --from <本地backend目录>   先同步本地代码（调用 sync_backend.sh）
#   --app <module:app>         uvicorn 入口，默认 app.main:app
#   --port <端口>              监听端口，默认 8001
#   --env <名称>               设置 APP_ENV（如 prod），不传则不设置
#   --python <版本>            目标 Python，默认 3.13
#   --health <url[,url...]>    在服务器上验证的 URL，非 200 视为失败
#   --timeout <秒>             启动等待时间，默认 8
#   --dry-run                  只打印将执行的动作，不实际执行
#
# 示例:
#   deploy_backend.sh root@192.168.150.101:/root/ai-partner/backend \
#     --from "$HOME/project/backend" \
#     --app app.main:app --port 8001 --env prod \
#     --health "http://127.0.0.1:8010/api/presets,http://127.0.0.1:8010/"
set -euo pipefail

DEST=""
FROM=""
APP="app.main:app"
PORT="8001"
ENV_NAME=""
PY="3.13"
HEALTH=""
TIMEOUT="8"
DRY=""

while [ $# -gt 0 ]; do
  case "$1" in
    --from)    FROM="${2:-}"; shift 2 ;;
    --app)     APP="${2:-}"; shift 2 ;;
    --port)    PORT="${2:-}"; shift 2 ;;
    --env)     ENV_NAME="${2:-}"; shift 2 ;;
    --python)  PY="${2:-}"; shift 2 ;;
    --health)  HEALTH="${2:-}"; shift 2 ;;
    --timeout) TIMEOUT="${2:-}"; shift 2 ;;
    --dry-run) DRY="yes"; shift ;;
    -h|--help)
      sed -n '2,22p' "$0" | sed 's/^# \{0,1\}//'
      exit 0 ;;
    -*)
      echo "未知参数: $1" >&2; exit 1 ;;
    *)
      if [ -z "$DEST" ]; then DEST="$1"; shift; else echo "多余参数: $1" >&2; exit 1; fi ;;
  esac
done

if [ -z "$DEST" ]; then
  echo "用法: $0 <user@host:/remote/backend> [--from 本地目录] [--app 入口] [--port 端口] [--env 名称] [--health URL]" >&2
  exit 1
fi

HOST="${DEST%%:*}"
RPATH="${DEST#*:}"
RPATH="${RPATH%/}"
if [ "$HOST" = "$DEST" ] || [ -z "$RPATH" ]; then
  echo "目标格式应为 user@host:/remote/path" >&2
  exit 1
fi

echo "后端部署: ${HOST}:${RPATH}"
echo "入口=${APP} 端口=${PORT} Python=${PY} APP_ENV=${ENV_NAME:-<未设置>} 等待=${TIMEOUT}s"

# 0. 可选同步
if [ -n "$FROM" ]; then
  SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
  SYNC_ARGS=("$FROM" "$DEST")
  [ "$DRY" = "yes" ] && SYNC_ARGS+=(--dry-run)
  echo
  echo "===== 0. 同步代码 ====="
  bash "${SCRIPT_DIR}/sync_backend.sh" "${SYNC_ARGS[@]}"
fi

if [ "$DRY" = "yes" ]; then
  cat <<EOF

[dry-run] 将在 ${HOST} 上执行:
  cd ${RPATH}
  uv sync --python ${PY} --no-build
  pkill -f 'uvicorn ${APP}' ; sleep 2
  ${ENV_NAME:+APP_ENV=${ENV_NAME} }nohup .venv/bin/uvicorn ${APP} --host 127.0.0.1 --port ${PORT} > uvicorn.log 2>&1 &
  sleep ${TIMEOUT} && tail -n 10 uvicorn.log
  ${HEALTH:+curl 验证: ${HEALTH}}
EOF
  exit 0
fi

ssh "$HOST" "APP='${APP}' PORT='${PORT}' ENV_NAME='${ENV_NAME}' PY='${PY}' APP_DIR='${RPATH}' HEALTH='${HEALTH}' TIMEOUT='${TIMEOUT}' bash -s" <<'REMOTE'
set -uo pipefail

cd "${APP_DIR}" || { echo "目录不存在: ${APP_DIR}"; exit 1; }

echo
echo "===== 1. 环境检查 ====="
if [ -x .venv/bin/python ]; then
  .venv/bin/python -V
else
  echo "警告: .venv/bin/python 不可执行"
  echo "      若是从 macOS 拷来的 venv，请删除 .venv 后重新 uv sync"
fi

echo
echo "===== 2. 安装依赖（仅 wheel）====="
if ! uv sync --python "${PY}" --no-build; then
  echo "依赖安装失败（常见原因：某依赖没有 glibc 兼容 wheel）" >&2
  exit 1
fi

echo
echo "===== 3. 重启服务 ====="
pkill -f "uvicorn ${APP}" || true
sleep 2

PREFIX=""
[ -n "${ENV_NAME}" ] && PREFIX="APP_ENV=${ENV_NAME}"
if [ -n "${PREFIX}" ]; then
  env ${PREFIX} nohup .venv/bin/uvicorn "${APP}" --host 127.0.0.1 --port "${PORT}" > uvicorn.log 2>&1 &
else
  nohup .venv/bin/uvicorn "${APP}" --host 127.0.0.1 --port "${PORT}" > uvicorn.log 2>&1 &
fi
NEW_PID=$!
echo "新 PID: ${NEW_PID}"

echo
echo "===== 4. 启动日志（等待 ${TIMEOUT}s）====="
sleep "${TIMEOUT}"
tail -n 10 uvicorn.log

if ! kill -0 "${NEW_PID}" 2>/dev/null; then
  echo
  echo "启动失败：进程已退出。完整日志如下：" >&2
  tail -n 40 uvicorn.log >&2
  exit 2
fi

echo
echo "===== 5. 端口监听 ====="
ss -lntp 2>/dev/null | grep ":${PORT}\b" || echo "警告: 端口 ${PORT} 未监听"

echo
echo "===== 6. 健康检查 ====="
if [ -n "${HEALTH}" ]; then
  FAIL=0
  OLD_IFS="$IFS"; IFS=','
  for u in ${HEALTH}; do
    code="$(curl -s -o /dev/null -w '%{http_code}' --max-time 8 "$u")"
    printf '  %-52s -> %s\n' "$u" "$code"
    [ "$code" = "200" ] || FAIL=1
  done
  IFS="$OLD_IFS"
  if [ "$FAIL" = "1" ]; then
    echo "存在非 200 地址，最近日志：" >&2
    tail -n 20 uvicorn.log >&2
    exit 3
  fi
else
  echo "未提供 --health，跳过"
fi

echo
echo "部署完成。"
REMOTE
