import Foundation

enum MarkdownConverter {
    static func blocks(from source: String) -> [Block] {
        var lines = source.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        // 앞머리(front matter) 제거
        if lines.first == "---", let end = lines.dropFirst().firstIndex(of: "---"), end < 60 { lines.removeFirst(end + 1) }
        return parse(lines)
    }

    private static func parse(_ lines: [String]) -> [Block] {
        var out: [Block] = []
        var para: [String] = []
        var i = 0

        func flush() {
            guard !para.isEmpty else { return }
            let joined = para.map { $0.hasSuffix("  ") ? $0.trimmed + "\u{0}" : $0.trimmed }.joined(separator: " ")
            let html = inline(joined).replacingOccurrences(of: "\u{0} ", with: "<br>").replacingOccurrences(of: "\u{0}", with: "")
            out.append(Block(html: "<p>\(html)</p>", text: HTMLText.plain(html)))
            para = []
        }

        while i < lines.count {
            let line = lines[i], t = line.trimmed
            if t.isEmpty { flush(); i += 1; continue }
            if t.hasPrefix("```") || t.hasPrefix("~~~") {
                flush()
                let fence = String(t.prefix(3))
                var code: [String] = []
                i += 1
                while i < lines.count, !lines[i].trimmed.hasPrefix(fence) { code.append(lines[i]); i += 1 }
                i += 1
                let text = code.joined(separator: "\n")
                out.append(Block(html: "<pre><code>\(HTMLText.escape(text))</code></pre>", text: text))
                continue
            }
            if let m = t.wholeMatch(of: /(#{1,6})\s+(.+?)\s*#*/) {
                flush()
                let html = inline(String(m.2))
                out.append(Block(html: html, headingLevel: m.1.count, text: HTMLText.plain(html)))
                i += 1; continue
            }
            if !para.isEmpty, para.count == 1, t.wholeMatch(of: /=+|-{2,}/) != nil {
                let html = inline(para[0].trimmed)
                para = []
                out.append(Block(html: html, headingLevel: t.hasPrefix("=") ? 1 : 2, text: HTMLText.plain(html)))
                i += 1; continue
            }
            if t.wholeMatch(of: /(\*\s*){3,}|(-\s*){3,}|(_\s*){3,}/) != nil {
                flush(); out.append(Block(html: "<hr>", text: "")); i += 1; continue
            }
            if t.hasPrefix(">") {
                flush()
                var inner: [String] = []
                while i < lines.count, lines[i].trimmed.hasPrefix(">") {
                    var l = String(lines[i].trimmed.dropFirst())
                    if l.hasPrefix(" ") { l.removeFirst() }
                    inner.append(l); i += 1
                }
                let nested = parse(inner)
                let html = nested.map { b in b.headingLevel.map { "<h\($0)>\(b.html)</h\($0)>" } ?? b.html }.joined()
                out.append(Block(html: "<blockquote>\(html)</blockquote>", text: nested.map(\.text).joined(separator: " ")))
                continue
            }
            if t.contains("|"), i + 1 < lines.count, lines[i + 1].trimmed.wholeMatch(of: /\|?[\s:\-|]*-[\s:\-|]*\|?/) != nil,
               lines[i + 1].contains("|") {
                flush()
                let head = cells(t)
                i += 2
                var rows = "<tr>" + head.map { "<th>\(inline($0))</th>" }.joined() + "</tr>"
                while i < lines.count, lines[i].contains("|"), !lines[i].trimmed.isEmpty {
                    rows += "<tr>" + cells(lines[i].trimmed).map { "<td>\(inline($0))</td>" }.joined() + "</tr>"
                    i += 1
                }
                out.append(Block(html: "<table>\(rows)</table>", text: HTMLText.plain(rows)))
                continue
            }
            if listItem(line) != nil {
                flush()
                let html = list(lines, &i)
                out.append(Block(html: html, text: HTMLText.plain(html)))
                continue
            }
            para.append(line); i += 1
        }
        flush()
        return out
    }

    private static func cells(_ row: String) -> [String] {
        var r = row
        if r.hasPrefix("|") { r.removeFirst() }
        if r.hasSuffix("|") { r.removeLast() }
        return r.components(separatedBy: "|").map(\.trimmed)
    }

    private static func listItem(_ line: String) -> (indent: Int, ordered: Bool, text: String)? {
        guard let m = line.wholeMatch(of: /(\s*)([-*+]|\d{1,4}[.)])\s+(.*)/) else { return nil }
        let indent = m.1.reduce(0) { $0 + ($1 == "\t" ? 4 : 1) }
        return (indent, m.2.first!.isNumber, String(m.3))
    }

    private static func list(_ lines: [String], _ i: inout Int) -> String {
        guard let first = listItem(lines[i]) else { return "" }
        let tag = first.ordered ? "ol" : "ul"
        var html = "<\(tag)>", item: String?
        while i < lines.count {
            if lines[i].trimmed.isEmpty {
                guard i + 1 < lines.count, let next = listItem(lines[i + 1]), next.indent >= first.indent else { break }
                i += 1; continue
            }
            if let it = listItem(lines[i]) {
                if it.indent < first.indent { break }
                if it.indent > first.indent + 1 { item = (item ?? "") + list(lines, &i); continue }
                if it.ordered != first.ordered { break }
                if let done = item { html += "<li>\(done)</li>" }
                item = inline(it.text); i += 1
            } else {
                item = (item ?? "") + " " + inline(lines[i].trimmed); i += 1
            }
        }
        if let done = item { html += "<li>\(done)</li>" }
        return html + "</\(tag)>"
    }

    static func inline(_ s: String) -> String {
        // 코드 조각은 먼저 빼 두었다가 마지막에 되돌린다.
        var codes: [String] = []
        var t = s.replacing(/`+([^`]+)`+/) { m in
            codes.append("<code>\(HTMLText.escape(String(m.1)))</code>")
            return "\u{1}\(codes.count - 1)\u{2}"
        }
        t = t.replacing(/\\([\\`*_{}\[\]()#+\-.!>|~])/) { m in
            codes.append(HTMLText.escape(String(m.1)))
            return "\u{1}\(codes.count - 1)\u{2}"
        }
        t = HTMLText.escapeKeepingMarks(t)
        t = t.replacing(/!\[([^\]]*)\]\([^)]*\)/) { "<em>\($0.1)</em>" }
        t = t.replacing(/\[([^\]]+)\]\(([^)\s]+)[^)]*\)/) { m in
            let href = String(m.2)
            let safe = href.hasPrefix("http://") || href.hasPrefix("https://") || href.hasPrefix("mailto:")
            return safe ? "<a href=\"\(href)\">\(m.1)</a>" : "\(m.1)"
        }
        t = t.replacing(/\*\*(.+?)\*\*/) { "<strong>\($0.1)</strong>" }
        t = t.replacing(/__(.+?)__/) { "<strong>\($0.1)</strong>" }
        t = t.replacing(/\*(\S(?:.*?\S)?)\*/) { "<em>\($0.1)</em>" }
        t = t.replacing(/(^|[\s(])_(\S(?:.*?\S)?)_(?=$|[\s.,)!?])/) { "\($0.1)<em>\($0.2)</em>" }
        t = t.replacing(/~~(.+?)~~/) { "<s>\($0.1)</s>" }
        return t.replacing(/\x01(\d+)\x02/) { codes[Int($0.1)!] }
    }
}

extension HTMLText {
    /// 자리 표시용 제어 문자(\u{0}~\u{2})는 남기고 이스케이프한다.
    static func escapeKeepingMarks(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }
}

extension StringProtocol {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}
