#!/usr/bin/env python3
"""从文档链接/本地文档提取纯文本，供 vocab-audio-table 提炼英文词汇使用。

支持：
- 普通网页 URL（curl 抓取 + HTML 去标签）
- 飞书 / Lark wiki、docx 链接：
    1) 配置了 FEISHU_APP_ID + FEISHU_APP_SECRET（或 FEISHU_USER_ACCESS_TOKEN）时走开放平台 API
    2) 否则尝试匿名抓取；遇到登录页会明确提示改用浏览器/导出文档
- 本地文件：.txt / .md / .html / .htm / .docx

用法：
    python3 fetch_doc.py <url_or_path> [-o 输出文本文件]
"""

from __future__ import annotations

import argparse
import html
import json
import os
import re
import subprocess
import sys
import zipfile
from html.parser import HTMLParser
from pathlib import Path


class _TextExtractor(HTMLParser):
    BLOCK_TAGS = {"p", "div", "br", "li", "tr", "h1", "h2", "h3", "h4", "h5", "h6", "section", "article", "pre", "blockquote", "td", "th"}
    SKIP_TAGS = {"script", "style", "noscript", "svg", "template"}

    def __init__(self) -> None:
        super().__init__(convert_charrefs=True)
        self.parts: list[str] = []
        self._skip_depth = 0

    def handle_starttag(self, tag: str, attrs) -> None:
        if tag in self.SKIP_TAGS:
            self._skip_depth += 1
        elif tag in self.BLOCK_TAGS and self._skip_depth == 0:
            self.parts.append("\n")

    def handle_endtag(self, tag: str) -> None:
        if tag in self.SKIP_TAGS and self._skip_depth:
            self._skip_depth -= 1
        elif tag in self.BLOCK_TAGS and self._skip_depth == 0:
            self.parts.append("\n")

    def handle_data(self, data: str) -> None:
        if self._skip_depth == 0:
            self.parts.append(data)

    def text(self) -> str:
        raw = "".join(self.parts)
        raw = raw.replace("\xa0", " ").replace("\u200b", "")
        lines = [re.sub(r"[ \t]+", " ", line).strip() for line in raw.splitlines()]
        out: list[str] = []
        blank = False
        for line in lines:
            if not line:
                if not blank:
                    out.append("")
                blank = True
            else:
                out.append(line)
                blank = False
        return "\n".join(out).strip()


def curl(url: str, headers: dict[str, str] | None = None, data: str | None = None,
         timeout: int = 30, follow: bool = True, cookie: str | None = None) -> tuple[str, str]:
    """返回 (body, effective_url)。"""
    cmd = ["curl", "-sS", "-m", str(timeout), "-A", "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7)"]
    if follow:
        cmd.append("-L")
    if headers:
        for k, v in headers.items():
            cmd += ["-H", f"{k}: {v}"]
    if cookie:
        cmd += ["-H", f"Cookie: {cookie}"]
    if data is not None:
        cmd += ["-X", "POST", "--data", data]
    cmd += ["-w", "\n__HTTP_URL__%{url_effective}", url]
    r = subprocess.run(cmd, capture_output=True, text=True)
    body = r.stdout
    eff_url = url
    marker = "\n__HTTP_URL__"
    if marker in body:
        body, eff_url = body.rsplit(marker, 1)
    if r.returncode != 0:
        raise RuntimeError(f"curl 失败: {r.stderr.strip() or r.returncode}")
    return body, eff_url


def html_to_text(content: str) -> str:
    parser = _TextExtractor()
    parser.feed(content)
    return parser.text()


def read_docx(path: Path) -> str:
    with zipfile.ZipFile(path) as z:
        xml = z.read("word/document.xml").decode("utf-8", "ignore")
    xml = xml.replace("</w:p>", "\n")
    text = re.sub(r"<[^>]+>", "", xml)
    return html.unescape(text).strip()


# ---------------- 飞书 / Lark ----------------

def is_feishu_url(url: str) -> bool:
    return bool(re.search(r"https?://[^/]*(feishu\.cn|larksuite\.com|larkoffice\.com)/", url))


def feishu_api_base(url: str) -> str:
    return "https://open.larksuite.com" if ("larksuite.com" in url or "larkoffice.com" in url) else "https://open.feishu.cn"


def fetch_feishu_via_api(url: str) -> tuple[str | None, str]:
    """通过飞书开放平台 API 读取 wiki/docx 文本；未配置凭证或失败时返回 (None, 原因)。"""
    app_id = os.getenv("FEISHU_APP_ID")
    app_secret = os.getenv("FEISHU_APP_SECRET")
    user_token = os.getenv("FEISHU_USER_ACCESS_TOKEN")
    base = feishu_api_base(url)

    token: str | None = None
    if user_token:
        token = user_token
    elif app_id and app_secret:
        body, _ = curl(
            f"{base}/open-apis/auth/v3/tenant_access_token/internal",
            headers={"Content-Type": "application/json"},
            data=json.dumps({"app_id": app_id, "app_secret": app_secret}),
        )
        try:
            payload = json.loads(body)
        except json.JSONDecodeError:
            return None, f"获取 tenant_access_token 响应异常: {body[:200]}"
        if payload.get("code") != 0:
            return None, f"获取 tenant_access_token 失败: {payload.get('msg') or payload}"
        token = payload.get("tenant_access_token")
    else:
        return None, "未配置 FEISHU_APP_ID / FEISHU_APP_SECRET（或 FEISHU_USER_ACCESS_TOKEN）"

    headers = {"Authorization": f"Bearer {token}"}

    # 解析 URL：/wiki/<token>、/docx/<token>、/docs/<token>
    m_wiki = re.search(r"/(?:wiki)/([A-Za-z0-9]+)", url)
    m_docx = re.search(r"/(?:docx|docs)/([A-Za-z0-9]+)", url)
    doc_token = None
    obj_type = None
    if m_wiki:
        node_token = m_wiki.group(1)
        body, _ = curl(f"{base}/open-apis/wiki/v2/spaces/get_node?token={node_token}", headers=headers)
        try:
            payload = json.loads(body)
        except json.JSONDecodeError:
            return None, f"wiki get_node 响应异常: {body[:200]}"
        if payload.get("code") != 0:
            return None, f"wiki get_node 失败: {payload.get('msg') or payload}"
        node = payload.get("data", {}).get("node", {})
        doc_token = node.get("obj_token")
        obj_type = node.get("obj_type")
    elif m_docx:
        doc_token = m_docx.group(1)
        obj_type = "docx"
    else:
        return None, "无法识别的飞书链接类型（支持 /wiki/ 与 /docx/）"

    if not doc_token:
        return None, "飞书节点未返回 obj_token"
    if obj_type != "docx":
        return None, f"该飞书节点类型为 {obj_type}，当前仅支持 docx 正文提取（表格/多维表格请导出或复制正文）"

    body, _ = curl(f"{base}/open-apis/docx/v1/documents/{doc_token}/raw_content", headers=headers)
    try:
        payload = json.loads(body)
    except json.JSONDecodeError:
        return None, f"docx raw_content 响应异常: {body[:200]}"
    if payload.get("code") != 0:
        return None, f"docx raw_content 失败: {payload.get('msg') or payload}"
    content = payload.get("data", {}).get("content") or ""
    if not content.strip():
        return None, "docx 正文为空或无权限读取"
    return content.strip(), "feishu_api"


def needs_login(url: str, body: str) -> bool:
    low_url = url.lower()
    if "accounts.feishu.cn" in low_url or "login" in low_url and "feishu" in low_url:
        return True
    if "passport" in low_url and "login" in low_url:
        return True
    head = body[:3000].lower()
    return ("登录" in body and ("飞书" in body or "feishu" in head)) and len(body_to_text(body)) < 300


def body_to_text(body: str) -> str:
    if "<html" in body[:2000].lower() or "<body" in body[:5000].lower():
        return html_to_text(body)
    return body.strip()


def extract(url_or_path: str, cookie: str | None = None) -> str:
    path = Path(url_or_path).expanduser()
    if not re.match(r"https?://", url_or_path):
        if not path.exists():
            raise SystemExit(f"错误：既不是 URL，也找不到本地文件: {url_or_path}")
        suffix = path.suffix.lower()
        if suffix in {".txt", ".md", ".markdown"}:
            return path.read_text(encoding="utf-8", errors="ignore")
        if suffix in {".html", ".htm"}:
            return html_to_text(path.read_text(encoding="utf-8", errors="ignore"))
        if suffix == ".docx":
            return read_docx(path)
        raise SystemExit(f"不支持的本地文件类型: {suffix}（支持 .txt/.md/.html/.docx；PDF 请先转文本或提供内容）")

    if is_feishu_url(url_or_path):
        text, info = fetch_feishu_via_api(url_or_path)
        if text:
            print(f"[fetch_doc] 已通过飞书 API 获取（{info}）", file=sys.stderr)
            return text

        # 匿名/带 cookie 抓取尝试
        try:
            body, eff_url = curl(url_or_path, cookie=cookie, timeout=25)
        except RuntimeError as exc:
            raise SystemExit(
                f"飞书 API 不可用（{info}），直接抓取也失败：{exc}\n"
                "请改用：浏览器打开链接复制正文 / 导出 Markdown·Word·PDF / 配置 FEISHU_APP_ID+FEISHU_APP_SECRET"
            )
        if needs_login(eff_url, body):
            raise SystemExit(
                "NEED_LOGIN: 飞书文档需要登录，自动抓取被重定向到登录页。\n"
                f"（API 路径提示：{info}）\n"
                "请任选一种方式继续：\n"
                "  1) 在浏览器打开该链接，需要时先登录，复制正文到 /tmp/source.txt 或直接粘贴给我；\n"
                "  2) 在飞书里导出为 Markdown/Word/PDF 后提供文件路径；\n"
                "  3) 配置飞书应用凭证环境变量 FEISHU_APP_ID + FEISHU_APP_SECRET（或 FEISHU_USER_ACCESS_TOKEN）后重试。"
            )
        text = body_to_text(body)
        if len(text) < 200:
            raise SystemExit(
                "NEED_LOGIN: 飞书页面为动态渲染或权限受限，抓取到的正文过短。\n"
                "请用浏览器打开复制正文，或导出文档后提供文件路径。"
            )
        return text

    # 普通网页
    try:
        body, eff_url = curl(url_or_path, cookie=cookie, timeout=30)
    except RuntimeError as exc:
        raise SystemExit(f"抓取失败: {exc}")
    text = body_to_text(body)
    if len(text) < 100:
        raise SystemExit(
            "抓取到的正文过短，页面可能需要登录或由 JavaScript 动态渲染。\n"
            "请用浏览器打开复制正文，或导出后提供文件路径。"
        )
    return text


def main() -> int:
    parser = argparse.ArgumentParser(description="从文档链接/本地文件提取纯文本")
    parser.add_argument("source", help="文档 URL 或本地文件路径")
    parser.add_argument("-o", "--output", default=None, help="输出文本文件路径（默认打印到标准输出）")
    parser.add_argument("--cookie", default=None, help="可选：请求时附带的 Cookie")
    args = parser.parse_args()

    text = extract(args.source, cookie=args.cookie)
    if args.output:
        out = Path(args.output).expanduser()
        out.parent.mkdir(parents=True, exist_ok=True)
        out.write_text(text, encoding="utf-8")
        print(f"已保存文本到 {out}（{len(text)} 字符）", file=sys.stderr)
    else:
        print(text)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
