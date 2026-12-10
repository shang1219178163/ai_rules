# 部署清单

## 1. 首次部署前

- [ ] 确认服务器：`docker --version`、`docker compose version`（必须是 v2，命令为 `docker compose`）
- [ ] 确认端口没被占用：`ss -lntp | grep -E ':(80|8010|8000|8001|3306|3307)\b'`
- [ ] 确认 Docker 数据盘空间 ≥ 2GB：`df -h /var/lib/docker`
- [ ] 两个项目的 `.env.prod` 已就位，且**不在 git 里**
- [ ] 数据库密码、DeepSeek Key 与本地一致（或确认要更换）
- [ ] `docker compose config -q` 无报错
- [ ] 旧数据已备份（见第 2 节）

## 2. 旧数据迁移（一次性）

```bash
# 1) 从旧实例导出（字符集必须 utf8mb4，否则中文乱码）
docker exec old-mysql mysqldump -uroot -p"$MYSQL_ROOT_PASSWORD" \
  --single-transaction --default-character-set=utf8mb4 \
  --databases ai_partner_db > /root/ai_partner_old.sql

# 2) 导入新容器（先建库由 MYSQL_DATABASE 自动完成）
docker exec -i partner-mysql mysql -uroot -p"$MYSQL_ROOT_PASSWORD" \
  --default-character-set=utf8mb4 < /root/ai_partner_old.sql

# 3) 核对行数
docker exec partner-mysql mysql -uroot -p"$MYSQL_ROOT_PASSWORD" -e \
  "SELECT COUNT(*) FROM ai_partner_db.ai_session;"
```

合并两个库时排序规则不一致会报 `Illegal mix of collations`，比较列显式统一：

```sql
WHERE t.session_name COLLATE utf8mb4_unicode_ci = s.session_name COLLATE utf8mb4_unicode_ci
```

## 3. Alembic

- 运行镜像不含 alembic，用 `scripts/migrate.sh`。
- 新库：`alembic upgrade head`。
- 旧库已有表但没有 `alembic_version`：先 `alembic stamp head`，否则 upgrade 会报表已存在。
- 迁移走宿主机映射端口（ai-partner 为 3307），不要用容器内部端口 3306。

## 4. 启动验收

- [ ] `docker compose ps`：全部 `Up`，MySQL 为 `healthy`
- [ ] 后端日志：`配置环境: prod | 加载文件: .env.prod`
- [ ] `curl -I http://127.0.0.1/` → 200（robot 前端）
- [ ] `curl -I http://127.0.0.1:8010/` → 200（ai-partner 前端）
- [ ] `curl -s -o /dev/null -w '%{http_code}' http://127.0.0.1:8010/api/presets` → 200
- [ ] `curl -s -o /dev/null -w '%{http_code}' http://127.0.0.1:8000/openapi.json` → 200
- [ ] `curl -s -o /dev/null -w '%{http_code}' http://127.0.0.1:8001/openapi.json` → 200
- [ ] 浏览器完成一次登录 / 聊天，确认数据库读写正常
- [ ] `ss -lnt | grep -E ':(3306|3307)\b'` 只出现 `127.0.0.1`

## 5. 日常升级

```bash
# 代码 + 重建
docker compose up -d --build backend

# 只改前端静态文件（目录是挂载的，不用重建）
docker restart robot-frontend
```

- MySQL 镜像/配置变更后重建了数据库容器：**必须** `docker compose restart backend`，否则连接池握旧连接会 500。
- 升级前先 `scripts/backup_mysql.sh`。

## 6. 回滚

1. 代码：`git checkout <上一个提交>` → `docker compose up -d --build`
2. 前端：恢复 `frontend/html` 或 `public` → `docker restart <frontend>`
3. 数据库：用备份恢复（先停后端，避免写入）
4. **不要** `docker compose down -v`；普通 `down` 不删卷

## 7. 安全

- 3306/3307/8000/8001 只绑 `127.0.0.1`；云安全组只放行 80、8010。
- 远程连数据库用 SSH 隧道：`ssh -L 3307:127.0.0.1:3307 root@<host>`。
- `.env.prod` 权限 `chmod 600`，不进 git、不发群。
- 生产环境建议另建最小权限 MySQL 账号，不用 root（教学/内网可暂缓）。

## 8. 记录

在 `CHANGELOG.md` 顶部追加：日期时间、变更、验收结果、回滚提交号。
