import Foundation

/// 변환기들이 공통으로 내놓는 문단 단위
public struct Block {
    public var html: String
    public var headingLevel: Int?
    public var text: String
    public init(html: String, headingLevel: Int? = nil, text: String) {
        self.html = html; self.headingLevel = headingLevel; self.text = text
    }
}

public struct ImportedContent {
    public var title: String?
    public var author: String?
    public var sections: [SectionInfo] = []
    public var toc: [TOCItem] = []
    public var coverImage: Data?
    public init() {}
}

enum BlockWriter {
    /// 이보다 길면 제목이 없어도 문단 경계에서 나눈다. 한 번에 띄우는 양을 가볍게 유지하기 위한 값.
    static let softLimit = 40_000
    /// 이보다 짧은 장은 다음 장과 이어 붙인다. 펼친 면이 텅 비는 것을 막는다.
    static let shortest = 1_500

    static func write(_ blocks: [Block], to folder: URL, fallbackTitle: String, shortest: Int = shortest) throws -> (sections: [SectionInfo], toc: [TOCItem]) {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // 가장 큰 제목이 한 번뿐이면(문서 제목) 그 아래 단계에서 장을 나눈다.
        let levels = blocks.compactMap(\.headingLevel)
        let splitLevel = Set(levels).sorted().first { l in levels.filter { $0 == l }.count > 1 } ?? levels.min() ?? 1

        var sections: [SectionInfo] = [], toc: [TOCItem] = []
        var html = "", title = "", length = 0, headingOnly = true

        func flush() throws {
            guard !html.isEmpty else { return }
            let name = String(format: "s%04d.html", sections.count)
            try html.write(to: folder.appendingPathComponent(name), atomically: true, encoding: .utf8)
            sections.append(SectionInfo(path: name, title: title, length: max(1, length)))
            html = ""; length = 0; headingOnly = true
        }

        for (i, block) in blocks.enumerated() {
            if let level = block.headingLevel, !block.text.isEmpty {
                // 제목 바로 아래 이어지는 작은 제목은 같은 장에 둔다.
                if level <= splitLevel, !headingOnly, length >= shortest { try flush() }
                if html.isEmpty || headingOnly && title.isEmpty { title = block.text }
                let anchor = "pf-h\(i)"
                if level <= 3 { toc.append(TOCItem(title: block.text, level: level, index: sections.count, anchor: anchor)) }
                html += "<h\(level) id=\"\(anchor)\">\(block.html)</h\(level)>\n"
            } else {
                if length > softLimit { try flush() }
                html += block.html + "\n"
                if !block.text.isEmpty || block.html.contains("<img") { headingOnly = false }
            }
            length += block.text.count
        }
        try flush()
        if sections.isEmpty {
            html = "<p></p>"; title = fallbackTitle
            try flush()
        }
        for i in sections.indices where sections[i].title.isEmpty { sections[i].title = fallbackTitle }
        let base = (toc.map(\.level).min() ?? 1) - 1
        for i in toc.indices { toc[i].level -= base }
        return (sections, toc)
    }
}
