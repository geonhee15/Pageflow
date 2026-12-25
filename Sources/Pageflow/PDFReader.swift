import AppKit
import CoreImage
import PageflowCore
import PDFKit
import SwiftUI

/// 쪽을 그린 뒤 종이색을 덧입힌다. 원본 PDF는 건드리지 않는다.
final class ThemedPage: PDFPage {
    override func draw(with box: PDFDisplayBox, to context: CGContext) {
        super.draw(with: box, to: context)
        guard let theme = (document?.delegate as? PDFHost)?.theme, theme != .white else { return }
        context.saveGState()
        transform(context, for: box)
        let area = bounds(for: box).insetBy(dx: -2, dy: -2)
        if theme.isDark {
            // 흰 종이를 뒤집은 뒤 바탕색까지 끌어올린다.
            context.setBlendMode(.difference); context.setFillColor(.white); context.fill(area)
            context.setBlendMode(.multiply); context.setFillColor(NSColor(hex: theme.text).cgColor); context.fill(area)
            context.setBlendMode(.screen); context.setFillColor(NSColor(hex: theme.background).cgColor); context.fill(area)
        } else if theme == .bone {
            context.setBlendMode(.multiply); context.setFillColor(NSColor(hex: theme.background).cgColor); context.fill(area)
        }
        context.restoreGState()
    }
}

/// 그리기는 다른 스레드에서도 불리므로 테마는 잠금 뒤에 둔다.
final class PDFHost: NSObject, PDFDocumentDelegate {
    private let lock = NSLock()
    private var current = ReaderTheme.white
    var theme: ReaderTheme {
        get { lock.withLock { current } }
        set { lock.withLock { current = newValue } }
    }
    func classForPage() -> AnyClass { ThemedPage.self }
}

/// 쪽마다 한 장씩 얹는 투명한 층. PDFView는 쪽 그림을 오래 붙들고 있어서,
/// 바로 보여야 하는 하이라이트는 쪽이 아니라 여기에 그린다.
final class MarkOverlay: NSView {
    weak var pdf: PDFView?
    weak var page: PDFPage?
    var dark = false { didSet { blend(); needsDisplay = true } }
    var marks: [([CGRect], HighlightColor)] = [] { didSet { needsDisplay = true } }
    var flash: [CGRect] = [] { didSet { needsDisplay = true } }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        blend()
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    /// 글자는 그대로 두고 종이만 물들인다.
    private func blend() { compositingFilter = CIFilter(name: dark ? "CIScreenBlendMode" : "CIMultiplyBlendMode") }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func layout() { super.layout(); needsDisplay = true }

    override func draw(_ dirtyRect: NSRect) {
        guard let pdf, let page else { return }
        for (rects, color) in marks { fill(rects, NSColor(hex: color.hex, alpha: dark ? 0.42 : 0.7), pdf, page) }
        fill(flash, NSColor(hex: 0xE4808A, alpha: 0.5), pdf, page)
    }

    private func fill(_ rects: [CGRect], _ color: NSColor, _ pdf: PDFView, _ page: PDFPage) {
        color.setFill()
        for r in rects { convert(pdf.convert(r.insetBy(dx: -1, dy: 0), from: page), from: pdf).fill(using: .sourceOver) }
    }
}

final class BookPDFView: PDFView {
    weak var engine: PDFEngine?
    private var wheel: CGFloat = 0
    private var wheelTime: TimeInterval = 0
    private var fired = false

    private var pending: DispatchWorkItem?
    private var monitor: Any?

    // PDFView는 끌기를 mouseDown 안에서 직접 처리해 mouseUp을 넘겨주지 않을 때가 있다.
    // mouseDown이 끝난 때와 단추를 뗀 때 양쪽에서 기다렸다가, 단추가 떨어져 있으면 한 번만 처리한다.
    override func mouseDown(with event: NSEvent) {
        pending?.cancel()
        super.mouseDown(with: event)
        settle(event)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
        guard window != nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseUp) { [weak self] e in
            if let self, e.window === self.window, self.bounds.contains(self.convert(e.locationInWindow, from: nil)) { self.settle(e) }
            return e
        }
    }

    private func settle(_ event: NSEvent) {
        pending?.cancel()
        let point = convert(event.locationInWindow, from: nil)
        let work = DispatchWorkItem { [weak self] in
            if NSEvent.pressedMouseButtons & 1 == 0 { self?.engine?.mouseReleased(at: point) }
        }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.26, execute: work)
    }

    override func keyDown(with event: NSEvent) {
        guard event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty else { return super.keyDown(with: event) }
        switch event.specialKey {
        case .rightArrow?, .pageDown?: engine?.turn(1)
        case .leftArrow?, .pageUp?: engine?.turn(-1)
        default:
            if event.charactersIgnoringModifiers == " " { engine?.turn(1) } else { super.keyDown(with: event) }
        }
    }

    override func scrollWheel(with event: NSEvent) {
        // 화면에 딱 맞춘 상태에서는 쓸어 넘기기로 쪽을 넘긴다.
        guard displayMode != .singlePageContinuous, scaleFactor <= scaleFactorForSizeToFit * 1.02 else { return super.scrollWheel(with: event) }
        if event.timestamp - wheelTime > 0.14 { wheel = 0; fired = false }
        wheelTime = event.timestamp
        guard !fired else { return }
        wheel += abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY) ? event.scrollingDeltaX : event.scrollingDeltaY
        if abs(wheel) > (event.hasPreciseScrollingDeltas ? 40 : 1) { fired = true; engine?.turn(wheel < 0 ? 1 : -1) }
    }
}

@MainActor
final class PDFEngine: NSObject, ReaderEngine, @preconcurrency PDFPageOverlayViewProvider {
    let model: ReaderModel
    let view = BookPDFView()
    private let host = PDFHost()
    private let document: PDFDocument
    private var finder: [PDFSelection] = []
    private var overlays: [Int: MarkOverlay] = [:]
    private var marks: [Int: [([CGRect], HighlightColor)]] = [:]
    private var flash: (page: Int, rects: [CGRect])?

    init?(model: ReaderModel, book: Book) {
        guard let doc = PDFDocument(url: model.store.original(book)) else { return nil }
        self.model = model
        document = doc
        super.init()
        doc.delegate = host
        view.engine = self
        view.pageShadowsEnabled = false
        view.displaysPageBreaks = true
        view.displayBox = .cropBox
        view.minScaleFactor = 0.1
        view.maxScaleFactor = 8
        if model.toc.isEmpty { model.toc = Self.outline(doc) }
        // 테마를 먼저 정해야 첫 쪽부터 맞는 색으로 그려진다.
        host.theme = model.theme
        refreshHighlights()
        view.pageOverlayViewProvider = self
        view.document = doc
        restyle()
        NotificationCenter.default.addObserver(self, selector: #selector(pageChanged), name: .PDFViewPageChanged, object: view)
        if let page = doc.page(at: min(book.position.index, doc.pageCount - 1)) {
            DispatchQueue.main.async { [view] in view.go(to: page); view.window?.makeFirstResponder(view) }
        }
    }

    private static func outline(_ doc: PDFDocument) -> [TOCItem] {
        guard let root = doc.outlineRoot else { return [] }
        var out: [TOCItem] = []
        func walk(_ o: PDFOutline, _ level: Int) {
            for i in 0..<o.numberOfChildren {
                guard let c = o.child(at: i) else { continue }
                if let page = c.destination?.page, let label = c.label, !label.isEmpty {
                    let n = doc.index(for: page)
                    if n != NSNotFound { out.append(TOCItem(title: label, level: level, index: n)) }
                }
                if level < 3 { walk(c, level + 1) }
            }
        }
        walk(root, 1)
        return out
    }

    @objc private func pageChanged() {
        guard let page = view.currentPage else { return }
        let current = document.index(for: page), n = document.pageCount
        guard current != NSNotFound else { return }
        // 펼친 면에서는 왼쪽 쪽을 자리로 삼고, 오른쪽 쪽까지 읽은 것으로 센다. 첫 쪽은 표지라 홀로 선다.
        let spread = view.displayMode == .twoUp && current > 0
        let i = spread ? current - (current + 1) % 2 : current
        let done = spread ? min(n - 1, i + 1) : i
        model.report(index: i, offset: 0, page: i, pages: n, progress: n <= 1 ? 1 : Double(done) / Double(n - 1),
                     chapter: model.toc.last { $0.index <= i }?.title ?? "")
    }

    func mouseReleased(at point: CGPoint) {
        if let sel = view.currentSelection, let text = sel.string?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty, let page = sel.pages.first {
            let rects = sel.selectionsByLine().filter { $0.pages.first == page }.map { $0.bounds(for: page) }
            guard let first = rects.first else { return }
            let bounds = rects.dropFirst().reduce(first) { $0.union($1) }
            let clean = text.replacingOccurrences(of: "-\\n", with: "", options: .regularExpression)
                .replacingOccurrences(of: "\\s*\\n\\s*", with: " ", options: .regularExpression)
            let s = TextSelection(text: clean, context: sentence(of: sel, on: page), index: document.index(for: page), rects: rects.map(PDFRect.init))
            show(s, view.convert(bounds, from: page))
        } else if let page = view.page(for: point, nearest: false) {
            let p = view.convert(point, to: page), i = document.index(for: page)
            guard let h = model.store.highlights(in: model.bookID).first(where: { h in h.index == i && h.rects.contains { $0.cgRect.insetBy(dx: -2, dy: -2).contains(p) } }) else { return }
            let bounds = h.rects.map(\.cgRect).reduce(h.rects[0].cgRect) { $0.union($1) }
            let sel = page.selection(for: h.rects[0].cgRect)
            let s = TextSelection(text: h.text, context: sel.map { sentence(of: $0, on: page) } ?? h.text, index: i, rects: h.rects, highlightID: h.id)
            show(s, view.convert(bounds, from: page))
        }
    }

    private func show(_ s: TextSelection, _ rect: CGRect) { model.present(s, at: rect, in: view) }

    private func sentence(of sel: PDFSelection, on page: PDFPage) -> String {
        guard let text = page.string, sel.numberOfTextRanges(on: page) > 0 else { return sel.string ?? "" }
        return Sentence.around(sel.range(at: 0, on: page).location, in: text.replacingOccurrences(of: "\n", with: " "))
    }

    // MARK: ReaderEngine

    func turn(_ direction: Int) {
        model.dismissPopover()
        if view.displayMode == .singlePageContinuous {
            if direction > 0 { view.scrollPageDown(nil) } else { view.scrollPageUp(nil) }
        } else if direction > 0 { view.goToNextPage(nil) } else { view.goToPreviousPage(nil) }
    }
    func chapter(_ direction: Int) {
        let now = model.index
        if let item = direction > 0 ? model.toc.first(where: { $0.index > now }) : model.toc.last(where: { $0.index < now }) { go(item) }
    }
    func go(_ item: TOCItem) { if let p = document.page(at: item.index) { view.go(to: p) } }
    func go(_ h: Highlight) {
        guard let p = document.page(at: h.index), let r = h.rects.first?.cgRect else { return }
        view.go(to: r.insetBy(dx: 0, dy: -120), on: p)
    }
    func go(_ hit: SearchHit, query: String) {
        guard finder.indices.contains(hit.ordinal), let page = finder[hit.ordinal].pages.first else { return }
        let sel = finder[hit.ordinal], i = document.index(for: page)
        flash = (i, sel.selectionsByLine().map { $0.bounds(for: page) })
        view.go(to: sel)
        overlays[i]?.flash = flash?.rects ?? []
        Task {
            try? await Task.sleep(for: .seconds(2.6))
            overlays[i]?.flash = []
            if flash?.page == i { flash = nil }
        }
    }
    func seek(_ progress: Double) {
        if let p = document.page(at: Int((progress * Double(document.pageCount - 1)).rounded())) { view.go(to: p) }
    }

    func restyle() {
        let theme = model.theme, page = view.currentPage
        if host.theme != theme {
            host.theme = theme
            // 이미 그려 둔 쪽 그림을 버리게 한다.
            view.document = nil
            overlays = [:]
            view.document = document
            if let page { view.go(to: page) }
        }
        view.backgroundColor = NSColor(hex: theme.background)
        let mode: PDFDisplayMode = switch model.settings.layout {
        case .auto: .twoUp
        case .single: .singlePage
        case .scroll: .singlePageContinuous
        }
        if view.displayMode != mode {
            view.displayMode = mode
            view.displaysAsBook = mode == .twoUp
            view.autoScales = true
            if let page { view.go(to: page) }
        }
        view.autoScales = true
    }

    func refreshHighlights() {
        marks = [:]
        for h in model.store.highlights(in: model.bookID) { marks[h.index, default: []].append((h.rects.map(\.cgRect), h.color)) }
        for (i, o) in overlays { o.marks = marks[i] ?? [] }
    }

    func pdfView(_ view: PDFView, overlayViewFor page: PDFPage) -> NSView? {
        let i = document.index(for: page)
        guard i != NSNotFound else { return nil }
        let o = overlays[i] ?? MarkOverlay()
        overlays[i] = o
        (o.pdf, o.page, o.dark) = (view, page, model.theme.isDark)
        o.marks = marks[i] ?? []
        o.flash = flash?.page == i ? flash?.rects ?? [] : []
        return o
    }

    func pdfView(_ view: PDFView, willEndDisplayingOverlayView overlayView: NSView, for page: PDFPage) {
        let i = document.index(for: page)
        if overlays[i] === overlayView { overlays[i] = nil }
    }

    func clearSelection() { view.clearSelection() }

    func search(_ query: String) async -> [SearchHit] {
        finder = Array(document.findString(query, withOptions: [.caseInsensitive, .diacriticInsensitive]).prefix(300))
        return finder.enumerated().compactMap { n, sel in
            guard let page = sel.pages.first, let text = page.string as NSString?, sel.numberOfTextRanges(on: page) > 0 else { return nil }
            let r = sel.range(at: 0, on: page), a = max(0, r.location - 24), b = min(text.length, r.location + r.length + 48)
            func clean(_ s: String) -> String { s.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression) }
            let i = document.index(for: page)
            return SearchHit(index: i, ordinal: n, before: clean(text.substring(with: NSRange(location: a, length: r.location - a))),
                             match: text.substring(with: r), after: clean(text.substring(with: NSRange(location: r.location + r.length, length: b - r.location - r.length))), place: "\(i + 1)쪽")
        }
    }
}

struct PDFReaderView: NSViewRepresentable {
    let engine: PDFEngine
    func makeNSView(context: Context) -> PDFView { engine.view }
    func updateNSView(_ view: PDFView, context: Context) {}
}
