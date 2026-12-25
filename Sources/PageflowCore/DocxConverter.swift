import Foundation

/// word/document.xml을 직접 읽어 제목, 목록, 표, 그림, 각주를 살린 HTML로 옮긴다.
final class DocxConverter {
    private let zip: ZipArchive
    private let imageFolder: URL
    private var rels: [String: String] = [:]
    private var headingByStyle: [String: Int] = [:]
    private var listByNum: [String: [Int: Bool]] = [:]
    private var notes: [String: String] = [:]
    private var usedNotes: [String] = []
    private var savedImages: [String: String] = [:]

    init(url: URL, imageFolder: URL) throws {
        zip = try ZipArchive(url: url)
        self.imageFolder = imageFolder
    }

    func convert() throws -> (blocks: [Block], title: String?, author: String?) {
        guard let root = try xml("word/document.xml"), let body = root.child("body") else { throw ZipArchive.Failure.notAnArchive }
        try loadRelations(); try loadStyles(); try loadNumbering(); try loadNotes()
        var blocks = render(body)
        if !usedNotes.isEmpty {
            blocks.append(Block(html: "<hr>", text: ""))
            for (i, id) in usedNotes.enumerated() {
                let html = notes[id] ?? ""
                blocks.append(Block(html: "<p class=\"pf-note\"><sup>\(i + 1)</sup> \(html)</p>", text: HTMLText.plain(html)))
            }
        }
        let core = try xml("docProps/core.xml")
        return (blocks, core?.child("title")?.stringValue?.trimmed.nonEmpty, core?.child("creator")?.stringValue?.trimmed.nonEmpty)
    }

    private func xml(_ name: String) throws -> XMLElement? {
        guard let data = try zip.read(name) else { return nil }
        return try XMLDocument(data: data, options: [.nodePreserveWhitespace]).rootElement()
    }

    private func loadRelations() throws {
        for r in try xml("word/_rels/document.xml.rels")?.elements ?? [] {
            if let id = r.attr("Id"), let target = r.attr("Target") { rels[id] = target }
        }
    }

    private func loadStyles() throws {
        for s in try xml("word/styles.xml")?.elements ?? [] where s.localName == "style" {
            guard let id = s.attr("styleId") else { continue }
            let name = (s.child("name")?.attr("val") ?? "").lowercased()
            if name == "title" { headingByStyle[id] = 1 }
            else if name.hasPrefix("heading "), let n = Int(name.dropFirst(8)) { headingByStyle[id] = min(n, 6) }
            else if let lvl = s.child("pPr")?.child("outlineLvl")?.attr("val").flatMap(Int.init), lvl < 6 { headingByStyle[id] = lvl + 1 }
        }
    }

    private func loadNumbering() throws {
        guard let root = try xml("word/numbering.xml") else { return }
        var abstract: [String: [Int: Bool]] = [:]
        for a in root.elements where a.localName == "abstractNum" {
            var levels: [Int: Bool] = [:]
            for l in a.elements where l.localName == "lvl" {
                levels[Int(l.attr("ilvl") ?? "0") ?? 0] = (l.child("numFmt")?.attr("val") ?? "bullet") != "bullet"
            }
            abstract[a.attr("abstractNumId") ?? ""] = levels
        }
        for n in root.elements where n.localName == "num" {
            listByNum[n.attr("numId") ?? ""] = abstract[n.child("abstractNumId")?.attr("val") ?? ""]
        }
    }

    private func loadNotes() throws {
        for (file, prefix, tag) in [("word/footnotes.xml", "f", "footnote"), ("word/endnotes.xml", "e", "endnote")] {
            for n in try xml(file)?.elements ?? [] where n.localName == tag {
                notes[prefix + (n.attr("id") ?? "")] = n.elements.filter { $0.localName == "p" }.map(inline).joined(separator: " ").trimmed
            }
        }
    }

    // MARK: 본문

    private func render(_ parent: XMLElement) -> [Block] {
        var out: [Block] = []
        var open: [(tag: String, level: Int)] = [], listHTML = ""

        func closeList(to level: Int = -1) {
            while let last = open.last, last.level > level { listHTML += "</li></\(last.tag)>"; open.removeLast() }
            if open.isEmpty, !listHTML.isEmpty {
                out.append(Block(html: listHTML, text: HTMLText.plain(listHTML))); listHTML = ""
            }
        }

        for el in flatten(parent) {
            switch el.localName {
            case "p":
                let props = el.child("pPr")
                let html = inline(el)
                let text = HTMLText.plain(html).trimmed
                let heading = props?.child("pStyle")?.attr("val").flatMap { headingByStyle[$0] }
                    ?? props?.child("outlineLvl")?.attr("val").flatMap(Int.init).flatMap { $0 < 6 ? $0 + 1 : nil }
                if let heading, !text.isEmpty {
                    closeList()
                    out.append(Block(html: html, headingLevel: heading, text: text))
                } else if let num = props?.child("numPr"), let id = num.child("numId")?.attr("val"), id != "0", !text.isEmpty {
                    let level = Int(num.child("ilvl")?.attr("val") ?? "0") ?? 0
                    let tag = listByNum[id]?[level] == true ? "ol" : "ul"
                    closeList(to: level)
                    if let last = open.last, last.level == level { listHTML += "</li>" }
                    else { listHTML += "<\(tag)>"; open.append((tag, level)) }
                    listHTML += "<li>\(html)"
                } else {
                    closeList()
                    guard !text.isEmpty || html.contains("<img") else { continue }
                    var style = ""
                    switch props?.child("jc")?.attr("val") {
                    case "center": style = " style=\"text-align:center;text-indent:0\""
                    case "right", "end": style = " style=\"text-align:right;text-indent:0\""
                    default: break
                    }
                    out.append(Block(html: "<p\(style)>\(html)</p>", text: text))
                }
            case "tbl":
                closeList()
                var rows = ""
                for tr in el.elements where tr.localName == "tr" {
                    rows += "<tr>"
                    for tc in tr.elements where tc.localName == "tc" {
                        let pr = tc.child("tcPr")
                        if let merge = pr?.child("vMerge"), merge.attr("val") != "restart" { rows += "<td></td>"; continue }
                        let span = pr?.child("gridSpan")?.attr("val").map { " colspan=\"\(HTMLText.escape($0))\"" } ?? ""
                        let inner = render(tc).map { b in b.headingLevel == nil ? b.html : "<p><strong>\(b.html)</strong></p>" }.joined()
                        rows += "<td\(span)>\(inner)</td>"
                    }
                    rows += "</tr>"
                }
                out.append(Block(html: "<table>\(rows)</table>", text: HTMLText.plain(rows)))
            default: break
            }
        }
        closeList()
        return out
    }

    /// 콘텐츠 컨트롤과 변경 내용 추적 껍데기를 벗긴다.
    private func flatten(_ parent: XMLElement) -> [XMLElement] {
        parent.elements.flatMap { el -> [XMLElement] in
            switch el.localName {
            case "sdt": el.child("sdtContent").map(flatten) ?? []
            case "ins", "customXml", "smartTag": flatten(el)
            default: [el]
            }
        }
    }

    private func inline(_ parent: XMLElement) -> String {
        var out = ""
        for el in parent.elements {
            switch el.localName {
            case "r": out += run(el)
            case "hyperlink":
                let inner = inline(el)
                if let id = el.attr("id"), let target = rels[id], target.hasPrefix("http") {
                    out += "<a href=\"\(HTMLText.escape(target))\">\(inner)</a>"
                } else { out += inner }
            case "ins", "smartTag", "customXml", "fldSimple": out += inline(el)
            case "sdt": out += el.child("sdtContent").map(inline) ?? ""
            case "oMath", "oMathPara": out += "<em>\(HTMLText.escape(el.stringValue ?? ""))</em>"
            default: break
            }
        }
        // 같은 서식으로 잘게 쪼개진 조각을 잇는다.
        for tag in ["strong", "em", "u"] { out = out.replacingOccurrences(of: "</\(tag)><\(tag)>", with: "") }
        return out
    }

    private func run(_ r: XMLElement) -> String {
        var s = ""
        for el in r.elements {
            switch el.localName {
            case "t": s += HTMLText.escape(el.stringValue ?? "")
            case "tab": s += "\u{2003}"
            case "br", "cr": if el.attr("type") == nil { s += "<br>" }
            case "noBreakHyphen": s += "\u{2011}"
            case "footnoteReference", "endnoteReference":
                let id = (el.localName == "footnoteReference" ? "f" : "e") + (el.attr("id") ?? "")
                usedNotes.append(id)
                s += "<sup>\(usedNotes.count)</sup>"
            case "drawing", "pict", "object": s += image(in: el)
            case "AlternateContent": s += el.child("Choice").map(run) ?? ""
            default: break
            }
        }
        guard !s.isEmpty, let pr = r.child("rPr") else { return s }
        func on(_ name: String) -> Bool {
            guard let e = pr.child(name) else { return false }
            return !["0", "false", "none"].contains(e.attr("val") ?? "1")
        }
        if on("vanish") { return "" }
        if on("b") { s = "<strong>\(s)</strong>" }
        if on("i") { s = "<em>\(s)</em>" }
        if on("u") { s = "<u>\(s)</u>" }
        if on("strike") { s = "<s>\(s)</s>" }
        switch pr.child("vertAlign")?.attr("val") {
        case "superscript": s = "<sup>\(s)</sup>"
        case "subscript": s = "<sub>\(s)</sub>"
        default: break
        }
        return s
    }

    private func image(in el: XMLElement) -> String {
        var id: String?
        func walk(_ e: XMLElement) {
            if id != nil { return }
            if e.localName == "blip" { id = e.attr("embed") } else if e.localName == "imagedata" { id = e.attr("id") }
            e.elements.forEach(walk)
        }
        walk(el)
        guard let id, let target = rels[id] else { return "" }
        if let done = savedImages[target] { return "<img src=\"\(done)\" alt=\"\">" }
        let path = target.hasPrefix("/") ? String(target.dropFirst()) : "word/" + target
        let ext = (path as NSString).pathExtension.lowercased()
        guard ["png", "jpg", "jpeg", "gif", "bmp", "tif", "tiff", "webp", "svg"].contains(ext),
              let data = try? zip.read(path) else { return "" }
        let name = "image\(savedImages.count + 1).\(ext)"
        try? FileManager.default.createDirectory(at: imageFolder, withIntermediateDirectories: true)
        guard (try? data.write(to: imageFolder.appendingPathComponent(name))) != nil else { return "" }
        savedImages[target] = "images/\(name)"
        return "<img src=\"images/\(name)\" alt=\"\">"
    }
}

extension XMLElement {
    var elements: [XMLElement] { (children ?? []).compactMap { $0 as? XMLElement } }
    func child(_ local: String) -> XMLElement? { elements.first { $0.localName == local } }
    /// 접두사와 상관없이 속성을 찾는다.
    func attr(_ local: String) -> String? { attributes?.first { $0.localName == local }?.stringValue }
    func descendants(_ local: String) -> [XMLElement] {
        elements.flatMap { ($0.localName == local ? [$0] : []) + $0.descendants(local) }
    }
}

extension String {
    var nonEmpty: String? { isEmpty ? nil : self }
}
