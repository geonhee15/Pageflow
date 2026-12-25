import AppKit
import PageflowCore
import SwiftUI

/// 화면에서 고른 글. 리플로우 문서는 글자 위치, PDF는 쪽 좌표로 자리를 기억한다.
struct TextSelection: Equatable {
    var text: String
    /// 고른 부분이 들어 있는 문장
    var context: String
    var index: Int
    var start = 0
    var end = 0
    var rects: [PDFRect] = []
    var highlightID: UUID?
}

struct SearchHit: Identifiable, Equatable {
    let id = UUID()
    var index: Int
    /// 같은 섹션(쪽) 안에서 몇 번째 결과인지
    var ordinal: Int
    var before: String
    var match: String
    var after: String
    var place: String
    /// 낱말 가운데에서 잘린 앞머리는 떼고 보여 준다.
    var lead: String {
        guard before.count >= 20, let space = before.firstIndex(of: " ") else { return before }
        return "…" + before[before.index(after: space)...]
    }
}

@MainActor
protocol ReaderEngine: AnyObject {
    func turn(_ direction: Int)
    func chapter(_ direction: Int)
    func go(_ item: TOCItem)
    func go(_ highlight: Highlight)
    func go(_ hit: SearchHit, query: String)
    func seek(_ progress: Double)
    func restyle()
    func refreshHighlights()
    func clearSelection()
    func search(_ query: String) async -> [SearchHit]
}

enum ReaderPanel: String, CaseIterable, Identifiable {
    case toc, highlights, words, search
    var id: String { rawValue }
    var label: String {
        switch self {
        case .toc: "목차"
        case .highlights: "하이라이트"
        case .words: "단어"
        case .search: "검색"
        }
    }
    var symbol: String {
        switch self {
        case .toc: "list.bullet"
        case .highlights: "highlighter"
        case .words: "character.book.closed"
        case .search: "magnifyingglass"
        }
    }
}

@MainActor @Observable
final class ReaderModel {
    let bookID: UUID
    let store = LibraryStore.shared
    let settings = AppSettings.shared
    @ObservationIgnored var engine: (any ReaderEngine)?
    @ObservationIgnored private let popover = PopoverPresenter()

    var toc: [TOCItem] = []
    var index = 0
    var page = 0
    var pages = 1
    var progress = 0.0
    var chapterTitle = ""
    var currentTOC: UUID?
    var panel: ReaderPanel = .toc
    var showsPanel = false
    var isDark = false
    var query = ""
    var hits: [SearchHit] = []
    var isSearching = false
    var searched = ""

    init(bookID: UUID) {
        self.bookID = bookID
        if let b = store.book(bookID) { toc = b.toc; progress = b.position.progress; index = b.position.index }
    }

    var book: Book? { store.book(bookID) }
    var theme: ReaderTheme { settings.theme.resolved(dark: isDark) }

    func report(index: Int, offset: Int, page: Int, pages: Int, progress: Double, chapter: String, anchor: String? = nil) {
        self.index = index; self.page = page; self.pages = max(1, pages); self.progress = progress
        let here = toc.last { $0.index == index && $0.anchor == anchor && anchor != nil } ?? toc.last { $0.index <= index }
        currentTOC = here?.id
        chapterTitle = anchor == nil ? chapter : here?.title ?? chapter
        store.move(bookID, to: ReadingPosition(index: index, offset: offset, progress: progress))
    }

    func open(_ p: ReaderPanel) {
        if showsPanel && panel == p { showsPanel = false } else { panel = p; showsPanel = true }
    }

    func runSearch() async {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard q.count >= 1, let engine else { hits = []; searched = ""; return }
        isSearching = true
        hits = await engine.search(q)
        searched = q
        isSearching = false
    }

    // MARK: 고른 글

    func present(_ s: TextSelection, at rect: CGRect, in view: NSView) {
        guard settings.lookupOnSelect || s.highlightID != nil else {
            popover.show(LookupCard(model: self, selection: s, startsCollapsed: true), at: rect, in: view, paper: theme.card, dark: theme.isDark); return
        }
        popover.show(LookupCard(model: self, selection: s), at: rect, in: view, paper: theme.card, dark: theme.isDark)
    }

    func dismissPopover() { popover.close() }

    func existing(_ s: TextSelection) -> Highlight? {
        if let id = s.highlightID { return store.highlights.first { $0.id == id } }
        return store.highlights.first { $0.bookID == bookID && $0.index == s.index && $0.start == s.start && $0.end == s.end && $0.rects == s.rects }
    }

    /// 같은 자리에 이미 칠한 것이 있으면 색만 바꾸고, 같은 색을 다시 누르면 지운다.
    func paint(_ s: TextSelection, _ color: HighlightColor) {
        if let h = existing(s) {
            if h.color == color { store.removeHighlight(h.id) } else { store.updateHighlight(h.id) { $0.color = color } }
        } else {
            store.add(Highlight(bookID: bookID, color: color, text: s.text, index: s.index, start: s.start, end: s.end, rects: s.rects))
            engine?.clearSelection()
        }
        engine?.refreshHighlights()
    }

    func remove(_ h: Highlight) { store.removeHighlight(h.id); engine?.refreshHighlights() }

    func place(_ index: Int) -> String {
        guard let book else { return "" }
        if book.format == .pdf { return "\(index + 1)쪽" }
        return book.sections.indices.contains(index) ? book.sections[index].title : ""
    }
}

@MainActor
final class PopoverPresenter: NSObject {
    private var popover: NSPopover?

    func show<V: View>(_ view: V, at rect: CGRect, in host: NSView, paper: UInt32, dark: Bool) {
        close()
        guard host.window != nil else { return }
        let p = NSPopover()
        p.behavior = .transient
        p.animates = true
        p.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        // 재질이 비치면 글이 흐려지므로 화살표까지 종이색으로 채운다.
        p.hasFullSizeContent = true
        let controller = NSHostingController(rootView: view.background(Color(hex: paper).ignoresSafeArea()))
        controller.sizingOptions = [.preferredContentSize]
        p.contentViewController = controller
        popover = p
        let visible = rect.intersection(host.bounds)
        p.show(relativeTo: visible.isNull || visible.isEmpty ? rect : visible, of: host, preferredEdge: host.isFlipped ? .maxY : .minY)
    }

    func close() { popover?.close(); popover = nil }
}
