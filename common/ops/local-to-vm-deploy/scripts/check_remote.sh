#!/usr/bin/env bash
# 远程检查虚拟机上的部署状态：系统基线、venv、依赖预检、端口、可选健康检查 URL。
# 用法: check_remote.sh <user@host> <远程backend目录> [入口] [端口] [健康检查URL]
set -euo pipefail

if [ $# -lt 2 ]; then
  echo "用法: $0 <user@host> <远程backend目录> [入口] [端口] [健康检查URL]" >&2
  exit 1
fi

HOST="$1"
APP_DIR="$2"
ENTRY="${3:-app.main:app}"
PORT="${4:-8001}"
HEALTH_URL="${5:-}"

ssh "${HOST}" "APP_DIR='${APP_DIR}' ENTRY='${ENTRY}' PORT='${PORT}' HEALTH_URL='${HEALTH_URL}' bash -s" <<'REMOTE'
set -uo pipefail

echo "===== 系统基线 ====="
ldd --version 2>/dev/null | head -1
uv --version 2>/dev/null || echo "uv 未安装"
gcc --version 2>/dev/null | head -1

echo
echo "===== 虚拟环境 ====="
cd "${APP_DIR}" || { echo "目录不存在: ${APP_DIR}"; exit 1; }
if [ -x .venv/bin/python ]; then
  .venv/bin/python -V
  grep -E '^home' .venv/pyvenv.cfg 2>/dev/null || true
else
  echo "venv 缺失或不可执行（若是 macOS 的 Mach-O 文件，请删除后 uv sync 重建）"
fi

echo
echo "===== 依赖预检（不写盘）====="
uv sync --python 3.13 --no-build --dry-run 2>&1 | tail -3

echo
echo "===== 数据库连接 ====="
if [ -f .env ] && [ -x .venv/bin/python ] && grep -q '^DATABASE_URL' .env; then
  .venv/bin/python - <<'PY'
import asyncio, os
try:
    from dotenv import load_dotenv
    load_dotenv('.env')
    from sqlalchemy.ext.asyncio import create_async_engine
    from sqlalchemy import text
except Exception as e:
    print("跳过（缺少依赖）:", e)
    raise SystemExit(0)

async def main():
    eng = create_async_engine(os.environ['DATABASE_URL'])
    try:
        async with eng.connect() as c:
            print("DB OK:", (await c.execute(text('select 1'))).scalar())
    except Exception as e:
        print("DB FAIL:", type(e).__name__, str(e)[:160])
    finally:
        await eng.dispose()

asyncio.run(main())
PY
else
  echo "未配置 DATABASE_URL，跳过"
fi

echo
echo "===== 端口监听 ====="
ss -lntp 2>/dev/null | grep ":${PORT}\b" || echo "端口 ${PORT} 未监听"

echo
echo "===== 健康检查 ====="
if [ -n "${HEALTH_URL}" ]; then
  for u in ${HEALTH_URL}; do
    printf '  %-50s -> %s\n' "$u" "$(curl -s -o /dev/null -w '%{http_code}' --max-time 5 "$u")"
  done
else
  echo "未提供 URL"
fi
REMOTE
