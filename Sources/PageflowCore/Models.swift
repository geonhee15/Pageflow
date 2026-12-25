import Foundation

public enum BookFormat: String, Codable, CaseIterable, Sendable {
    case pdf, epub, docx, doc, rtf, odt, html, markdown, text

    public init?(fileExtension ext: String) {
        switch ext.lowercased() {
        case "pdf": self = .pdf
        case "epub": self = .epub
        case "docx": self = .docx
        case "doc": self = .doc
        case "rtf": self = .rtf
        case "odt": self = .odt
        case "html", "htm", "xhtml": self = .html
        case "md", "markdown", "mdown": self = .markdown
        case "txt", "text": self = .text
        default: return nil
        }
    }

    public static let fileExtensions = ["pdf", "epub", "docx", "doc", "rtf", "odt", "html", "htm", "xhtml",
                                        "md", "markdown", "mdown", "txt", "text"]

    public var label: String {
        switch self {
        case .pdf: "PDF"
        case .epub: "EPUB"
        case .docx, .doc: "Word"
        case .rtf: "RTF"
        case .odt: "ODT"
        case .html: "HTML"
        case .markdown: "Markdown"
        case .text: "텍스트"
        }
    }
}

public struct CoverStyle: Codable, Hashable, Sendable {
    public enum Kind: String, Codable, Sendable { case marbled, image }
    public var kind: Kind
    public var seed: UInt64
    public var pattern: MarblePattern
    public var palette: MarblePalette

    public init(kind: Kind = .marbled, seed: UInt64, pattern: MarblePattern, palette: MarblePalette) {
        self.kind = kind; self.seed = seed; self.pattern = pattern; self.palette = palette
    }

    /// 제목이 같으면 언제나 같은 표지가 나온다.
    public init(title: String) {
        var h: UInt64 = 0xcbf2_9ce4_8422_2325
        for b in title.utf8 { h = (h ^ UInt64(b)) &* 0x100_0000_01b3 }
        var rng = SplitMix(seed: h)
        self.init(seed: h, pattern: MarblePattern.allCases[rng.int(MarblePattern.allCases.count)],
                  palette: MarblePalette.allCases[rng.int(MarblePalette.allCases.count)])
    }
}

public struct SectionInfo: Codable, Hashable, Sendable {
    /// content 폴더 기준 상대 경로
    public var path: String
    public var title: String
    public var length: Int
    public init(path: String, title: String, length: Int) {
        self.path = path; self.title = title; self.length = length
    }
}

public struct TOCItem: Codable, Hashable, Identifiable, Sendable {
    public var id = UUID()
    public var title: String
    public var level: Int
    /// 리플로우 문서는 섹션 번호, PDF는 쪽 번호(0부터)
    public var index: Int
    public var anchor: String?
    public init(title: String, level: Int, index: Int, anchor: String? = nil) {
        self.title = title; self.level = level; self.index = index; self.anchor = anchor
    }
}

public struct ReadingPosition: Codable, Hashable, Sendable {
    public var index = 0
    public var offset = 0
    public var progress = 0.0
    public init(index: Int = 0, offset: Int = 0, progress: Double = 0) {
        self.index = index; self.offset = offset; self.progress = progress
    }
}

public struct Book: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID
    public var title: String
    public var author: String
    public var format: BookFormat
    public var fileName: String
    public var addedAt: Date
    public var openedAt: Date?
    public var finishedAt: Date?
    public var isFavorite = false
    public var shelves: Set<UUID> = []
    public var cover: CoverStyle
    public var sections: [SectionInfo] = []
    public var toc: [TOCItem] = []
    public var pageCount = 0
    public var position = ReadingPosition()

    public init(id: UUID = UUID(), title: String, author: String, format: BookFormat, fileName: String,
                addedAt: Date = .now, cover: CoverStyle) {
        self.id = id; self.title = title; self.author = author; self.format = format
        self.fileName = fileName; self.addedAt = addedAt; self.cover = cover
    }

    public var totalLength: Int { sections.reduce(0) { $0 + $1.length } }
    /// 책등 두께를 정할 때 쓰는 어림 쪽수
    public var estimatedPages: Int { format == .pdf ? pageCount : max(1, totalLength / 700) }
    public var isReading: Bool { finishedAt == nil && openedAt != nil }
}

public struct Shelf: Codable, Hashable, Identifiable, Sendable {
    public var id = UUID()
    public var name: String
    public init(name: String) { self.name = name }
}

public enum HighlightColor: String, Codable, CaseIterable, Sendable {
    case ochre, rose, moss, indigo
    public var label: String {
        switch self {
        case .ochre: "황토"
        case .rose: "꼭두서니"
        case .moss: "이끼"
        case .indigo: "쪽빛"
        }
    }
    /// 밝은 종이 위에 겹쳐 칠하는 색
    public var hex: UInt32 {
        switch self {
        case .ochre: 0xF2C14E
        case .rose: 0xF09A9A
        case .moss: 0xA9C77F
        case .indigo: 0x93B4E0
        }
    }
}

public struct PDFRect: Codable, Hashable, Sendable {
    public var x, y, w, h: Double
    public init(_ r: CGRect) { x = r.minX; y = r.minY; w = r.width; h = r.height }
    public var cgRect: CGRect { CGRect(x: x, y: y, width: w, height: h) }
}

public struct Highlight: Codable, Hashable, Identifiable, Sendable {
    public var id = UUID()
    public var bookID: UUID
    public var color: HighlightColor
    public var text: String
    public var note = ""
    public var createdAt = Date.now
    public var index: Int
    public var start = 0
    public var end = 0
    public var rects: [PDFRect] = []
    public init(bookID: UUID, color: HighlightColor, text: String, index: Int, start: Int = 0, end: Int = 0,
                rects: [PDFRect] = []) {
        self.bookID = bookID; self.color = color; self.text = text
        self.index = index; self.start = start; self.end = end; self.rects = rects
    }
}

public struct SavedWord: Codable, Hashable, Identifiable, Sendable {
    public var id = UUID()
    public var term: String
    public var pronunciation: String
    public var meaning: String
    public var context: String
    public var bookID: UUID?
    public var createdAt = Date.now
    public var isLearned = false
    public init(term: String, pronunciation: String, meaning: String, context: String, bookID: UUID?) {
        self.term = term; self.pronunciation = pronunciation; self.meaning = meaning
        self.context = context; self.bookID = bookID
    }
}

/// 재현 가능한 난수
public struct SplitMix: RandomNumberGenerator, Sendable {
    private var state: UInt64
    public init(seed: UInt64) { state = seed }
    public mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
    public mutating func unit() -> Double { Double(next() >> 11) / Double(1 << 53) }
    public mutating func range(_ a: Double, _ b: Double) -> Double { a + (b - a) * unit() }
    public mutating func int(_ n: Int) -> Int { Int(next() % UInt64(n)) }
}
