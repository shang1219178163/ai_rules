#!/usr/bin/env bash
# 部署验收：容器状态、HTTP 端点、数据库端口绑定、启动配置日志。
# 只读检查；任一硬性检查失败以非 0 退出。
#
# 用法:
#   verify_stack.sh <user@host> [选项]
#
# 选项:
#   --containers "a b c"   期望存在的容器名，空格分隔
#   --urls "u1,u2"         期望返回 200 的 URL
#   --db-ports 3306,3307   必须只绑定 127.0.0.1 的端口
#
# 示例:
#   verify_stack.sh root@192.168.150.101
set -euo pipefail

usage() {
  cat >&2 <<'EOF'
用法: verify_stack.sh <user@host> [选项]

  --containers "a b c"   期望容器
  --urls "u1,u2"         期望 200 的 URL
  --db-ports 3306,3307   必须只绑本机的端口
EOF
  exit 1
}

HOST=""
CONTAINERS="robot-mysql robot-backend robot-frontend partner-mysql partner-backend partner-frontend"
URLS="http://127.0.0.1/,http://127.0.0.1:8010/,http://127.0.0.1:8010/api/presets,http://127.0.0.1:8000/openapi.json,http://127.0.0.1:8001/openapi.json"
DB_PORTS="3306,3307"

need_value() {
  if [ "$#" -lt 2 ]; then
    echo "参数 $1 缺少值" >&2
    usage
  fi
}

while [ $# -gt 0 ]; do
  case "$1" in
    --containers=*) CONTAINERS="${1#*=}"; shift ;;
    --containers) need_value "$@"; CONTAINERS="${2:-}"; shift 2 ;;
    --urls=*) URLS="${1#*=}"; shift ;;
    --urls) need_value "$@"; URLS="${2:-}"; shift 2 ;;
    --db-ports=*) DB_PORTS="${1#*=}"; shift ;;
    --db-ports) need_value "$@"; DB_PORTS="${2:-}"; shift 2 ;;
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

echo "===== 验收 ${HOST} ====="

ssh -o BatchMode=yes "$HOST" \
  "CONTAINERS='${CONTAINERS}' URLS='${URLS}' DB_PORTS='${DB_PORTS}' bash -s" <<'REMOTE'
set -uo pipefail
fail=0
say() { printf '%s\n' "$*"; }

say ""
say "== 容器状态 =="
running=$(docker ps --format '{{.Names}}' 2>/dev/null || true)
for name in $CONTAINERS; do
  if printf '%s\n' "$running" | grep -qx "$name"; then
    status=$(docker inspect -f '{{if .State.Health}}{{.State.Health.Status}}{{else}}{{.State.Status}}{{end}}' "$name" 2>/dev/null || echo unknown)
    if [ "$status" = "healthy" ] || [ "$status" = "running" ]; then
      say "  ✅ ${name}  ${status}"
    else
      say "  ❌ ${name}  ${status}"
      fail=1
    fi
  else
    detail=$(docker ps -a --format '{{.Names}}  {{.Status}}' 2>/dev/null | grep "^${name}  " || true)
    say "  ❌ ${name} 未运行${detail:+（${detail}）}"
    fail=1
  fi
done

say ""
say "== HTTP 端点 =="
IFS=',' read -r -a urls <<< "$URLS"
for url in "${urls[@]}"; do
  [ -z "$url" ] && continue
  code=$(curl -s -o /dev/null -w '%{http_code}' --max-time 10 "$url" 2>/dev/null || echo 000)
  if [ "$code" = "200" ]; then
    say "  ✅ ${code}  ${url}"
  else
    say "  ❌ ${code}  ${url}"
    fail=1
  fi
done

say ""
say "== 数据库端口绑定（必须仅 127.0.0.1）=="
for port in ${DB_PORTS//,/ }; do
  addr=$(ss -lnt 2>/dev/null | awk -v p=":${port}" '$4 ~ p"$" {print $4; exit}')
  case "$addr" in
    "")
      say "  ⚠️  ${port} 未监听"
      ;;
    127.0.0.1:*|\[::1\]:*|\[::ffff:127.0.0.1\]:*)
      say "  ✅ ${port} 仅本机（${addr}）"
      ;;
    *)
      say "  ❌ ${port} 暴露在 ${addr}"
      fail=1
      ;;
  esac
done

say ""
say "== 启动配置日志 =="
if printf '%s\n' "$running" | grep -qx partner-backend; then
  line=$(docker logs partner-backend 2>&1 | grep -a '配置环境' | tail -1 || true)
  if [ -n "$line" ]; then
    say "  ✅ ${line}"
  else
    say "  ⚠️  未找到「配置环境」日志（日志可能被轮转）"
  fi
else
  say "  ⚠️  partner-backend 未运行，跳过"
fi

if [ "$fail" -eq 0 ]; then
  say ""
  say "✅ 验收通过"
else
  say ""
  say "❌ 验收失败"
fi
exit "$fail"
REMOTE
