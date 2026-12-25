import Foundation

enum EpubImporter {
    static func run(url: URL, into content: URL) throws -> ImportedContent {
        let zip = try ZipArchive(url: url)
        if let enc = try zip.read("META-INF/encryption.xml") {
            let text = String(decoding: enc, as: UTF8.self)
            // 글꼴 난독화만 있는 책은 열 수 있지만, 본문이 잠긴 책은 열 수 없다.
            let fontOnly = !text.contains("EncryptionMethod") || HTMLText.matches("Algorithm=\"([^\"]+)\"", in: text)
                .allSatisfy { $0[1].contains("embedding") || $0[1].contains("obfuscation") }
            if !fontOnly { throw DocumentImporter.Failure.protected }
        }
        guard let container = try zip.read("META-INF/container.xml"),
              let opfPath = try XMLDocument(data: container).rootElement()?.descendants("rootfile").first?.attr("full-path"),
              let opfData = try zip.read(opfPath),
              let opf = try XMLDocument(data: opfData).rootElement() else { throw DocumentImporter.Failure.unreadable }
        try zip.extractAll(to: content)

        let base = (opfPath as NSString).deletingLastPathComponent
        var result = ImportedContent()
        let meta = opf.child("metadata")
        result.title = meta?.descendants("title").first?.stringValue?.trimmed.nonEmpty
        result.author = meta?.descendants("creator").compactMap { $0.stringValue?.trimmed.nonEmpty }.joined(separator: ", ").nonEmpty

        struct Item { let path, type, properties: String }
        var manifest: [String: Item] = [:]
        for i in opf.child("manifest")?.elements ?? [] {
            guard let id = i.attr("id"), let href = i.attr("href") else { continue }
            manifest[id] = Item(path: resolve(href, base), type: i.attr("media-type") ?? "", properties: i.attr("properties") ?? "")
        }

        let coverID = meta?.descendants("meta").first { $0.attr("name") == "cover" }?.attr("content")
        let cover = manifest.values.first { $0.properties.contains("cover-image") }
            ?? coverID.flatMap { manifest[$0] }
            ?? manifest.values.first { $0.type.hasPrefix("image/") && $0.path.lowercased().contains("cover") }
        if let cover, cover.type.hasPrefix("image/") { result.coverImage = try zip.read(cover.path) }

        for ref in opf.child("spine")?.elements ?? [] where ref.attr("linear") != "no" {
            guard let id = ref.attr("idref"), let item = manifest[id], item.type.contains("html"),
                  let data = try zip.read(item.path) else { continue }
            let html = HTMLText.decode(data)
            let body = HTMLText.firstMatch("<body\\b[^>]*>([\\s\\S]*)</body>", in: html) ?? html
            result.sections.append(SectionInfo(path: item.path, title: "", length: max(1, HTMLText.plain(body).trimmed.count)))
        }
        guard !result.sections.isEmpty else { throw DocumentImporter.Failure.unreadable }

        let indexByPath = Dictionary(result.sections.enumerated().map { ($1.path, $0) }, uniquingKeysWith: { a, _ in a })
        func add(_ title: String?, _ href: String?, _ dir: String, _ level: Int) {
            guard let title = title?.split(whereSeparator: \.isWhitespace).joined(separator: " ").nonEmpty, let href else { return }
            let parts = href.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false)
            guard let index = indexByPath[resolve(String(parts[0]), dir)] else { return }
            result.toc.append(TOCItem(title: title, level: level, index: index, anchor: parts.count > 1 ? String(parts[1]) : nil))
        }

        if let nav = manifest.values.first(where: { $0.properties.split(separator: " ").contains("nav") }),
           let data = try zip.read(nav.path), let root = try? XMLDocument(data: data).rootElement() {
            let dir = (nav.path as NSString).deletingLastPathComponent
            let navs = root.descendants("nav")
            func walk(_ ol: XMLElement, _ level: Int) {
                for li in ol.elements where li.localName == "li" {
                    let a = li.child("a")
                    add(a?.stringValue, a?.attr("href"), dir, level)
                    if let sub = li.child("ol") { walk(sub, level + 1) }
                }
            }
            if let ol = (navs.first { $0.attr("type") == "toc" } ?? navs.first)?.descendants("ol").first { walk(ol, 1) }
        }
        if result.toc.isEmpty, let ncx = manifest.values.first(where: { $0.type.contains("ncx") }),
           let data = try zip.read(ncx.path), let map = try? XMLDocument(data: data).rootElement()?.child("navMap") {
            let dir = (ncx.path as NSString).deletingLastPathComponent
            func walk(_ parent: XMLElement, _ level: Int) {
                for p in parent.elements where p.localName == "navPoint" {
                    add(p.child("navLabel")?.child("text")?.stringValue, p.child("content")?.attr("src"), dir, level)
                    walk(p, level + 1)
                }
            }
            walk(map, 1)
        }
        // 목차에 없는 파일은 앞 장의 제목을 물려받는다.
        var current = result.title ?? ""
        for i in result.sections.indices {
            if let t = result.toc.first(where: { $0.index == i }) { current = t.title }
            result.sections[i].title = current
        }
        return result
    }

    static func resolve(_ href: String, _ dir: String) -> String {
        let decoded = href.removingPercentEncoding ?? href
        var parts = decoded.hasPrefix("/") ? [] : dir.split(separator: "/").map(String.init)
        for p in decoded.split(separator: "/") {
            if p == ".." { _ = parts.popLast() } else if p != "." { parts.append(String(p)) }
        }
        return parts.joined(separator: "/")
    }
}
