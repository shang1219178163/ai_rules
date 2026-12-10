---
name: docker-compose-deploy
description: 用 Docker Compose 把多个 Python/uv 后端 + nginx 前端部署到 Linux 虚拟机/服务器。覆盖独立 MySQL 容器、数据卷与网络隔离、健康检查、数据库迁移、备份、验收与回滚。触发场景：docker compose 部署、部署到虚拟机/服务器、多项目一起部署、独立 MySQL、重建/升级容器、端口冲突、容器 unhealthy、旧数据迁移、上线验收。不适用于不使用 Docker 的 venv 部署（那用 local-to-vm-deploy）。
---
@../../../common/ops/docker-compose-deploy.md
