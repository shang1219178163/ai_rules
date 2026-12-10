# 本地项目上传虚拟机检查清单（完整版）

## 零、一页速查

```bash
# ① 本地：只同步代码
bash scripts/sync_backend.sh <本地backend目录> <user@host:/远程/backend>

# ② 服务器：重建环境（禁止源码编译）
cd <远程backend>
uv sync --python 3.13 --no-build

# ③ 服务器：重启并验收
pkill -f 'uvicorn app.main:app'; sleep 2
nohup .venv/bin/uvicorn app.main:app --host 127.0.0.1 --port 8001 > uvicorn.log 2>&1 &
sleep 5
curl -s -o /dev/null -w "%{http_code}\n" http://127.0.0.1:8010/api/presets   # 期望 200
```

---

## 一、上传前（本地）

### 1.1 代码自检

- [ ] `git status` 干净，或明确知道哪些改动要上传
- [ ] 本地能正常启动：`uv run uvicorn app.main:app --port 8011`
- [ ] 数据库迁移脚本齐全（`alembic/versions/` 有新增时记得带）
- [ ] 新增依赖已写进**服务器版** `pyproject.toml`
- [ ] 代码没有引入 macOS 专有路径（`/Users/...`）或平台相关二进制

### 1.2 必须排除的文件

| 路径 | 原因 |
|---|---|
| `.venv/` | 跨平台必死：macOS 是 Mach-O 二进制，Linux 无法执行 |
| `.env`（及 `.env.local`/`.env.dev`） | 当前机器私有的运行配置，覆盖会导致 500；`.env.prod`、`.env.example` 等部署模板**会同步** |
| `uv.lock` | 各机器按自己的平台解析，避免锁文件互相覆盖（`pyproject.toml` 可以同步） |
| `.python-version` | 服务器用 uv 托管的 Python |
| `__pycache__/`、`*.pyc` | 字节码残留 |
| `docs/` | 仅本地文档，服务器运行不需要 |
| `.idea/`、`.ruff_cache/`、`.DS_Store` | 编辑器/系统垃圾 |
| `CHANGELOG.md` | 服务器侧有自己的变更记录 |

### 1.3 依赖配置用平台标记统一

一份 `pyproject.toml` 两边共用，用环境标记表达平台差异，这样新增依赖同步后服务器自动生效：

```toml
[project]
name = "backend"
version = "0.1.0"
requires-python = ">=3.13, <3.14"
dependencies = [
    "aiomysql>=0.3.2",
    "cryptography>=50.0.2",
    "fastapi>=0.165.0",
    # CentOS 7 的 glibc 2.17 没有 greenlet 3.5.x 的 wheel，Linux 固定 3.2.5；
    # macOS/Windows 无此限制，使用 3.5.6+
    "greenlet==3.2.5; sys_platform == 'linux'",
    "greenlet>=3.5.6; sys_platform != 'linux'",
    "openai>=3.59.0",
    "pydantic>=2.14.4",
    "python-dotenv>=1.2.4",
    "sqlalchemy[asyncio]>=2.1.9",
    "starlette>=1.10.0",
    "uvicorn>=0.54.0",
]

[dependency-groups]
dev = [
    "alembic>=1.20.1",
    "sqlacodegen>=4.0.4",
]
```

> 两边都统一到 Python 3.13；未使用的包（如 `apiresponse`、`dbsession`、第三方 `datetime`）直接剔除。`uv.lock` 不同步，`uv sync` 会在目标机按平台重新解析。

### 1.4 环境变量策略

- [ ] `.env` **只改不传**，服务器侧维护；`.env.prod` 这类部署配置正常同步
- [ ] 新增变量先在服务器 `.env` 手工补上，再改代码
- [ ] `DATABASE_URL` 密码以 MySQL 实际密码为准

---

## 二、上传

- [ ] 使用 `scripts/sync_backend.sh` 同步后端（排除项齐全）
- [ ] 或直接用 `scripts/deploy_backend.sh --from <本地目录>` 一步完成同步+部署+验收
- [ ] 前端静态文件用 `scripts/sync_frontend.sh` 一条命令完成（自动备份 + 权限 + 验证）
- [ ] 上传后确认文件时间：`ssh <host> 'ls -lt <远程backend>/app | head -5'`
- [ ] **不要用文件管理器整目录拖拽**，会覆盖 `.venv`、`.env`

---

## 三、上传后（服务器）

### 3.1 环境基线

```bash
python3 -V 2>/dev/null || true          # 系统 Python 通常是 3.6，不使用
uv --version
uv python list | grep 3.13
ldd --version | head -1                  # CentOS 7 = glibc 2.17
gcc --version | head -1
```

- [ ] `uv` 可用，且能看到 3.13
- [ ] 已知 glibc 版本，依赖需有对应 wheel

### 3.2 重建虚拟环境

```bash
cd <远程backend>
uv sync --python 3.13 --no-build --dry-run   # 预检，不写盘
uv lock                                       # 仅当依赖有变更
uv sync --python 3.13 --no-build
```

- [ ] 无 “building” 过程（全程 wheel）
- [ ] `.venv/bin/python -V` 为 3.13.x
- [ ] `pyvenv.cfg` 的 `home` 指向 `/root/.local/share/uv/...`

### 3.3 数据库

```bash
.venv/bin/python - <<'PY'
import asyncio, os
from dotenv import load_dotenv
load_dotenv('.env')
from sqlalchemy.ext.asyncio import create_async_engine
from sqlalchemy import text
async def main():
    eng = create_async_engine(os.environ['DATABASE_URL'])
    async with eng.connect() as c:
        print("DB OK:", (await c.execute(text('select 1'))).scalar())
    await eng.dispose()
asyncio.run(main())
PY
```

- [ ] 输出 `DB OK: 1`
- [ ] 报 `1045 Access denied` → 服务器 `.env` 密码错误，**不要从本地同步**

### 3.4 前端与 SELinux

```bash
chmod -R 755 /var/www/<项目>/frontend
chown -R root:root /var/www/<项目>

semanage fcontext -a -t httpd_sys_content_t "/var/www/<项目>(/.*)?"
restorecon -Rv /var/www/<项目>

sudo -u nobody test -r /var/www/<项目>/frontend/html/index.html && echo READABLE
```

- [ ] 前端不在 `/root` 下
- [ ] Enforcing 模式下标签为 `httpd_sys_content_t`
- [ ] `root` 指向 `index.html` 所在层级（注意 `html/`、`dist/`）

### 3.5 启动服务

```bash
cd <远程backend>
pkill -f 'uvicorn <入口>' || true
sleep 2
nohup .venv/bin/uvicorn <入口> --host 127.0.0.1 --port <端口> > uvicorn.log 2>&1 &
sleep 5 && tail -n 10 uvicorn.log
```

- [ ] 日志出现 `Application startup complete`
- [ ] 端口未被占用：`ss -lntp | grep -E ':(8000|8001|8010)\b'`
- [ ] 绑定 `127.0.0.1`，无 `--reload`

### 3.6 验收矩阵

```bash
for u in http://127.0.0.1:8010/ http://127.0.0.1:8010/api/presets \
         http://127.0.0.1:8010/api/sessions \
         http://127.0.0.1/ http://127.0.0.1/api/health; do
  printf '%-45s -> %s\n' "$u" "$(curl -s -o /dev/null -w '%{http_code}' --max-time 5 "$u")"
done
```

- [ ] 前端首页 200
- [ ] API 列表接口 200 且数据真实
- [ ] nginx 反代链路 200（不是 502/504）
- [ ] 浏览器实际打开一次，样式/脚本正常

---

## 四、常见故障对照表

| 现象 | 根因 | 处理 |
|---|---|---|
| `Permission denied (os error 13)` | `.venv` 是 macOS 二进制 | 删 `.venv` 重建 |
| `has no binary distribution` | 依赖只有 sdist | 移除该依赖或允许构建 |
| `non-trivial designated initializers` | glibc 2.17 无 wheel + gcc 4.8.5 | 钉 `greenlet==3.2.5` |
| 接口 500 `服务器异常` | 数据库密码错 | 修服务器 `.env` |
| nginx 404 + 日志 `(13)` | 目录权限 / SELinux | 迁出 `/root` + `restorecon` |
| `[Errno 98] Address already in use` | 端口冲突 | `ss -lntp` 定位 |
| nginx 502 | 上游未启动/地址不符 | 先 `curl` 直连后端 |
| 页面无样式 | `root` 层级错 | 指到 `index.html` 目录 |

---

## 五、回滚

```bash
cd <远程backend>
cp pyproject.toml pyproject.toml.bak_$(date +%Y%m%d_%H%M%S)
cp uv.lock uv.lock.bak_$(date +%Y%m%d_%H%M%S)
mv .venv .venv.bak_$(date +%Y%m%d_%H%M%S)

# 出问题时
rm -rf .venv && mv .venv.bak_<时间戳> .venv
cp pyproject.toml.bak_<时间戳> pyproject.toml
cp uv.lock.bak_<时间戳> uv.lock
pkill -f 'uvicorn <入口>'
nohup .venv/bin/uvicorn <入口> --host 127.0.0.1 --port <端口> > uvicorn.log 2>&1 &
```

---

## 六、变更记录

- [ ] 服务器侧修改依赖或环境后，在 `backend/CHANGELOG.md` 顶部追加条目
- [ ] 本地与服务器配置分叉时，注明原因（如 greenlet 版本约束）
