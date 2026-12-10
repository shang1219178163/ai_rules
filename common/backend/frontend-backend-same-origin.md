---
name: frontend-backend-same-origin
description: 前后端同源启动：把纯静态前端目录挂到 FastAPI（StaticFiles）或 Flask / Express 等后端上，前后端共用同一主机和端口，解决前端 API_BASE_URL='/api' 相对路径在跨端口/跨源时接口全部 404 或 CORS 报错的问题。触发场景：本地前后端联调、只想开一个端口、挂载前端静态文件、StaticFiles、file:// 打开接口失败、/api 404、跨域 CORS、相对路径接口地址。
alwaysApply: false
---

# 前后端同源启动

## 什么时候用

- 前端是**纯静态页面**（html / css / js，没有构建步骤），接口地址写的是 `const API_BASE_URL = '/api'` 这类**相对路径**。
- 直接双击 `index.html`（`file://`）或前端跑在 8081、后端跑在 8000 时，接口全部 404 / 跨域报错。
- 想让本地联调**只开一个端口、一个进程**。

不适用：已有 Vite / webpack 等构建工具时，用它们自带的 proxy 更合适。

## 核心原理

浏览器同源（协议 + 主机 + 端口三者全相同）才允许页面直接请求 `/api`。
让后端在**自己的端口**上把前端静态文件也发出来，前后端天然同源：不需要 CORS，不需要代理。

FastAPI 的路由按注册顺序匹配：`/api/...` 先注册先命中，`mount("/")` 放最后兜底静态文件。

## FastAPI 做法（推荐）

### 1. 顶部导入

```python
from pathlib import Path

from fastapi.staticfiles import StaticFiles
```

### 2. 所有 `@app.get/post/...` 路由之后、`if __name__ == "__main__":` 之前

```python
# 目录按实际项目布局调整，见下方"目录层级"
FRONTEND_DIR = Path(__file__).resolve().parent.parent / "frontend" / "html"

app.mount("/", StaticFiles(directory=FRONTEND_DIR, html=True), name="frontend")
```

- `html=True`：访问 `/` 自动返回 `index.html`。
- 目录用 `Path(__file__).resolve()` 推导，**不要写 `"../frontend/html"` 相对字符串**——它会按启动时的工作目录解析，换个目录启动就找不到文件。

### 目录层级怎么算

以 `Path(__file__)`（即 main.py 所在目录）为起点：

| 布局 | 写法 |
| --- | --- |
| `backend/main.py` + `frontend/html/` | `parent.parent / "frontend" / "html"` |
| `main.py` + `html/` 同级 | `parent / "html"` |
| `main.py` + `static/` 同级 | `parent / "static"` |

### 3. 启动与验证

```bash
uv run main.py            # 或 uv run uvicorn main:app --reload
```

```bash
curl -s -o /dev/null -w "page=%{http_code}\n"  http://127.0.0.1:8000/
curl -s -o /dev/null -w "api=%{http_code}\n"   http://127.0.0.1:8000/api/contacts
```

两个都是 `200` 即成功；再打开 `http://127.0.0.1:8000/docs` 确认接口文档不受影响。

## 铁律与常见坑

1. **`app.mount("/", ...)` 必须是最后一行路由相关代码。** 写在 API 路由之前，`/api` 请求会被当成静态文件去找，接口全部 404。
2. **目录路径用 `Path(__file__)` 推导**，不用相对字符串。
3. 前端资源引用保持相对路径（`./style.css`、`./app.js`），同源下不用改。
4. `/docs`、`/openapi.json` 不受影响：它们在 FastAPI 初始化时已注册，比 mount 早。
5. 热更新差异：改前端刷新浏览器即可；改后端需重启（或开 `--reload`）。
6. 只适合开发 / 演示；生产环境用 Nginx 等分离静态文件与反向代理。

## 排错表

| 现象 | 原因 | 处理 |
| --- | --- | --- |
| 页面能开、接口全 404 | mount 写在 API 路由之前 | 把 mount 挪到所有路由之后 |
| 启动报 `RuntimeError: Directory ... does not exist` | `FRONTEND_DIR` 算错 | 打印该常量核对实际路径 |
| 访问 `/` 返回 `{"detail":"Not Found"}` | 漏了 `html=True` 或目录里没有 `index.html` | 检查参数和文件名 |
| 页面白屏、控制台资源 404 | 前端引用路径写错 | 按控制台 404 的 URL 对目录 |

## 其他后端框架的等价做法

- **Flask**：`app = Flask(__name__, static_folder="../frontend/html", static_url_path="")`，再加 `@app.route("/")` 返回 index。
- **Express**：API 路由写在前面，最后 `app.use(express.static(path.join(__dirname, "../frontend/html")))`。
- 实在不想改后端：前端起带代理的开发服务器（如 Vite 的 `server.proxy` 把 `/api` 转发到后端端口），但要多一个进程和一份配置。
