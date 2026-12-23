## 2026-12-21 12:09 CST

- 新增技能 `python-tech-blog`：正文 `common/backend/python-tech-blog.md`，覆盖 Python/后端/RAG-LLM 技术博客的撰写流程、文章结构与文件规范。
- 已运行 `scripts/sync_common.py` 生成 `claude/skills/`、`codex/skills/`、`cursor/rules/python-tech-blog.mdc` 挂载。

## 2026-12-19 15:13 CST

- 调整技能 `vocab-audio-table`：`build_vocab.py` 与 `SKILL.md` 的默认输出目录改为 `~/Downloads`，需要指定位置时仍可用 `--out-dir` 覆盖。

## 2026-12-19 11:44 CST

- 同步技能 `vocab-audio-table`：正文 `common/shared/vocab-audio-table.md`，附 `scripts/`（`build_vocab.py` 生成 HTML/XLSX 词汇表、`fetch_doc.py` 抓取文档/飞书链接）。
- 已运行 `scripts/sync_common.py` 生成 `claude/skills/`、`codex/skills/`、`cursor/rules/vocab-audio-table.mdc` 挂载。

## 2026-12-10 21:20 CST

- 新增技能 `docker-compose-deploy`：正文 `common/ops/docker-compose-deploy.md`，附 `scripts/`（7 个部署脚本）与 `references/`（清单、模板、排障）同名资产目录。
- 新增技能 `local-to-vm-deploy`：正文 `common/ops/local-to-vm-deploy.md`，附 `scripts/`（4 个同步/部署脚本）与 `references/checklist.md`。
- 新增技能 `frontend-backend-same-origin`：正文 `common/backend/frontend-backend-same-origin.md`。
- `scripts/sync_common.py` 支持技能资产：同名目录不参与 `*.md` 模块扫描，并软链到 `claude/skills/` 与 `codex/skills/`；`cursor/rules/` 仍只生成 md 入口。
- 三个技能均已生成并提交 `claude/skills/`、`codex/skills/`、`cursor/rules/` 挂载。

## 1.0.0

TODO：initail


