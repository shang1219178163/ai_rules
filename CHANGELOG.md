## 2026-12-10 21:20 CST

- 新增技能 `docker-compose-deploy`：正文 `common/ops/docker-compose-deploy.md`，附 `scripts/`（7 个部署脚本）与 `references/`（清单、模板、排障）同名资产目录。
- 新增技能 `local-to-vm-deploy`：正文 `common/ops/local-to-vm-deploy.md`，附 `scripts/`（4 个同步/部署脚本）与 `references/checklist.md`。
- 新增技能 `frontend-backend-same-origin`：正文 `common/backend/frontend-backend-same-origin.md`。
- `scripts/sync_common.py` 支持技能资产：同名目录不参与 `*.md` 模块扫描，并软链到 `claude/skills/` 与 `codex/skills/`；`cursor/rules/` 仍只生成 md 入口。
- 三个技能均已生成并提交 `claude/skills/`、`codex/skills/`、`cursor/rules/` 挂载。

## 1.0.0

TODO：initail


