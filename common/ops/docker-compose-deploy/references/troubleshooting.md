# 故障排查

## 构建阶段

### `No interpreter found for Python ==3.13.*`
`uv sync` 试图下载解释器，但 GitHub / python-build-standalone 被网络阻断（`tls handshake eof`）。

**修复**：基础镜像直接用 `FROM python:3.13.0-slim`，并设置：

```dockerfile
ENV UV_PYTHON_DOWNLOADS=never
```

不要要求本地 uv 也必须用 3.13.0；`pyproject.toml` 保持 `>=3.13,<3.14`。

### `Failed to download cpython-3.13.0... tls handshake eof`
同上。`uv lock` 在本地也会触发下载；不要为了锁 3.13.0 去改 `requires-python`。

### `COPY src/: not found` / 入口模块不存在
Dockerfile 的 `COPY` 路径与实际目录不一致。ai-partner 是 `COPY app/ ./app/`，robot 是 `COPY src/ ./src/`。

### pip / uv 下载慢或超时
Dockerfile 内统一清华源：

```dockerfile
ENV PIP_INDEX_URL=https://pypi.tuna.tsinghua.edu.cn/simple
ENV UV_DEFAULT_INDEX=https://pypi.tuna.tsinghua.edu.cn/simple
```

## 启动阶段

### `APP_ENV=prod，但未找到配置文件`
只写了 `env_file:`，没有把文件挂进容器。应用会检查 `backend/.env.prod` 是否存在。

```yaml
env_file:
  - ./backend/.env.prod
volumes:
  - ./backend/.env.prod:/app/.env.prod:ro
```

### 容器反复重启 / `RuntimeError`
`docker logs <container> --tail=100` 看第一段 traceback；常见是配置缺失、数据库连不上。

### `network <name> not found`
compose 引用了 `external: true` 的网络，但该网络还没创建。两个项目已改为各自独立网络：

```yaml
networks:
  default:
    name: partner-net
```

不要跨栈共享网络，也不要依赖启动顺序。

### 端口被占：`bind: address already in use`
```bash
ss -lntp | grep ':8001'
docker ps --format '{{.Names}} {{.Ports}}'
```
宿主机旧 uvicorn、旧容器都可能占端口；先停掉再 `compose up`。

## 运行阶段

### 后端 500：`Lost connection to MySQL server`
MySQL 容器被重建后，SQLAlchemy 连接池里还是旧连接。

```bash
docker compose restart partner-backend
```

### `Illegal mix of collations (utf8mb4_unicode_ci vs utf8mb4_0900_ai_ci)`
两个库/表的排序规则不同。比较时显式统一，或迁移后统一表定义：

```sql
... WHERE t.col COLLATE utf8mb4_unicode_ci = s.col COLLATE utf8mb4_unicode_ci
```

### Alembic：`Table 'xxx' already exists`
旧库有表但没有版本记录。

```bash
scripts/migrate.sh root@host:/root/ai-partner/backend --stamp
scripts/migrate.sh root@host:/root/ai-partner/backend
```

### 前端 404 / 502
- 404：nginx `root` 指错层级；确认 `index.html` 所在目录。
- 502：`proxy_pass` 的 service 名或端口不对；`docker exec <frontend> nginx -t` 后看 error log。
- 静态目录在 `/root` 下且 nginx 非 root 用户：权限 700 会伪装成 404；改 `chmod 755` 或让容器挂载。

### 中文乱码
导出/导入都加 `--default-character-set=utf8mb4`；已乱码的列需要从原始备份重导，不能简单 `CONVERT`。

### 浏览器旧 JWT 导致 500（外键 1452）
新库 `users` 表为空，旧 token 里的 user_id 不存在。清理浏览器 localStorage 或重新登录。

## 数据库远程访问

### `jdbc:mysql://<IP>:3307` 连不上
端口只绑 `127.0.0.1`，外网本来就不可达。两种选择：

1. **推荐**：保持 loopback，PyCharm/DataGrip 配 SSH 隧道：
   `ssh -L 3307:127.0.0.1:3307 root@<host>`
2. 临时改 `3307:3306`（等于对外暴露），验证完立刻改回。

### SSH 隧道 `Connection refused`
- 隧道目标端口写错（应是宿主机映射端口 3307，不是容器 3306）。
- 服务器 sshd 禁用了 TCP forwarding。

## 数据安全

- `docker compose down -v` 会删除命名卷，**禁止**。
- `docker rm -f <mysql>` 不会删卷；重建容器后数据还在，但后端要重启。
- 升级/迁移前先 `scripts/backup_mysql.sh`；备份文件权限 600。
