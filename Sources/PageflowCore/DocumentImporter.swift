import AppKit
import Foundation

public enum DocumentImporter {
    public enum Failure: LocalizedError {
        case unsupported(String), unreadable, protected
        public var errorDescription: String? {
            switch self {
            case .unsupported(let ext): "아직 .\(ext) 파일은 읽을 수 없어요."
            case .unreadable: "파일 내용을 읽을 수 없어요. 파일이 손상되지 않았는지 확인해 주세요."
            case .protected: "암호나 DRM으로 보호된 파일이라 열 수 없어요."
            }
        }
    }

    /// PDF를 뺀 모든 형식을 섹션 HTML로 바꿔 content 폴더에 쓴다. name은 제목을 찾지 못한 글에 붙인다.
    public static func convert(_ url: URL, format: BookFormat, into content: URL, name: String? = nil, shortestSection: Int = 1_500) throws -> ImportedContent {
        let name = name ?? url.deletingPathExtension().lastPathComponent
        try FileManager.default.createDirectory(at: content, withIntermediateDirectories: true)
        var result = ImportedContent()
        let blocks: [Block]
        switch format {
        case .pdf: throw Failure.unsupported("pdf")
        case .epub: return try EpubImporter.run(url: url, into: content)
        case .docx:
            let doc = try DocxConverter(url: url, imageFolder: content.appendingPathComponent("images")).convert()
            blocks = doc.blocks; result.title = doc.title; result.author = doc.author
        case .markdown:
            blocks = MarkdownConverter.blocks(from: HTMLText.decode(try Data(contentsOf: url)))
        case .text:
            blocks = TextConverter.blocks(from: HTMLText.decode(try Data(contentsOf: url)))
        case .html:
            let html = HTMLText.decode(try Data(contentsOf: url))
            try html.write(to: content.appendingPathComponent("s0000.html"), atomically: true, encoding: .utf8)
            result.title = HTMLText.firstMatch("<title\\b[^>]*>([\\s\\S]*?)</title>", in: html).map { HTMLText.decodeEntities($0).trimmed }?.nonEmpty
            result.sections = [SectionInfo(path: "s0000.html", title: result.title ?? name, length: max(1, HTMLText.plain(html).count))]
            for h in HTMLText.matches("<h([1-3])\\b[^>]*\\bid=[\"']([^\"']+)[\"'][^>]*>([\\s\\S]*?)</h\\1>", in: html) {
                let t = HTMLText.plain(h[3]).trimmed
                if !t.isEmpty { result.toc.append(TOCItem(title: t, level: Int(h[1]) ?? 1, index: 0, anchor: h[2])) }
            }
            return result
        case .doc, .rtf, .odt:
            blocks = try AttributedConverter.blocks(from: url, format: format, imageFolder: content.appendingPathComponent("images"))
        }
        guard blocks.contains(where: { !$0.text.isEmpty || $0.html.contains("<img") }) else { throw Failure.unreadable }
        if result.title == nil, format != .text, let first = blocks.first(where: { !$0.text.isEmpty }), first.headingLevel == 1 {
            result.title = first.text
        }
        let written = try BlockWriter.write(blocks, to: content, fallbackTitle: result.title ?? name, shortest: shortestSection)
        result.sections = written.sections; result.toc = written.toc
        return result
    }
}

/// DOC, RTF, ODT는 macOS의 문서 해석기로 읽은 뒤 문단별로 옮긴다.
enum AttributedConverter {
    static func blocks(from url: URL, format: BookFormat, imageFolder: URL) throws -> [Block] {
        let type: NSAttributedString.DocumentType = switch format {
        case .doc: .docFormat
        case .odt: .openDocument
        default: .rtf
        }
        let text = try NSAttributedString(url: url, options: [.documentType: type], documentAttributes: nil)
        let full = text.string as NSString

        // 가장 많이 쓰인 크기를 본문으로 본다.
        var sizes: [CGFloat: Int] = [:]
        text.enumerateAttribute(.font, in: NSRange(location: 0, length: text.length)) { v, r, _ in
            sizes[(v as? NSFont)?.pointSize ?? 12, default: 0] += r.length
        }
        let body = sizes.max { $0.value < $1.value }?.key ?? 12

        var out: [Block] = []
        // 표는 칸마다 한 문단씩 들어온다. 같은 표의 칸을 모아 두었다가 한꺼번에 옮긴다.
        var table: NSTextTable?, cells: [Int: [Int: [String]]] = [:], cellText: [String] = []
        func closeTable() {
            guard table != nil else { return }
            let columns = cells.values.flatMap(\.keys).max() ?? 0
            var rows = ""
            for (_, row) in cells.sorted(by: { $0.key < $1.key }) {
                rows += "<tr>"
                for column in 0...columns { rows += "<td>\((row[column] ?? []).joined(separator: "<br>"))</td>" }
                rows += "</tr>"
            }
            out.append(Block(html: "<table>\(rows)</table>", text: cellText.joined(separator: " ")))
            table = nil; cells = [:]; cellText = []
        }
        full.enumerateSubstrings(in: NSRange(location: 0, length: full.length), options: .byParagraphs) { sub, range, _, _ in
            guard range.length > 0 else { return }
            var html = "", largest: CGFloat = 0, allBold = true
            text.enumerateAttributes(in: range) { attrs, r, _ in
                if let file = (attrs[.attachment] as? NSTextAttachment)?.fileWrapper, let data = file.regularFileContents {
                    let ext = ((file.preferredFilename ?? "a.png") as NSString).pathExtension
                    let name = "image\(out.count)-\(r.location).\(ext.isEmpty ? "png" : ext)"
                    try? FileManager.default.createDirectory(at: imageFolder, withIntermediateDirectories: true)
                    if (try? data.write(to: imageFolder.appendingPathComponent(name))) != nil { html += "<img src=\"images/\(name)\" alt=\"\">" }
                    return
                }
                let piece = full.substring(with: r)
                var h = HTMLText.escape(piece).replacingOccurrences(of: "\u{2028}", with: "<br>")
                guard !piece.trimmed.isEmpty else { html += h; return }
                let font = attrs[.font] as? NSFont
                let traits = font?.fontDescriptor.symbolicTraits ?? []
                largest = max(largest, font?.pointSize ?? 12)
                if traits.contains(.bold) { h = "<strong>\(h)</strong>" } else { allBold = false }
                if traits.contains(.italic) { h = "<em>\(h)</em>" }
                if let u = attrs[.underlineStyle] as? Int, u != 0, attrs[.link] == nil { h = "<u>\(h)</u>" }
                if let link = attrs[.link] as? URL, link.scheme?.hasPrefix("http") == true {
                    h = "<a href=\"\(HTMLText.escape(link.absoluteString))\">\(h)</a>"
                }
                html += h
            }
            let plain = (sub ?? "").replacingOccurrences(of: "\u{fffc}", with: "").trimmed
            let paragraph = text.attribute(.paragraphStyle, at: range.location, effectiveRange: nil) as? NSParagraphStyle
            if let cell = paragraph?.textBlocks.lazy.compactMap({ $0 as? NSTextTableBlock }).first {
                if cell.table !== table { closeTable(); table = cell.table }
                cells[cell.startingRow, default: [:]][cell.startingColumn, default: []].append(html)
                cellText.append(plain)
                return
            }
            closeTable()
            guard !plain.isEmpty || html.contains("<img") else { return }
            let ratio = largest / body
            if !plain.isEmpty, plain.count < 90, ratio >= 1.15 || (allBold && ratio >= 1.05) {
                let level = ratio >= 1.6 ? 1 : ratio >= 1.3 ? 2 : 3
                out.append(Block(html: html.replacingOccurrences(of: "</?strong>", with: "", options: .regularExpression),
                                 headingLevel: level, text: plain))
            } else {
                let align = paragraph?.alignment
                let style = align == .center ? " style=\"text-align:center;text-indent:0\"" : align == .right ? " style=\"text-align:right;text-indent:0\"" : ""
                out.append(Block(html: "<p\(style)>\(html)</p>", text: plain))
            }
        }
        closeTable()
        return out
    }
}
