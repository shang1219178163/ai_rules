#!/usr/bin/env bash
# 部署前预检：Docker/Compose 版本、目录与 compose 文件、端口占用、Docker 磁盘、现有容器。
# 只读检查，不改服务器任何文件。
#
# 用法:
#   preflight.sh <user@host> <远程栈目录> [--ports=80,8010,8000,8001,3306,3307]
#
# 示例:
#   preflight.sh root@192.168.150.101 /root/ai-partner
set -euo pipefail

usage() {
  cat >&2 <<'EOF'
用法: preflight.sh <user@host> <远程栈目录> [--ports=80,8010,8000,8001,3306,3307]

检查项：docker / docker compose v2、目录与 docker-compose.yml、端口占用、
Docker 数据盘空间、robot/partner 相关容器。
EOF
  exit 1
}

HOST=""
DIR=""
PORTS="80,8010,8000,8001,3306,3307"

for arg in "$@"; do
  case "$arg" in
    --ports=*) PORTS="${arg#*=}" ;;
    -h|--help) usage ;;
    -*)
      echo "未知参数: $arg" >&2
      usage
      ;;
    *)
      if [ -z "$HOST" ]; then
        HOST="$arg"
      elif [ -z "$DIR" ]; then
        DIR="$arg"
      else
        echo "多余参数: $arg" >&2
        usage
      fi
      ;;
  esac
done

if [ -z "$HOST" ] || [ -z "$DIR" ]; then
  usage
fi

echo "===== 预检 ${HOST}:${DIR} ====="

ssh -o BatchMode=yes -o ConnectTimeout=8 "$HOST" \
  "DIR='${DIR}' PORTS='${PORTS}' bash -s" <<'REMOTE'
set -uo pipefail
fail=0
say() { printf '%s\n' "$*"; }

say ""
say "== Docker =="
if command -v docker >/dev/null 2>&1; then
  docker --version
  if docker compose version >/dev/null 2>&1; then
    docker compose version
  elif command -v docker-compose >/dev/null 2>&1; then
    say "⚠️  只有 docker-compose v1；本技能脚本要求 Compose v2（docker compose）"
    fail=1
  else
    say "❌ docker compose 不可用"
    fail=1
  fi
else
  say "❌ docker 未安装"
  fail=1
fi

say ""
say "== 目录 =="
if [ -d "$DIR" ]; then
  say "✅ ${DIR}"
  if [ -f "$DIR/docker-compose.yml" ]; then
    say "✅ docker-compose.yml"
  else
    say "❌ 缺少 ${DIR}/docker-compose.yml"
    fail=1
  fi
else
  say "❌ 目录不存在: ${DIR}"
  fail=1
fi

say ""
say "== 端口占用（127.0.0.1 绑定是预期值，0.0.0.0 需要警惕）=="
if command -v ss >/dev/null 2>&1; then
  for port in ${PORTS//,/ }; do
    line=$(ss -lntp 2>/dev/null | awk -v p=":${port}" '$4 ~ p"$" {print $4"  "$6; exit}')
    if [ -n "$line" ]; then
      say "  ${port} 已监听: ${line}"
    else
      say "  ${port} 空闲"
    fi
  done
else
  say "⚠️  没有 ss 命令，跳过端口检查"
fi

say ""
say "== Docker 数据盘 =="
if [ -d /var/lib/docker ] && df -Pk /var/lib/docker >/dev/null 2>&1; then
  avail_kb=$(df -Pk /var/lib/docker | awk 'NR==2 {print $4}')
  avail_h=$(df -Ph /var/lib/docker | awk 'NR==2 {print $4}')
  say "  可用空间: ${avail_h}"
  if [ "${avail_kb}" -lt 2097152 ]; then
    say "  ⚠️  可用空间不足 2GB，镜像构建可能失败"
  fi
else
  say "⚠️  无法读取 /var/lib/docker 空间"
fi

say ""
say "== 现有容器 =="
if command -v docker >/dev/null 2>&1; then
  if ! docker ps -a --format '  {{.Names}}  {{.Status}}' | grep -E 'robot|partner'; then
    say "  无 robot/partner 容器"
  fi
fi

if [ "$fail" -eq 0 ]; then
  say ""
  say "✅ 预检通过"
else
  say ""
  say "❌ 预检失败，请先修复上面的问题"
fi
exit "$fail"
REMOTE
