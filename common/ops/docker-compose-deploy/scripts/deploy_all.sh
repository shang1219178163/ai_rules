#!/usr/bin/env bash
# 多栈一键部署：同步 → 构建启动 → 验收。
# 只处理约定布局：<本地根>/<stack>/docker-compose.yml → <远程根>/<stack>。
#
# 用法:
#   deploy_all.sh <本地compose根目录> <user@host:/远程根目录> [选项]
#
# 选项:
#   --stack all|ai-partner|robot   默认 all
#   --skip-sync                    不同步，直接用服务器现有代码
#   --skip-build                   不重建镜像
#   --skip-verify                  跳过最终验收
#   --no-backup                    同步前不备份远端目录
#
# 示例:
#   deploy_all.sh "/Users/shang/.../docker-compose" root@192.168.150.101:/root
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
usage() {
  cat >&2 <<'EOF'
用法: deploy_all.sh <本地compose根目录> <user@host:/远程根目录> [选项]

  --stack all|ai-partner|robot  默认 all
  --skip-sync                   跳过同步
  --skip-build                  不构建镜像
  --skip-verify                 跳过验收
  --no-backup                   同步前不备份
EOF
  exit 1
}

LOCAL_ROOT=""
REMOTE_ROOT=""
STACK="all"
DO_SYNC=1
DO_BUILD=1
DO_VERIFY=1
DO_BACKUP=1

need_value() {
  if [ "$#" -lt 2 ]; then
    echo "参数 $1 缺少值" >&2
    usage
  fi
}

while [ $# -gt 0 ]; do
  case "$1" in
    --stack=*) STACK="${1#*=}"; shift ;;
    --stack) need_value "$@"; STACK="${2:-}"; shift 2 ;;
    --skip-sync) DO_SYNC=0; shift ;;
    --skip-build) DO_BUILD=0; shift ;;
    --skip-verify) DO_VERIFY=0; shift ;;
    --no-backup) DO_BACKUP=0; shift ;;
    -h|--help) usage ;;
    -*)
      echo "未知参数: $1" >&2
      usage
      ;;
    *)
      if [ -z "$LOCAL_ROOT" ]; then
        LOCAL_ROOT="$1"
      elif [ -z "$REMOTE_ROOT" ]; then
        REMOTE_ROOT="$1"
      else
        echo "多余参数: $1" >&2
        usage
      fi
      shift
      ;;
  esac
done

if [ -z "$LOCAL_ROOT" ] || [ -z "$REMOTE_ROOT" ]; then
  usage
fi

LOCAL_ROOT="${LOCAL_ROOT%/}"
REMOTE_ROOT="${REMOTE_ROOT%/}"
HOST="${REMOTE_ROOT%%:*}"
REMOTE_BASE="${REMOTE_ROOT#*:}"

if [ "$HOST" = "$REMOTE_ROOT" ] || [ -z "$REMOTE_BASE" ]; then
  echo "远程根目录格式应为 user@host:/path" >&2
  exit 1
fi

case "$STACK" in
  all) STACKS="ai-partner robot" ;;
  ai|ai-partner) STACKS="ai-partner" ;;
  robot) STACKS="robot" ;;
  *)
    echo "未知 stack: $STACK（可选 all / ai-partner / robot）" >&2
    exit 1
    ;;
esac

echo "===== 一键部署 ${LOCAL_ROOT} → ${REMOTE_ROOT}（${STACKS}）====="

failed=0
for stack in $STACKS; do
  echo
  echo "########## ${stack} ##########"

  if [ ! -f "${LOCAL_ROOT}/${stack}/docker-compose.yml" ]; then
    echo "❌ 本地缺少 ${LOCAL_ROOT}/${stack}/docker-compose.yml" >&2
    failed=1
    continue
  fi

  if [ "$DO_SYNC" -eq 1 ]; then
    if [ "$DO_BACKUP" -eq 0 ]; then
      NO_BACKUP="--no-backup"
    else
      NO_BACKUP=""
    fi
    if ! bash "${SCRIPT_DIR}/sync_stack.sh" \
        "${LOCAL_ROOT}/${stack}" \
        "${HOST}:${REMOTE_BASE}/${stack}" \
        ${NO_BACKUP}; then
      echo "❌ ${stack} 同步失败" >&2
      failed=1
      continue
    fi
  fi

  case "$stack" in
    ai-partner)
      HEALTH="http://127.0.0.1:8010/,http://127.0.0.1:8010/api/presets"
      ;;
    robot)
      HEALTH="http://127.0.0.1/,http://127.0.0.1:8000/openapi.json"
      ;;
  esac

  if [ "$DO_BUILD" -eq 0 ]; then
    NO_BUILD="--no-build"
  else
    NO_BUILD=""
  fi

  if ! bash "${SCRIPT_DIR}/deploy_stack.sh" \
      "${HOST}:${REMOTE_BASE}/${stack}" \
      --health "$HEALTH" \
      ${NO_BUILD}; then
    echo "❌ ${stack} 部署失败" >&2
    failed=1
  fi
done

if [ "$DO_VERIFY" -eq 1 ] && [ "$failed" -eq 0 ]; then
  echo
  echo "########## 统一验收 ##########"
  if ! bash "${SCRIPT_DIR}/verify_stack.sh" "$HOST"; then
    failed=1
  fi
fi

if [ "$failed" -eq 0 ]; then
  echo
  echo "✅ 全部完成"
else
  echo
  echo "❌ 存在失败项，请查看上面的日志" >&2
  exit 1
fi
