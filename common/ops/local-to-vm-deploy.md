---
name: local-to-vm-deploy
description: 把本地 Python/uv 项目（macOS 开发）上传到 CentOS 7 等旧 glibc 虚拟机并完成部署验收。适用于同步代码到虚拟机/服务器、重建 venv、排查 uv sync 失败（Permission denied os error 13、no binary distribution、greenlet 报 non-trivial designated initializers）、上传后 404/500/502、SELinux 权限、端口冲突等场景。触发词：上传虚拟机、同步到服务器、部署到 CentOS、venv 报错、glibc 太旧、wheel 不可用、跨平台虚拟环境。
alwaysApply: false
---

# 本地项目 → 虚拟机部署

把本地开发目录同步到虚拟机（典型为 CentOS 7，glibc 2.17）并完成可用性验收的标准流程。核心原则：**只传代码，环境在目标机重建，配置文件两边分家。**

> 技能资产：`scripts/` 与 `references/` 位于本技能目录；ai_rules 副本对应 `common/ops/local-to-vm-deploy/`。

## 铁律（违反必踩坑）

1. **`.venv` 永不跨机复制**。macOS 的 `python` 是 Mach-O 二进制，Linux 无法执行，报 `Permission denied (os error 13)`。必须 `uv sync` 重建。
2. **`.env` 由服务器侧维护**（同步时排除）；`.env.prod`、`.env.example` 等部署模板正常同步。
3. **`pyproject.toml` 用平台标记统一**：greenlet 在 Linux 钉 `3.2.5`、其他平台用新版；`uv.lock` 不同步，由各机器自行解析。
4. **CentOS 7（glibc 2.17）：`greenlet==3.2.5`**。3.5.x 只有 `manylinux_2_28` wheel，会退回源码编译；gcc 4.8.5 编不了（`非平凡指定初始化器`）。
5. **静态文件不放 `/root`**。nginx worker 进不去（700 权限），且 `try_files` 会把权限错误伪装成 404。
6. **后端只绑 `127.0.0.1`，不加 `--reload`**，对外统一走 nginx。

## 五步流程

### 第 0 步：摸清目标机基线（首次或换机）

```bash
ssh <user>@<host> 'ldd --version | head -1; uv --version; uv python list | grep 3.13; gcc --version | head -1'
```

- glibc 2.17 → 只能用 `manylinux2014` 及更早的 wheel
- 系统 Python 通常是 3.6，忽略；用 uv 托管的 3.13

### 第 1 步：本地预检

- `git status` 确认改动范围
- 本地能启动：`uv run uvicorn app.main:app --port 8011`
- 新增依赖已写进**服务器版** `pyproject.toml`
- 确认要排除的文件清单（`references/checklist.md` §1.2）

统一 `pyproject.toml` 要点（一份配置，平台标记区分）：

```toml
requires-python = ">=3.13, <3.14"
# glibc 2.17 无 3.5.x wheel，Linux 固定 3.2.5；macOS/Windows 用新版
"greenlet==3.2.5; sys_platform == 'linux'",
"greenlet>=3.5.6; sys_platform != 'linux'",
# 剔除代码未使用的包（apiresponse 只有 sdist，dbsession 会拖 psycopg2，
# 第三方 datetime 会遮蔽标准库）
```

### 第 2 步：同步代码

```bash
bash scripts/sync_backend.sh <本地backend目录> <user@host:/远程/backend>
```

脚本已排除 `.venv`、`.env`、`uv.lock`、`docs`、`__pycache__` 等；`pyproject.toml` 会同步，新增依赖能自动带到服务器。
**不要用 FinalShell 文件管理器整目录拖拽**——它会连环境文件一起覆盖。

**前端静态文件**（如果项目有独立前端目录）用配套脚本一步到位：

```bash
bash scripts/sync_frontend.sh <本地frontend目录> <user@host:/远程frontend目录> \
  --verify=http://127.0.0.1:<端口>/,http://127.0.0.1:<端口>/style.css
```

自动完成：备份 → 同步（rsync 或 tar over ssh）→ 权限归一 root:root 755 → curl 验证。静态文件**无需 reload nginx**，落盘即生效。

### 第 3 步：服务器重建环境

```bash
ssh <user>@<host>
cd <远程backend>

# 预检（不写盘），有源码包会立刻暴露
uv sync --python 3.13 --no-build --dry-run

# 正式安装（有依赖变更才需要 uv lock）
uv lock
uv sync --python 3.13 --no-build
```

验收：`.venv/bin/python -V` 为 3.13.x，`pyvenv.cfg` 的 `home` 指向 `/root/.local/share/uv/...`（不是 `/Users/...`）。

### 第 4 步：启动与验收

**推荐用一条命令完成第 3、4 步**（装依赖 → 重启 → 日志 → 健康检查）：

```bash
bash scripts/deploy_backend.sh <user@host:/远程backend> \
  --from <本地backend目录> \          # 可选：先同步
  --app app.main:app --port 8001 \
  --env prod \                        # 可选：设置 APP_ENV
  --health "http://127.0.0.1:8010/,http://127.0.0.1:8010/api/presets"
```

失败时脚本会打印完整日志并以非 0 退出；任一 URL 非 200 即判失败。

手动方式：```bash
pkill -f 'uvicorn <入口>'; sleep 2
nohup .venv/bin/uvicorn <入口> --host 127.0.0.1 --port <端口> > uvicorn.log 2>&1 &
sleep 5 && tail -n 10 uvicorn.log
```

```bash
bash scripts/check_remote.sh <user>@<host> <远程backend目录> <入口> <端口> [健康检查URL]
```

验收矩阵至少覆盖：前端首页、API 列表接口、数据库读写、nginx 反代链路。

### 第 5 步：记录

在服务器 `backend/CHANGELOG.md` 顶部追加条目：日期时间 + 变更 + 验证结果。

## 故障速查

| 现象 | 根因 | 处理 |
|---|---|---|
| `Permission denied (os error 13)` 查询 `.venv/bin/python` | venv 从 macOS 拷来（Mach-O） | 删除 `.venv` 后 `uv sync --python 3.13 --no-build` |
| `... has no binary distribution` | 依赖只有 sdist（如 apiresponse） | 代码未使用时从 pyproject 移除 |
| greenlet 报 `non-trivial designated initializers` | glibc 2.17 无 wheel + gcc 4.8.5 | 钉 `greenlet==3.2.5` |
| 接口全 500 `{"code":500,...}` | 数据库密码错（`.env` 被覆盖） | 服务器侧修正 `DATABASE_URL` |
| nginx 404 且日志 `(13: Permission denied)` | 站点目录在 `/root` 或 SELinux 标签错 | 迁到 `/var/www`，`chmod 755`，`restorecon` |
| `[Errno 98] Address already in use` | 端口被 nginx/另一后端占用 | `ss -lntp \| grep <端口>` |
| nginx 502 `Connection refused` | 上游未启动或地址不符 | 先 `curl` 直连后端 |
| 页面无样式/脚本 | `root` 与 `index.html` 层级不符 | 指到 `index.html` 所在目录 |

## 资源

- `references/checklist.md` — 完整勾选式清单（上传前/后、SELinux、数据库、回滚）
- `scripts/sync_backend.sh` — 后端代码同步（带排除项，rsync/tar 自动降级）
- `scripts/sync_frontend.sh` — 前端静态文件部署（备份 + 同步 + 权限 + 验证）
- `scripts/deploy_backend.sh` — 后端一步部署（同步 + 装依赖 + 重启 + 健康检查）
- `scripts/check_remote.sh` — 远程环境与端口检查
