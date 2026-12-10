---
name: docker-compose-deploy
description: 用 Docker Compose 把多个 Python/uv 后端 + nginx 前端部署到 Linux 虚拟机/服务器。覆盖独立 MySQL 容器、数据卷与网络隔离、健康检查、数据库迁移、备份、验收与回滚。触发场景：docker compose 部署、部署到虚拟机/服务器、多项目一起部署、独立 MySQL、重建/升级容器、端口冲突、容器 unhealthy、旧数据迁移、上线验收。不适用于不使用 Docker 的 venv 部署（那用 local-to-vm-deploy）。
alwaysApply: false
---

# Docker Compose 多项目部署

把「每个项目一个 compose 栈」的部署过程固化：**同步 → 构建启动 → 迁移 → 验收 → 备份**。
本技能基于 ai-partner + robot 双栈实战（CentOS 7 + Docker Compose v2 + FastAPI/uv + MySQL 8 + nginx）。

> 技能资产：`scripts/` 与 `references/` 位于本技能目录；ai_rules 副本对应 `common/ops/docker-compose-deploy/`。

## 适用边界

- 适用：Linux 服务器（含 CentOS 7）、两个及以上独立项目、需要各自 MySQL、前端由 nginx 托管并反代 `/api`。
- 不适用：服务器上直接 `uv sync` + `uvicorn`（无 Docker）的部署，用 `local-to-vm-deploy`。
- 不适用：Kubernetes / Swarm 编排。

## 部署模型

| 项目 | 后端 | MySQL | 前端 | 对外 |
| --- | --- | --- | --- | --- |
| robot | `127.0.0.1:8000` | `127.0.0.1:3306`，卷 `robot_mysql_data` | `80:80` | `http://<IP>/` |
| ai-partner | `127.0.0.1:8001` | `127.0.0.1:3307`，卷 `partner_mysql_data` | `8010:80` | `http://<IP>:8010/` |

- 每个项目**独立**：自己的 MySQL 容器、命名卷、bridge 网络（`robot-net` / `partner-net`）。
- 后端和数据库只绑 `127.0.0.1`；对外只开放 nginx 端口。
- 前端 nginx 静态托管，`/api/` 反代到同栈后端 service 名。

## 铁律

1. **一项目一 MySQL**。不要共用数据库实例；卷名固定（`name:`），否则 Compose 前缀会让卷名漂移。
2. **数据库绝不暴露到局域网**。端口映射写 `127.0.0.1:3307:3306`，不写 `3307:3306`。IDE 远程连接走 SSH 隧道：
   `ssh -L 3307:127.0.0.1:3307 root@<host>`。
3. **容器内连库必须用 service 名**（`partner-mysql`），不能用 `127.0.0.1`——容器里的 loopback 是容器自己。
4. **`.env.prod` 双注入**：`env_file:` 注入进程环境，同时挂载到 `/app/.env.prod`。应用启动会检查该文件是否存在，只给 `env_file` 会直接 `RuntimeError`。
5. **Python 版本由镜像锁死**：`FROM python:3.13.0-slim`；`pyproject.toml` 保持 `>=3.13,<3.14`，不要强锁 3.13.0（本机没有该解释器时 `uv lock/sync` 会失败）。
6. **禁止 `docker compose down -v`**。`-v` 会删 MySQL 数据卷；普通 `down` 只删容器和网络。
7. **MySQL 容器重建后必须重启后端**：连接池里的旧连接会报 `Lost connection to MySQL server`。
8. **Alembic 迁移不在运行镜像里**，用 `migrate.sh`；旧库已有表但没有 `alembic_version` 时先 `alembic stamp head`。
9. **`.env.prod` 含明文密钥，永远不入 git、不外传**。

## 五步流程

### 第 0 步：预检

```bash
bash scripts/preflight.sh root@192.168.150.101 /root/ai-partner
bash scripts/preflight.sh root@192.168.150.101 /root/robot
```

检查 Docker/Compose 版本、目录与 compose 文件、端口占用、Docker 磁盘空间、现有容器。

### 第 1 步：同步代码

```bash
bash scripts/sync_stack.sh \
  "/Users/shang/AI应用开发/homework/Python核心语法/docker-compose/ai-partner" \
  root@192.168.150.101:/root/ai-partner
```

- 服务器没有 `rsync` 时用 `tar over ssh`，自动排除 `.git/.idea/.venv/__pycache__/.env/*.log/*.bak*`。
- `.env`（开发用）不同步；**`.env.prod` 会同步**。
- 默认先备份远端目录到 `~/backups/docker-compose/`，`--no-backup` 可跳过。

### 第 2 步：构建并启动

```bash
bash scripts/deploy_stack.sh root@192.168.150.101:/root/ai-partner \
  --health "http://127.0.0.1:8010/,http://127.0.0.1:8010/api/presets"

bash scripts/deploy_stack.sh root@192.168.150.101:/root/robot \
  --health "http://127.0.0.1/,http://127.0.0.1:8000/openapi.json"
```

执行 `docker compose config -q` → `up -d --build` → 轮询容器状态与 healthcheck → 验证 URL。
失败时自动打印 `docker compose ps` 与最近 80 行日志，并以非 0 退出。

### 第 3 步：数据库迁移（首次或表结构变更）

```bash
bash scripts/migrate.sh root@192.168.150.101:/root/ai-partner/backend
# 旧库已有表、只缺 alembic_version 时：
bash scripts/migrate.sh root@192.168.150.101:/root/ai-partner/backend --stamp
```

优先用宿主机 `uv run alembic`；没有 uv 时自动退到 `docker run`（镜像内装 alembic，网络走 host）。

### 第 4 步：验收与备份

```bash
bash scripts/verify_stack.sh root@192.168.150.101
bash scripts/backup_mysql.sh root@192.168.150.101 --keep=14
```

验收覆盖：容器是否 Up/healthy、6 个 HTTP 端点是否 200、数据库端口是否仅本机、启动日志是否显示
`配置环境: prod | 加载文件: .env.prod`。

### 第 5 步：记录

在项目 `CHANGELOG.md`（或部署目录 `CHANGELOG.md`）顶部追加：日期时间 + 变更内容 + 验收结果 + 回滚点。

## 一键部署

```bash
bash scripts/deploy_all.sh \
  "/Users/shang/AI应用开发/homework/Python核心语法/docker-compose" \
  root@192.168.150.101:/root \
  --stack=all
```

依次同步并启动 `ai-partner`、`robot` 两个栈，最后统一验收。可选 `--skip-sync`、`--skip-build`、`--skip-verify`。

## 脚本速查

| 脚本 | 作用 |
| --- | --- |
| `scripts/preflight.sh` | 远程 Docker/端口/磁盘/容器预检 |
| `scripts/sync_stack.sh` | 本地栈目录 → 服务器（tar over ssh，带备份） |
| `scripts/deploy_stack.sh` | `compose up -d --build` + 等待健康 + URL 验证 |
| `scripts/verify_stack.sh` | 容器、HTTP、端口绑定、启动日志验收 |
| `scripts/backup_mysql.sh` | 按容器备份各项目数据库，带保留天数 |
| `scripts/migrate.sh` | Alembic 迁移 / stamp（uv 或 docker 两种执行方式） |
| `scripts/deploy_all.sh` | 多栈一键：同步 + 启动 + 验收 |

## 故障速查

| 现象 | 根因 | 处理 |
| --- | --- | --- |
| `network <name> not found` | compose 引用 external 网络但未创建 | 改为各栈独立网络，或先启动创建方 |
| `Lost connection to MySQL server` | MySQL 容器重建，后端连接池仍握旧连接 | `docker compose restart <backend>` |
| `Illegal mix of collations` | 新旧库排序规则不同（`unicode_ci` vs `0900_ai_ci`） | 比较列显式 `COLLATE utf8mb4_unicode_ci` |
| Alembic 报表已存在 | 旧库有表但无 `alembic_version` | `alembic stamp head` |
| `APP_ENV=prod，但未找到配置文件` | 只配了 `env_file`，没挂载 `/app/.env.prod` | compose 增加只读挂载 |
| 构建报 `No interpreter found for Python ==3.13.0` | `uv` 要下载解释器且网络被断 | 基础镜像用 `python:3.13.0-slim` + `ENV UV_PYTHON_DOWNLOADS=never` |
| 403/权限错误、静态页 404 | 目录挂在 `/root` 或权限 700 | 前端目录 `chmod 755`，或交给容器内 nginx 挂载 |
| 端口被占 | 宿主机旧 uvicorn / 旧容器 | `ss -lntp \| grep <端口>`，先停旧进程 |
| JDBC 外网连不上 3307 | 端口只绑 127.0.0.1 | 用 SSH 隧道，不要改成 `0.0.0.0` |
| 容器 healthy 但页面 502 | nginx upstream 名字/端口不对 | 检查 `proxy_pass http://<service>:<port>` 与容器内监听端口 |

更多细节见 `references/troubleshooting.md`。

## 资源

- `references/checklist.md` — 首次部署、迁移、回滚、安全验收清单
- `references/troubleshooting.md` — 实战错误与修复步骤
- `references/compose-template.yml` — 双栈 compose 模板（含注释）
