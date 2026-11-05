---
name: deploy-web-gh-pages
description: >-
  把静态 Web 仓库用 GitHub Actions 发布到 gh-pages。Use when the user asks to
  deploy a static website, HTML/CSS/JS repo, or web 仓库 to GitHub Pages,
  gh-pages, or 部署到 gh-pages.
alwaysApply: false
---

# 静态 Web 仓库部署到 gh-pages

只用于**静态站点**（`index.html` + 相对路径的 CSS/JS）。Flutter Web 沿用该仓库自己的构建工作流，不要套这个文件。

站点地址是 `https://<owner>.github.io/<仓库名>/`。工作流里用 `${{ github.event.repository.name }}`，不要把仓库名写死。

## 仓库布局

- 页面放在 `src/`（`index.html` 与其引用的 css/js）。资源用相对路径。
- `README.md`、`CHANGELOG.md` 留在仓库根，不进站点。
- 工作流固定在 `.github/workflows/deploy.yml`。

## 工作流

```yaml
name: Deploy to GitHub Pages

on:
  push:
    branches:
      - main
    tags:
      - "v*.*.*"

  workflow_dispatch:

permissions:
  contents: write

jobs:
  deploy:
    runs-on: ubuntu-latest

    steps:
      - name: Checkout
        uses: actions/checkout@v7

      - name: Prepare site
        run: |
          mkdir -p site
          cp -R src/. site/
          touch site/.nojekyll

      - name: Deploy to gh-pages
        uses: peaceiris/actions-gh-pages@v4.1.0
        with:
          github_token: ${{ secrets.GITHUB_TOKEN }}
          publish_branch: gh-pages
          publish_dir: ./site
          force_orphan: true

      - name: Print site URL
        env:
          SITE_URL: https://${{ github.repository_owner }}.github.io/${{ github.event.repository.name }}/
        run: |
          echo "✅ 部署成功"
          echo "🌐 访问地址: ${SITE_URL}"
```

`src/` 里如果还有不该公开的文件，改成按文件复制，不要 `cp -R`。

README 要展示 `screenshot/` 里的效果图时，在 Prepare site 里追加：

```bash
mkdir -p site/screenshot
cp screenshot/* site/screenshot/
```

## 发布

仅在用户明确要求时 commit 和 push。

- 推 `main` 或 `v*.*.*` tag 会跑这个工作流。
- 工作流已在目标 ref 上、但这次不推 `main` 时：`gh workflow run deploy.yml --ref <branch>`。

`gh-pages` 出现后，若 Pages 尚未开启（`GET /repos/{owner}/{repo}/pages` 为 404）：

```bash
gh api --method POST repos/{owner}/{repo}/pages --input - <<'EOF'
{
  "build_type": "legacy",
  "source": { "branch": "gh-pages", "path": "/" }
}
EOF
```

私有仓库需要外人能打开站点时，把 Pages 设为公开，不要把仓库本身改成 public：

```bash
gh api --method PUT repos/{owner}/{repo}/pages -f public=true
```

## 效果图地址

私有仓库的 `raw.githubusercontent.com` 对外是 404。README 里的效果图用 Pages 地址：

`https://<owner>.github.io/<仓库名>/screenshot/<文件名>`

路径中的空格和中文要百分号编码。

## 验收

```bash
curl --max-time 20 -sI "https://<owner>.github.io/<仓库名>/"
```

首页为 `200` 且 `content-type` 含 `text/html`。页面引用的 css/js，以及 README 里的效果图，各自返回 `200`。
