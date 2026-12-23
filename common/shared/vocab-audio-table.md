---
name: vocab-audio-table
description: 从文章、文档、课程笔记或文档链接（如飞书 wiki/docx、网页 URL、本地 md/docx）中提炼英文单词/关键词，生成带美式音标、中文释义和应用场景的词汇表，并同时输出两个版本：交互式 HTML（点击音标直接在页面播放美音，不跳转、每次点击都重播）+ Excel .xlsx（纯文本音标，不提供点击播放）。触发场景：用户要求“提炼英文单词/关键词生成词汇表”“生成带音标发音的 HTML/Excel 表格”“做英语词汇表”“总结英文术语”“从这个链接/飞书文档提取英文单词”等。
alwaysApply: false
---

# 英文词汇表生成（HTML + XLSX）

把一段中英文材料提炼成英文词汇表，固定输出同名的两个文件：

| 文件 | 发音方式 |
| --- | --- |
| `<名称>.html` | 内嵌音频，点击音标在当前页面直接播放（不跳转、每次点击从头播放），支持搜索过滤 |
| `<名称>.xlsx` | 美音音标列为纯文本（无超链接、不发音），仅用于查阅 |

四列固定为：**单词/关键字、美音音标、中文释义、应用场景**。

## 工作流程

### 0. 获取源文本（支持文档链接）

输入可能是粘贴的文本、本地文件，也可能是文档链接（飞书 wiki/docx、Notion、语雀、普通网页等）。用脚本统一提取纯文本：

```bash
python3 ~/.agents/skills/vocab-audio-table/scripts/fetch_doc.py "<URL 或本地文件路径>" -o /tmp/vocab_source.txt
```

脚本支持：

- **普通网页 URL**：`curl` 抓取 + 去 HTML 标签
- **飞书 / Lark 链接**（`/wiki/<token>`、`/docx/<token>`）：
  - 配置了 `FEISHU_APP_ID` + `FEISHU_APP_SECRET`（或 `FEISHU_USER_ACCESS_TOKEN`）时走开放平台 API：`wiki/v2/spaces/get_node` → `docx/v1/documents/<id>/raw_content`；Lark 国际版自动切 `open.larksuite.com`
  - 未配置凭证或接口无权限时，回退匿名抓取并检测登录重定向
- **本地文件**：`.txt` / `.md` / `.html` / `.docx`

**如果脚本返回 `NEED_LOGIN:`**（飞书文档常见，`curl` 会被重定向到 `accounts.feishu.cn` 登录页），按顺序尝试：

1. **浏览器提取**：若当前会话有可用的浏览器自动化工具（Chrome DevTools MCP / Playwright / webapp-testing），打开该链接（复用用户已登录的浏览器会话），等待页面渲染完成后提取正文（`document.body.innerText` 或文档正文区域），写入 `/tmp/vocab_source.txt`
2. **让用户提供内容**：请用户在浏览器打开链接复制正文粘贴，或在飞书「… → 下载 → Markdown/Word/PDF」导出后给文件路径；`.docx` 可直接喂给 `fetch_doc.py`，PDF 可先转文本（或用 pdf/OCR 技能）
3. **配置飞书应用凭证**：在飞书开放平台创建应用并开通 wiki/docx 读取权限，设置环境变量后重试：

```bash
export FEISHU_APP_ID=cli_xxx
export FEISHU_APP_SECRET=xxx
# 或用户级 token：
export FEISHU_USER_ACCESS_TOKEN=u-xxx
python3 ~/.agents/skills/vocab-audio-table/scripts/fetch_doc.py "<飞书链接>" -o /tmp/vocab_source.txt
```

⚠️ 不要把链接内容凭空猜测；没拿到正文前先停下来向用户要内容。

提取到 `/tmp/vocab_source.txt` 后，再阅读该文件进入下一步提炼词条。

### 1. 提炼词条

读取用户提供的文本（或上一步提取的 `/tmp/vocab_source.txt`），提取有学习价值的英文单词、短语、框架名、API 名：

- 数量一般 40~80 个，按文中出现顺序或主题分组排列
- 跳过 the/is/and/for 这类高频基础词，优先技术术语、框架名、方法名、业务词
- 美音音标用 `/.../` 包裹（如 `/ˈeɪdʒənt/`），只写一种（美音）
- 中文释义简洁准确
- “应用场景”结合原文语境写一句说明；没有语境时写该词在技术/日常中的典型用法
- 复合词、缩写、驼峰/下划线词可额外加 `speak` 字段指定朗读文本（如 `HITL` → `"H I T L"`、`stream_events` → `"stream events"`；默认会自动把 `_`/`-` 换空格并拆分驼峰）

写入临时 JSON（UTF-8）：

```json
{
  "title": "LangGraph 英文词汇表",
  "terms": [
    {
      "word": "Agent",
      "ipa": "/ˈeɪdʒənt/",
      "meaning": "智能体",
      "scene": "由 LLM 自主决定调用哪些工具、按什么流程执行的应用",
      "speak": "Agent"
    }
  ]
}
```

### 2. 运行生成脚本

```bash
python3 ~/.agents/skills/vocab-audio-table/scripts/build_vocab.py \
  --input /tmp/terms.json \
  --name "LangGraph英文词汇表"
```

默认输出到 `~/Downloads`，需要改位置时再加 `--out-dir <输出目录>`。

参数：

- `--input`：词条 JSON 路径（必填）
- `--out-dir`：输出目录（默认 `~/Downloads`）
- `--name`：输出文件名（不含扩展名，默认用 JSON 的 `title`）
- `--title`：覆盖 HTML/XLSX 中显示的标题
- `--html-only` / `--xlsx-only`：只生成其中一个版本（默认两个都生成）
- `--audio-workers`：并发下载音频线程数（默认 8）

脚本行为：

1. 先用 `curl` 从有道下载美音发音（`https://dict.youdao.com/dictvoice?audio=<word>&type=2`）
2. 有道没有音频的词（返回 JSON 错误或文件过小），在 macOS 上用 `say -v Samantha` 生成 WAV 作为兜底；非 macOS 则 HTML 里回退到浏览器 `speechSynthesis`
3. 生成 `<名称>.html`：音频以 base64 内嵌，完全离线可用；点击音标直接播放、不跳转、每次点击都重新播放；带搜索框和条数统计
4. 生成 `<名称>.xlsx`：表头样式、冻结首行、自动筛选、自动换行；B 列（美音音标）为普通文本，不写 HYPERLINK、不提供点击播放（仅 HTML 版支持点击发音）

### 3. 校验并交付

- 确认输出目录里同时存在 `<名称>.html` 和 `<名称>.xlsx`
- HTML 中内嵌音频数量应等于词条数（若有无音频词条会走 `speechSynthesis` 兜底）
- 校验 XLSX 的 B 列是纯文本音标，不含 HYPERLINK 公式
- 向用户说明：**HTML 点击音标直接播放不跳转**；**XLSX 音标仅纯文本展示，不发音**
- 如用户要求“Excel 单元格内直接播放不跳转”，说明 .xlsx 格式不支持内嵌音频播放，可用交互式 HTML，或另行制作启用宏的 `.xlsm` 版本

## 环境要求

- 必需：`python3`（仅用标准库）、`curl`
- 语音兜底（可选）：macOS `say` 命令（Samantha 美式语音）
- 生成 xlsx 不依赖 openpyxl 等第三方库（脚本内置最小 xlsx 写入器）
