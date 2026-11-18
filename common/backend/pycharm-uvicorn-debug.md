---
name: pycharm-uvicorn-debug
description: 为 PyCharm 生成或修复 uvicorn/FastAPI 后端的调试运行配置。当用户说"配个断点调试""生成运行配置""调试 FastAPI/uvicorn 后端""断点是空心圈不生效"，或要求新建后端项目后能直接打断点时使用。产物是 .idea/runConfigurations/*.xml，不依赖 GUI 手点。
alwaysApply: false
---

# PyCharm uvicorn 调试配置

把一个后端项目变成"点小虫子就能打断点"，全部通过写文件完成，不需要用户在 PyCharm 里逐个字段手填。

## 核心原则

1. **调试配置里绝不能有 `--reload`**。uvicorn 的 reload 会派生子进程真正跑应用，PyCharm 只调试父进程，结果是断点变成空心圈、永远不停。
2. **只写 `backend/.idea/runConfigurations/`，不动 IDE 其他文件**。运行配置是纯 XML，PyCharm 打开工程后会自动识别。
3. **不要顺手 kill 端口**。启动前确认端口归属，只终止命令行明确属于本项目的进程；相邻端口往往是另一个项目。

## 步骤

### 1. 采集项目信息（只读）

```bash
cd <backend 目录>

# 解释器与依赖
.venv/bin/python -V
.venv/bin/python -c "import uvicorn; print(uvicorn.__version__)"

# PyCharm 工程结构
ls .idea/*.iml                     # 模块名 = 文件名去掉 .iml
grep project-jdk-name .idea/misc.xml
grep jdkName .idea/*.iml           # 两处必须一致，否则 SDK 显示无效

# 应用入口
grep -rn "FastAPI(" app/ main.py 2>/dev/null
```

入口规律：`app/main.py` 里有 `FastAPI()` → `app.main:app`；根目录 `main.py` → `main:app`。
端口：优先问用户，其次看 README、启动脚本、已有日志文件里出现过的端口。

### 2. 生成配置

推荐用脚本，自动检测模块名并校验：

```bash
python3 ~/.agents/skills/pycharm-uvicorn-debug/scripts/make_config.py \
  --project . --app app.main:app --port 8010
```

参数：

| 参数 | 说明 |
| --- | --- |
| `--project` | 后端工程根目录（含 `.idea/` 的那一层） |
| `--app` | uvicorn 应用路径，如 `app.main:app` |
| `--port` | 监听端口，必填，避免猜错 |
| `--name` | 运行配置名，默认 `uvicorn-debug` |
| `--host` | 默认 `127.0.0.1` |

脚本会做这些事：从 `.idea/*.iml` 取模块名、核对 `misc.xml` 与 iml 的 SDK 是否一致、检查 `.venv` 里是否装了 uvicorn、写入 `runConfigurations/<name>.xml`、最后用 `xmllint` 校验格式。

脚本和模板不在本仓库，随全局技能安装在 `~/.agents/skills/pycharm-uvicorn-debug/`（`scripts/make_config.py`、`assets/runConfiguration.xml`）。没装的话见 `install-global-skill`。

如果 `.idea/` 还不存在（项目从未用 PyCharm 打开过），先让用户用 PyCharm 打开一次工程生成骨架，再跑脚本；或者手动建目录，但模块名必须与 PyCharm 生成的 `.iml` 文件名一致。

手写时用模板 `assets/runConfiguration.xml`，替换四个占位符：`{{MODULE}}`、`{{APP}}`、`{{PORT}}`、`{{NAME}}`。

### 3. 验证

```bash
xmllint --noout .idea/runConfigurations/uvicorn-debug.xml
grep -c -- "--reload" .idea/runConfigurations/uvicorn-debug.xml   # 必须是 0
```

确认 XML 里没有 `--reload`，且 `<module name="...">` 与 `.iml` 文件名一致。

### 4. 启动前处理端口占用

```bash
lsof -nP -iTCP:<port> -sTCP:LISTEN
ps -o pid,ppid,command -p <pid1>,<pid2>
```

只有命令行确实是 `uvicorn <本项目 app> --port <本项目端口>` 才终止（uvicorn `--reload` 模式下会有父进程 + 一个 `multiprocessing.spawn` 子进程，kill 父进程即可，子进程随之退出）。

### 5. 告诉用户怎么用

一句话说清：运行配置下拉选 `<name>` → 点 Debug → 在 `router.py` / `service.py` 打红点 → 发一次请求就会停住。同时提醒调试模式没有热重载，改代码要重启。

## 断点不生效排查表

| 现象 | 原因 | 解决 |
| --- | --- | --- |
| 断点空心圈、从不停 | 参数里带了 `--reload` | 删掉 `--reload` 后重启 Debug |
| 断点是红圈但请求不停 | 请求没命中该函数 | 换个更靠前的断点，如 `list_*` 第一行 |
| 启动报 `Address already in use` | 端口被占 | 按第 4 步确认后终止 |
| `No module named app` | 工作目录不对 | `WORKING_DIRECTORY` 必须是 backend 根目录（模板里是 `$PROJECT_DIR$`） |
| 模块名标红 | `<module name>` 与 `.iml` 文件名不一致 | 改成 iml 文件名去扩展名 |
| SDK 显示无效 | `misc.xml` 的 `project-jdk-name` 与 iml 的 `jdkName` 不一致 | 两处改成同一个解释器路径 |

## 不想动配置时的替代方案

- **pdb**：代码里插 `breakpoint()`，用不带 `--reload` 的命令启动，终端里 `p`/`n`/`s`/`c`/`q`。缺点：阻塞服务、无图形变量面板。
- **debugpy 远程**：`pip install debugpy`，`python -m debugpy --listen 5678 -m uvicorn app.main:app --host 127.0.0.1 --port <port>`，编辑器 attach 到 `127.0.0.1:5678`。适合 VS Code / 其他编辑器。
- **只看日志**：`tail -f` 后端日志文件，能确认参数与状态码，多数排查不需要断点。

## 收尾

- 若项目根目录有 `CHANGELOG.md`，按用户规范追加一条带日期时间的记录。
- 不要提交 `.idea/workspace.xml` 之类的个人配置，只新增 `runConfigurations/*.xml` 并确认它在 `.gitignore` 覆盖范围之外（`runConfigurations` 通常应该提交，团队共享）。
