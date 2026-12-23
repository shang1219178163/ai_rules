#!/usr/bin/env python3
"""从词条 JSON 生成带发音的英文词汇表：交互式 HTML + Excel XLSX。

仅依赖 Python 标准库 + curl；macOS 上可用 say 为词典缺失的词生成美音兜底音频。
"""

from __future__ import annotations

import argparse
import base64
import html
import io
import json
import re
import shutil
import struct
import subprocess
import sys
import tempfile
import urllib.parse
import zipfile
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path


# ---------------- 音频获取 ----------------

def looks_like_audio(path: Path) -> str | None:
    """检查文件是否为有效音频，返回 MIME 或 None。"""
    try:
        data = path.read_bytes()
    except OSError:
        return None
    if len(data) < 1000:
        return None
    if data[:3] == b"ID3" or (data[0] == 0xFF and (data[1] & 0xE0) == 0xE0):
        return "audio/mpeg"
    if data[:4] == b"RIFF" and data[8:12] == b"WAVE":
        return "audio/wav"
    if data[:4] == b"RIFF" and data[8:12] == b"WEBP":
        return "audio/webp"
    return None


def speak_text(term: dict) -> str:
    """把词条转换为适合 TTS 朗读的文本。"""
    if term.get("speak"):
        return str(term["speak"])
    word = str(term["word"])
    if re.fullmatch(r"[A-Z]{2,6}", word):  # 全大写缩写逐字母读，如 HITL
        return " ".join(word)
    text = word.replace("_", " ").replace("-", " ")
    text = re.sub(r"(?<=[a-z])(?=[A-Z])", " ", text)
    text = re.sub(r"(?<=[A-Z])(?=[A-Z][a-z])", " ", text)
    return re.sub(r"\s+", " ", text).strip()


def fetch_audio(index: int, term: dict, workdir: Path) -> tuple[int, str | None, str | None]:
    """下载有道美音；失败则 macOS say 兜底。返回 (index, path, mime)。"""
    word = str(term["word"])
    url = f"https://dict.youdao.com/dictvoice?audio={urllib.parse.quote(word)}&type=2"
    mp3_path = workdir / f"{index:03d}.mp3"
    subprocess.run(
        ["curl", "-sL", "-m", "20", "-A", "Mozilla/5.0", "-o", str(mp3_path), url],
        check=False,
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
    )
    mime = looks_like_audio(mp3_path)
    if mime:
        return index, str(mp3_path), mime

    say = shutil.which("say")
    if say:
        wav_path = workdir / f"{index:03d}.wav"
        cmd = [
            say, "-v", "Samantha",
            "--file-format=WAVE", "--data-format=LEI16@22050",
            "-o", str(wav_path), speak_text(term),
        ]
        r = subprocess.run(cmd, capture_output=True)
        mime = looks_like_audio(wav_path)
        if r.returncode == 0 and mime:
            return index, str(wav_path), mime

    return index, None, None


def collect_audio(terms: list[dict], workers: int) -> list[tuple[str | None, str | None]]:
    with tempfile.TemporaryDirectory(prefix="vocab_audio_") as tmp:
        workdir = Path(tmp)
        with ThreadPoolExecutor(max_workers=max(1, workers)) as pool:
            results = list(pool.map(lambda it: fetch_audio(it[0], it[1], workdir), enumerate(terms)))
        results.sort(key=lambda x: x[0])
        out: list[tuple[str | None, str | None]] = []
        for _, path, mime in results:
            if path and mime:
                b64 = base64.b64encode(Path(path).read_bytes()).decode("ascii")
                out.append((f"data:{mime};base64,{b64}", mime))
            else:
                out.append((None, None))
        return out


# ---------------- HTML ----------------

def build_html(title: str, terms: list[dict], audios: list[tuple[str | None, str | None]]) -> str:
    rows_html: list[str] = []
    audio_list: list[str | None] = []
    for i, term in enumerate(terms):
        word = html.escape(str(term["word"]))
        ipa = html.escape(str(term["ipa"]))
        meaning = html.escape(str(term.get("meaning", "")))
        scene = html.escape(str(term.get("scene", "")))
        data_uri, _ = audios[i]
        audio_list.append(data_uri)
        rows_html.append(
            f'<tr data-index="{i}" data-word="{word}">'
            f'<td class="word">{word}</td>'
            f'<td class="ipa-cell"><button type="button" class="ipa-btn" data-index="{i}" '
            f'title="点击播放美式发音"><span class="ipa">{ipa}</span>'
            f'<span class="play-icon">🔊</span></button></td>'
            f'<td>{meaning}</td>'
            f'<td>{scene}</td>'
            f'</tr>'
        )

    return f'''<!DOCTYPE html>
<html lang="zh-CN">
<head>
<meta charset="UTF-8">
<meta name="viewport" content="width=device-width, initial-scale=1.0">
<title>{html.escape(title)}</title>
<style>
  * {{ box-sizing: border-box; }}
  body {{ margin: 0; padding: 24px; font-family: -apple-system, BlinkMacSystemFont, "PingFang SC", "Microsoft YaHei", Arial, sans-serif; background: #f4faf7; color: #1f2d27; }}
  h1 {{ margin: 0 0 6px; font-size: 22px; color: #006642; }}
  .sub {{ margin: 0 0 16px; font-size: 13px; color: #5b6b64; }}
  .toolbar {{ display: flex; gap: 10px; align-items: center; margin-bottom: 12px; }}
  #search {{ flex: 1; max-width: 340px; padding: 8px 12px; border: 1px solid #bfe3d3; border-radius: 8px; font-size: 14px; outline: none; }}
  #search:focus {{ border-color: #00BC7B; box-shadow: 0 0 0 3px rgba(0,188,123,.15); }}
  .count {{ font-size: 12px; color: #6b7d75; }}
  .table-wrap {{ background: #fff; border: 1px solid #d8efe5; border-radius: 10px; overflow: hidden; box-shadow: 0 2px 10px rgba(0,100,66,.06); }}
  table {{ width: 100%; border-collapse: collapse; font-size: 14px; }}
  thead th {{ background: #00BC7B; color: #000229; text-align: left; padding: 11px 12px; font-weight: 700; position: sticky; top: 0; }}
  tbody td {{ padding: 9px 12px; border-top: 1px solid #eef5f1; vertical-align: top; line-height: 1.55; }}
  tbody tr:hover {{ background: #f7fcf9; }}
  tbody tr.playing {{ background: #e9fbf3; transition: background .2s; }}
  .word {{ font-weight: 600; color: #006642; white-space: nowrap; }}
  .ipa-cell {{ white-space: nowrap; }}
  .ipa-btn {{ display: inline-flex; align-items: center; gap: 6px; padding: 4px 9px; border: 1px solid #bfe3d3; border-radius: 999px; background: #f2fbf7; cursor: pointer; color: #006642; font-size: 13px; font-family: "Times New Roman", Georgia, serif; transition: all .15s; }}
  .ipa-btn:hover {{ background: #dff6ec; border-color: #00BC7B; }}
  .ipa-btn:active {{ transform: scale(.97); }}
  .play-icon {{ font-size: 12px; }}
  .ipa-btn.playing {{ background: #00BC7B; border-color: #00BC7B; color: #000229; }}
  .empty {{ text-align: center; padding: 28px; color: #888; }}
</style>
</head>
<body>
  <h1>{html.escape(title)}</h1>
  <p class="sub">点击「美音音标」直接播放发音，不跳转页面。共 {len(terms)} 个词条。</p>
  <div class="toolbar">
    <input id="search" type="search" placeholder="搜索单词 / 释义 / 场景…">
    <span class="count" id="count"></span>
  </div>
  <div class="table-wrap">
    <table>
      <thead>
        <tr><th style="width:180px">单词/关键字</th><th style="width:210px">美音音标（点击播放）</th><th style="width:230px">中文释义</th><th>应用场景</th></tr>
      </thead>
      <tbody id="tbody">
        {''.join(rows_html)}
        <tr class="empty" id="emptyRow" style="display:none"><td colspan="4">没有匹配的词条</td></tr>
      </tbody>
    </table>
  </div>
<script>
  const AUDIO = {json.dumps(audio_list)};
  let currentAudio = null;
  let currentBtn = null;

  function stopCurrent() {{
    if (currentAudio) {{ currentAudio.pause(); currentAudio.currentTime = 0; currentAudio = null; }}
    if (currentBtn) {{ currentBtn.classList.remove('playing'); currentBtn = null; }}
    document.querySelectorAll('tr.playing').forEach(tr => tr.classList.remove('playing'));
  }}

  function speakFallback(word, btn) {{
    if (!('speechSynthesis' in window)) return;
    window.speechSynthesis.cancel();
    const u = new SpeechSynthesisUtterance(word);
    u.lang = 'en-US';
    u.rate = 0.95;
    const voices = window.speechSynthesis.getVoices();
    const en = voices.find(v => v.lang === 'en-US') || voices.find(v => v.lang.startsWith('en'));
    if (en) u.voice = en;
    btn.classList.add('playing');
    const tr = btn.closest('tr');
    if (tr) tr.classList.add('playing');
    u.onend = () => {{ btn.classList.remove('playing'); if (tr) tr.classList.remove('playing'); }};
    window.speechSynthesis.speak(u);
  }}

  function playWord(index, btn) {{
    stopCurrent();
    if (window.speechSynthesis) window.speechSynthesis.cancel();
    currentBtn = btn;
    btn.classList.add('playing');
    const tr = btn.closest('tr');
    if (tr) tr.classList.add('playing');
    const src = AUDIO[index];
    if (!src) {{
      speakFallback(tr ? tr.dataset.word : '', btn);
      return;
    }}
    const audio = new Audio(src);
    currentAudio = audio;
    audio.onended = stopCurrent;
    audio.onerror = () => {{
      const word = tr ? tr.dataset.word : '';
      stopCurrent();
      btn.classList.add('playing');
      if (tr) tr.classList.add('playing');
      speakFallback(word, btn);
    }};
    audio.play().catch(() => {{
      const word = tr ? tr.dataset.word : '';
      stopCurrent();
      btn.classList.add('playing');
      if (tr) tr.classList.add('playing');
      speakFallback(word, btn);
    }});
  }}

  document.querySelectorAll('.ipa-btn').forEach(btn => {{
    btn.addEventListener('click', () => playWord(Number(btn.dataset.index), btn));
  }});

  const search = document.getElementById('search');
  const rowsEl = document.querySelectorAll('#tbody tr[data-index]');
  const emptyRow = document.getElementById('emptyRow');
  const countEl = document.getElementById('count');
  function updateCount(visible) {{ countEl.textContent = '显示 ' + visible + ' / {len(terms)} 条'; }}
  updateCount(rowsEl.length);
  search.addEventListener('input', () => {{
    const q = search.value.trim().toLowerCase();
    let visible = 0;
    rowsEl.forEach(tr => {{
      const match = !q || tr.textContent.toLowerCase().includes(q);
      tr.style.display = match ? '' : 'none';
      if (match) visible++;
    }});
    emptyRow.style.display = visible ? 'none' : '';
    updateCount(visible);
  }});
</script>
</body>
</html>
'''


# ---------------- XLSX（纯标准库） ----------------

def xml_escape(text: object) -> str:
    s = str(text)
    return (s.replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;")
            .replace('"', "&quot;"))


def col_letter(idx: int) -> str:
    """1-based column index -> A/B/C..."""
    result = ""
    while idx > 0:
        idx, rem = divmod(idx - 1, 26)
        result = chr(65 + rem) + result
    return result


def build_xlsx(
    terms: list[dict],
    sheet_name: str = "词汇表",
) -> bytes:
    header = ["单词/关键字", "美音音标", "中文释义", "应用场景"]
    rows: list[list[tuple[str, str, str | None, str | None]]] = []
    # cell tuple: (kind, value, formula, cached)
    # kinds: "header" (style1), "word"(style2), "s"(style3), "ipa"(style4)
    sheet_rows_xml: list[str] = []

    def cell(ref: str, style: int, kind: str, value: str, formula: str | None = None, cached: str | None = None) -> str:
        if formula is not None:
            return (f'<c r="{ref}" s="{style}" t="str"><f>{xml_escape(formula)}</f>'
                    f'<v>{xml_escape(cached if cached is not None else value)}</v></c>')
        return f'<c r="{ref}" s="{style}" t="inlineStr"><is><t xml:space="preserve">{xml_escape(value)}</t></is></c>'

    # header row
    cells = []
    for c, h in enumerate(header, start=1):
        cells.append(cell(f"{col_letter(c)}1", 1, "header", h))
    sheet_rows_xml.append('<row r="1" ht="22" customHeight="1">' + "".join(cells) + "</row>")

    for r_i, term in enumerate(terms, start=2):
        word = str(term["word"])
        ipa = str(term["ipa"])
        meaning = str(term.get("meaning", ""))
        scene = str(term.get("scene", ""))
        cells = [
            cell(f"A{r_i}", 2, "word", word),
            cell(f"B{r_i}", 4, "ipa", ipa),
            cell(f"C{r_i}", 3, "s", meaning),
            cell(f"D{r_i}", 3, "s", scene),
        ]
        sheet_rows_xml.append(f'<row r="{r_i}" ht="26" customHeight="1">' + "".join(cells) + "</row>")

    last_row = len(terms) + 1
    safe_sheet_name = re.sub(r'[\\/?*\[\]:]', "_", sheet_name)[:31] or "词汇表"

    sheet_xml = (
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        '<worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" '
        'xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">'
        '<sheetViews><sheetView workbookViewId="0">'
        '<pane ySplit="1" topLeftCell="A2" activePane="bottomLeft" state="frozen"/>'
        '</sheetView></sheetViews>'
        '<cols>'
        '<col min="1" max="1" width="24" customWidth="1"/>'
        '<col min="2" max="2" width="30" customWidth="1"/>'
        '<col min="3" max="3" width="30" customWidth="1"/>'
        '<col min="4" max="4" width="70" customWidth="1"/>'
        '</cols>'
        '<sheetData>' + "".join(sheet_rows_xml) + '</sheetData>'
        f'<autoFilter ref="A1:D{last_row}"/>'
        '</worksheet>'
    )

    styles_xml = (
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        '<styleSheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">'
        '<fonts count="3">'
        '<font><sz val="10"/><name val="Arial"/><family val="2"/></font>'
        '<font><b/><sz val="11"/><color rgb="FF000229"/><name val="Arial"/><family val="2"/></font>'
        '<font><b/><sz val="10"/><color rgb="FF006642"/><name val="Arial"/><family val="2"/></font>'
        '</fonts>'
        '<fills count="3">'
        '<fill><patternFill patternType="none"/></fill>'
        '<fill><patternFill patternType="gray125"/></fill>'
        '<fill><patternFill patternType="solid"><fgColor rgb="FF00BC7B"/><bgColor indexed="64"/></patternFill></fill>'
        '</fills>'
        '<borders count="2">'
        '<border><left/><right/><top/><bottom/><diagonal/></border>'
        '<border>'
        '<left style="thin"><color rgb="FFD9D9D9"/></left>'
        '<right style="thin"><color rgb="FFD9D9D9"/></right>'
        '<top style="thin"><color rgb="FFD9D9D9"/></top>'
        '<bottom style="thin"><color rgb="FFD9D9D9"/></bottom>'
        '<diagonal/></border>'
        '</borders>'
        '<cellStyleXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0"/></cellStyleXfs>'
        '<cellXfs count="5">'
        '<xf numFmtId="0" fontId="0" fillId="0" borderId="0" xfId="0"/>'
        '<xf numFmtId="0" fontId="1" fillId="2" borderId="1" xfId="0" applyFont="1" applyFill="1" applyBorder="1" applyAlignment="1">'
        '<alignment horizontal="center" vertical="center" wrapText="1"/></xf>'
        '<xf numFmtId="0" fontId="2" fillId="0" borderId="1" xfId="0" applyFont="1" applyBorder="1" applyAlignment="1">'
        '<alignment vertical="center" wrapText="1"/></xf>'
        '<xf numFmtId="0" fontId="0" fillId="0" borderId="1" xfId="0" applyFont="1" applyBorder="1" applyAlignment="1">'
        '<alignment vertical="center" wrapText="1"/></xf>'
        '<xf numFmtId="0" fontId="0" fillId="0" borderId="1" xfId="0" applyFont="1" applyBorder="1" applyAlignment="1">'
        '<alignment horizontal="center" vertical="center"/></xf>'
        '</cellXfs>'
        '<cellStyles count="1"><cellStyle name="Normal" xfId="0" builtinId="0"/></cellStyles>'
        '</styleSheet>'
    )

    content_types = (
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        '<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">'
        '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>'
        '<Default Extension="xml" ContentType="application/xml"/>'
        '<Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/>'
        '<Override PartName="/xl/worksheets/sheet1.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>'
        '<Override PartName="/xl/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml"/>'
        '</Types>'
    )
    root_rels = (
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
        '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/>'
        '</Relationships>'
    )
    workbook = (
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        '<workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" '
        'xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">'
        '<sheets>'
        f'<sheet name="{xml_escape(safe_sheet_name)}" sheetId="1" r:id="rId1"/>'
        '</sheets>'
        '<calcPr calcId="0" fullCalcOnLoad="1"/>'
        '</workbook>'
    )
    workbook_rels = (
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
        '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet1.xml"/>'
        '<Relationship Id="rId2" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" Target="styles.xml"/>'
        '</Relationships>'
    )

    buf = io.BytesIO()
    with zipfile.ZipFile(buf, "w", zipfile.ZIP_DEFLATED) as z:
        z.writestr("[Content_Types].xml", content_types)
        z.writestr("_rels/.rels", root_rels)
        z.writestr("xl/workbook.xml", workbook)
        z.writestr("xl/_rels/workbook.xml.rels", workbook_rels)
        z.writestr("xl/worksheets/sheet1.xml", sheet_xml)
        z.writestr("xl/styles.xml", styles_xml)
    return buf.getvalue()


# ---------------- 主流程 ----------------

def normalize_ipa(ipa: str) -> str:
    ipa = ipa.strip()
    if not ipa:
        return ""
    if not (ipa.startswith("/") or ipa.startswith("[")):
        ipa = f"/{ipa}/"
    return ipa


def main() -> int:
    parser = argparse.ArgumentParser(description="生成带发音的英文词汇表（HTML + XLSX）")
    parser.add_argument("--input", required=True, help="词条 JSON 文件路径")
    parser.add_argument(
        "--out-dir",
        default=str(Path.home() / "Downloads"),
        help="输出目录（默认 ~/Downloads）",
    )
    parser.add_argument("--name", default=None, help="输出文件名（不含扩展名）")
    parser.add_argument("--title", default=None, help="覆盖显示标题")
    parser.add_argument("--html-only", action="store_true", help="只生成 HTML")
    parser.add_argument("--xlsx-only", action="store_true", help="只生成 XLSX")
    parser.add_argument("--audio-workers", type=int, default=8, help="并发下载音频线程数")
    args = parser.parse_args()

    if args.html_only and args.xlsx_only:
        print("错误：--html-only 与 --xlsx-only 不能同时使用", file=sys.stderr)
        return 2

    data = json.loads(Path(args.input).read_text(encoding="utf-8"))
    if isinstance(data, list):
        data = {"title": "英文词汇表", "terms": data}
    title = args.title or data.get("title") or "英文词汇表"
    terms = data.get("terms") or []
    if not terms:
        print("错误：JSON 中没有 terms", file=sys.stderr)
        return 2
    for i, term in enumerate(terms):
        if not term.get("word") or not term.get("ipa"):
            print(f"错误：第 {i + 1} 个词条缺少 word 或 ipa", file=sys.stderr)
            return 2
        term["word"] = str(term["word"]).strip()
        term["ipa"] = normalize_ipa(str(term["ipa"]))
        term.setdefault("meaning", "")
        term.setdefault("scene", "")

    out_dir = Path(args.out_dir).expanduser()
    out_dir.mkdir(parents=True, exist_ok=True)
    name = args.name or re.sub(r'[\\/:*?"<>|]', "_", title).strip() or "英文词汇表"

    if not args.xlsx_only:
        audios = collect_audio(terms, args.audio_workers)
        html_path = out_dir / f"{name}.html"
        html_path.write_text(build_html(title, terms, audios), encoding="utf-8")
        embedded = sum(1 for a, _ in audios if a)
        fallback = len(terms) - embedded
        print(f"已生成 HTML: {html_path}（词条 {len(terms)}，内嵌音频 {embedded}，语音兜底 {fallback}）")

    if not args.html_only:
        xlsx_path = out_dir / f"{name}.xlsx"
        xlsx_path.write_bytes(build_xlsx(terms))
        print(f"已生成 XLSX: {xlsx_path}（词条 {len(terms)}，音标列为普通文本，无播放功能）")

    return 0


if __name__ == "__main__":
    raise SystemExit(main())
