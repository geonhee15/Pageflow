import AppKit
import PageflowCore
import SwiftUI

extension Color {
    init(hex: UInt32) {
        self.init(.sRGB, red: Double((hex >> 16) & 255) / 255, green: Double((hex >> 8) & 255) / 255, blue: Double(hex & 255) / 255)
    }
    static func adaptive(light: UInt32, dark: UInt32) -> Color {
        Color(nsColor: NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? NSColor(hex: dark) : NSColor(hex: light) })
    }
    /// 꼭두서니 물감. 가름끈과 강조에만 쓴다.
    static let madder = adaptive(light: 0xA3303F, dark: 0xE4808A)
    /// 표지에 붙이는 제목 종이
    static let label = Color(hex: 0xF4EFE3)
    static let labelInk = Color(hex: 0x23201C)
}

extension NSColor {
    convenience init(hex: UInt32, alpha: CGFloat = 1) {
        self.init(srgbRed: CGFloat((hex >> 16) & 255) / 255, green: CGFloat((hex >> 8) & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: alpha)
    }
}

extension Font {
    /// 책 제목에 쓰는 명조
    static func book(_ size: CGFloat, weight: Font.Weight = .regular) -> Font {
        // AppleMyungjo는 굵기가 하나라 나눔명조가 있으면 먼저 쓴다.
        let bold = weight != .regular
        for name in bold ? ["NanumMyeongjoBold", "NanumMyeongjo"] : ["NanumMyeongjo"] where NSFont(name: name, size: size) != nil {
            return .custom(name, fixedSize: size)
        }
        return .custom("AppleMyungjo", fixedSize: size)
    }
}

enum ReaderTheme: String, CaseIterable, Identifiable {
    case system, white, bone, slate, ink
    var id: String { rawValue }
    var label: String {
        switch self {
        case .system: "시스템"
        case .white: "흰 종이"
        case .bone: "미색"
        case .slate: "석판"
        case .ink: "먹"
        }
    }
    func resolved(dark: Bool) -> ReaderTheme { self == .system ? (dark ? .ink : .white) : self }
    var background: UInt32 {
        switch self {
        case .system, .white: 0xFFFFFF
        case .bone: 0xF3EBD9
        case .slate: 0x34373B
        case .ink: 0x141517
        }
    }
    var text: UInt32 {
        switch self {
        case .system, .white: 0x1D1D1F
        case .bone: 0x3A2F23
        case .slate: 0xDEDFE0
        case .ink: 0xC9C8C4
        }
    }
    /// 본문 위에 뜨는 사전 카드의 바탕
    var card: UInt32 {
        switch self {
        case .system, .white: 0xFFFFFF
        case .bone: 0xFBF6EA
        case .slate: 0x3F4348
        case .ink: 0x212326
        }
    }
    var link: UInt32 { isDark ? 0xE4808A : 0xA3303F }
    var isDark: Bool { self == .slate || self == .ink }
}

struct ReaderFont: Identifiable, Hashable {
    let id: String
    let label: String
    let css: String

    static let all: [ReaderFont] = [
        .init(id: "myungjo", label: "명조", css: "\"Iowan Old Style\", \"Nanum Myeongjo\", AppleMyungjo, serif"),
        .init(id: "gothic", label: "고딕", css: "-apple-system, \"Apple SD Gothic Neo\", sans-serif"),
        .init(id: "newyork", label: "New York", css: "ui-serif, \"New York\", \"Nanum Myeongjo\", AppleMyungjo, serif"),
        .init(id: "charter", label: "Charter", css: "Charter, \"Nanum Myeongjo\", AppleMyungjo, serif"),
        .init(id: "palatino", label: "Palatino", css: "Palatino, \"Nanum Myeongjo\", AppleMyungjo, serif"),
        .init(id: "avenir", label: "Avenir", css: "\"Avenir Next\", \"Apple SD Gothic Neo\", sans-serif"),
    ]
    static func find(_ id: String) -> ReaderFont { all.first { $0.id == id } ?? all[0] }
    var preview: Font {
        switch id {
        case "myungjo": .book(17)
        case "gothic": .system(size: 17)
        case "newyork": .system(size: 17, design: .serif)
        case "charter": .custom("Charter", fixedSize: 17)
        case "palatino": .custom("Palatino", fixedSize: 17)
        default: .custom("Avenir Next", fixedSize: 17)
        }
    }
}

enum PageLayout: String, CaseIterable, Identifiable {
    case auto, single, scroll
    var id: String { rawValue }
    var label: String {
        switch self {
        case .auto: "펼친 면"
        case .single: "한 쪽"
        case .scroll: "스크롤"
        }
    }
    var symbol: String {
        switch self {
        case .auto: "book"
        case .single: "doc.plaintext"
        case .scroll: "scroll"
        }
    }
}

enum AIProvider: String, CaseIterable, Identifiable {
    case apple, ollama, off
    var id: String { rawValue }
    var label: String {
        switch self {
        case .apple: "Apple Intelligence"
        case .ollama: "Ollama"
        case .off: "사용 안 함"
        }
    }
}

@MainActor @Observable
final class AppSettings {
    static let shared = AppSettings()
    @ObservationIgnored private let store: UserDefaults = {
        // 테스트용 서재를 따로 쓸 때는 설정도 섞이지 않게 한다.
        ProcessInfo.processInfo.environment["PAGEFLOW_HOME"] != nil ? UserDefaults(suiteName: "io.github.geonhee15.pageflow.dev")! : .standard
    }()

    var theme: ReaderTheme { didSet { store.set(theme.rawValue, forKey: "theme") } }
    var fontID: String { didSet { store.set(fontID, forKey: "font") } }
    var fontSize: Double { didSet { store.set(fontSize, forKey: "fontSize") } }
    var lineHeight: Double { didSet { store.set(lineHeight, forKey: "lineHeight") } }
    var margin: Double { didSet { store.set(margin, forKey: "margin") } }
    var layout: PageLayout { didSet { store.set(layout.rawValue, forKey: "layout") } }
    var justify: Bool { didSet { store.set(justify, forKey: "justify") } }
    var lookupOnSelect: Bool { didSet { store.set(lookupOnSelect, forKey: "lookupOnSelect") } }
    var provider: AIProvider { didSet { store.set(provider.rawValue, forKey: "provider") } }
    var ollamaModel: String { didSet { store.set(ollamaModel, forKey: "ollamaModel") } }
    var spineView: Bool { didSet { store.set(spineView, forKey: "spineView") } }

    private init() {
        let store = store
        func double(_ key: String, _ fallback: Double) -> Double { store.object(forKey: key) as? Double ?? fallback }
        func bool(_ key: String, _ fallback: Bool) -> Bool { store.object(forKey: key) as? Bool ?? fallback }
        theme = store.string(forKey: "theme").flatMap(ReaderTheme.init) ?? .system
        fontID = store.string(forKey: "font") ?? "myungjo"
        fontSize = double("fontSize", 18)
        lineHeight = double("lineHeight", 1.8)
        margin = double("margin", 64)
        layout = store.string(forKey: "layout").flatMap(PageLayout.init) ?? .auto
        justify = bool("justify", false)
        lookupOnSelect = bool("lookupOnSelect", true)
        provider = store.string(forKey: "provider").flatMap(AIProvider.init) ?? .apple
        ollamaModel = store.string(forKey: "ollamaModel") ?? ""
        spineView = bool("spineView", false)
    }
}
