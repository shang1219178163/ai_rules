---
name: frontend-backend-same-origin
description: 前后端同源启动：把纯静态前端目录挂到 FastAPI（StaticFiles）或 Flask / Express 等后端上，前后端共用同一主机和端口，解决前端 API_BASE_URL='/api' 相对路径在跨端口/跨源时接口全部 404 或 CORS 报错的问题。触发场景：本地前后端联调、只想开一个端口、挂载前端静态文件、StaticFiles、file:// 打开接口失败、/api 404、跨域 CORS、相对路径接口地址。
---
@../../../common/backend/frontend-backend-same-origin.md
