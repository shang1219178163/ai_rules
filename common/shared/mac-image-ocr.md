---
name: mac-image-ocr
description: Use when extracting exact text from images on macOS (screenshots, code/error screenshots, tables, invoices, receipts, long screenshots, scanned pages), or when vision reading is unreliable, blurry, low-contrast, too small, or needs verbatim OCR verification.
alwaysApply: false
---

# macOS 本地图片识别（Vision OCR）

## 概述

用 macOS 自带 Vision 框架在本机离线 OCR 图片，中/繁/英自动识别，不走网络。核心原则：**看不清就交给系统，不靠肉眼猜字。**

## 何时使用

- 需要逐字准确的图片：代码截图、报错日志、表格、发票、合同、长截图
- 图小、模糊、低对比度、有水印或压缩噪点，看图容易漏字/错字
- 用户给了本地图片路径，但没贴图
- 需要把多张图统一提取成文本

不适用：手写潦草字、复杂公式（OCR 只出线性文本）、PDF（先转图片）。

## 用法

```bash
swift ~/.agents/skills/mac-image-ocr/scripts/ocr.swift <图片路径> [更多图片...]
```

- 支持 png/jpg/jpeg/heic/tiff/bmp 等 `NSImage` 能读的格式
- 多张图时自动输出 `===== 路径 =====` 分隔标题，按阅读顺序逐行返回
- 退出码：0 全部成功，1 有图片读取失败，2 没传参数
- 脚本未安装时，按文末「脚本全文」落到 `~/.agents/skills/mac-image-ocr/scripts/ocr.swift`

批量场景先缩小范围，避免一次几十张图刷屏：

```bash
swift ~/.agents/skills/mac-image-ocr/scripts/ocr.swift /path/a.png /path/b.jpg
```

## 工作方式

`scripts/ocr.swift` 用 `VNRecognizeTextRequest`：

- `recognitionLevel = .accurate`（慢一点但准，别改成 `.fast`）
- `recognitionLanguages = ["zh-Hans", "zh-Hant", "en-US"]`
- `usesLanguageCorrection = true`
- 每张图取每个识别块的首选候选 `topCandidates(1)`，按行输出

## 结果怎么用

1. OCR 原文优先。与看图印象冲突时，以 OCR 为准，再看图确认版面（表格行列、代码缩进）。
2. 代码截图：OCR 会吃掉缩进和部分符号，还原代码后再按语法检查一遍。
3. 表格：OCR 只给线性文本，行列归属靠看图补；必要时分行放大重识别。
4. 把关键数字（金额、阈值、错误码）原样引用，不要四舍五入或"纠正"。

## 常见问题

| 现象 | 处理 |
|---|---|
| 首次运行卡 1–2 秒 | `swift` 首次编译脚本，正常 |
| `swift: command not found` | `xcode-select --install` 安装命令行工具 |
| 输出为空 | 图里可能没有文字；先 `sips -g pixelWidth -g pixelHeight 图` 确认图没坏、分辨率不是极小 |
| 中文识别成英文乱码 | 检查系统语言包；脚本已显式指定 zh-Hans，通常无需处理 |
| 英文标点变全角 `（）：` | 中英混排时 Vision 会套用中文标点模型，属已知限制；代码类文本按语义还原半角，本次实测改 `usesLanguageCorrection` 无效 |
| 大图结果顺序乱 | 按坐标二次排序：在脚本里用 `observation.boundingBox` 的 y 降序、x 升序 |
| 表格/发票要对齐 | 逐格裁切后分别识别，再拼装 |

## 与其他工具的分工

- 能直接看懂的图（简单界面、大标题）→ 直接看，不必跑 OCR
- 需要精确保留文字 → 本技能
- 图片是 PDF 页面 → 先 `sips -s format png page.pdf --out page.png` 或 `qlmanage -t` 转图

## 脚本全文

与 `~/.agents/skills/mac-image-ocr/scripts/ocr.swift` 保持一致：

```swift
// 用 macOS Vision 框架做图片文字识别（mac-image-ocr 技能）
// 用法: swift ocr.swift <图片路径> [更多图片路径...]
import Foundation
import Vision
import AppKit

let paths = Array(CommandLine.arguments.dropFirst())
guard !paths.isEmpty else {
    FileHandle.standardError.write("用法: swift ocr.swift <图片路径>...\n".data(using: .utf8)!)
    exit(2)
}

var failed = false
for path in paths {
    guard let image = NSImage(contentsOfFile: path),
          let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
        FileHandle.standardError.write("无法读取图片: \(path)\n".data(using: .utf8)!)
        failed = true
        continue
    }
    if paths.count > 1 { print("===== \(path) =====") }

    let request = VNRecognizeTextRequest()
    request.recognitionLevel = .accurate
    request.recognitionLanguages = ["zh-Hans", "zh-Hant", "en-US"]
    request.usesLanguageCorrection = true

    do {
        try VNImageRequestHandler(cgImage: cgImage, options: [:]).perform([request])
        let lines = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
        print(lines.joined(separator: "\n"))
    } catch {
        FileHandle.standardError.write("识别失败 \(path): \(error)\n".data(using: .utf8)!)
        failed = true
    }
}
exit(failed ? 1 : 0)
```
