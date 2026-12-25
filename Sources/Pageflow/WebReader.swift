import AppKit
import PageflowCore
import SwiftUI
import UniformTypeIdentifiers
import WebKit

/// pageflow://<책 id>/<경로> 를 서재 폴더 안의 파일로 이어 준다. 폴더 밖은 읽지 않는다.
final class BookSchemeHandler: NSObject, WKURLSchemeHandler {
    private let root: URL
    private let sections: Set<String>
    var styles = ""

    init(content: URL, sections: [SectionInfo]) {
        root = content
        self.sections = Set(sections.map(\.path))
    }

    func webView(_ webView: WKWebView, start task: any WKURLSchemeTask) {
        guard let url = task.request.url else { return }
        let path = String((url.path(percentEncoded: false)).drop { $0 == "/" })
        guard let file = root.contained(path), let data = try? Data(contentsOf: file) else {
            task.didFailWithError(URLError(.fileDoesNotExist)); return
        }
        var body = data, type = UTType(filenameExtension: file.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
        if sections.contains(path) {
            body = Data(SectionPage.compose(source: HTMLText.decode(data), styles: styles).utf8)
            type = "text/html; charset=utf-8"
        }
        let headers = [
            "Content-Type": type, "Content-Length": String(body.count),
            // 책 안의 스크립트와 외부 요청을 모두 막는다.
            "Content-Security-Policy": "default-src 'none'; img-src pageflow: data:; style-src pageflow: 'unsafe-inline'; font-src pageflow: data:; media-src pageflow:",
        ]
        task.didReceive(HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: headers)!)
        task.didReceive(body)
        task.didFinish()
    }
    func webView(_ webView: WKWebView, stop task: any WKURLSchemeTask) {}
}

/// 메시지 핸들러가 웹뷰를 붙잡아 두지 않게 한다.
private final class WeakHandler: NSObject, WKScriptMessageHandler {
    weak var target: WebEngine?
    init(_ t: WebEngine) { target = t }
    func userContentController(_ c: WKUserContentController, didReceive message: WKScriptMessage) {
        MainActor.assumeIsolated { target?.receive(message) }
    }
}

@MainActor
final class WebEngine: NSObject, ReaderEngine, WKNavigationDelegate {
    let model: ReaderModel
    let webView: WKWebView
    private let handler: BookSchemeHandler
    private let world = WKContentWorld.world(name: "pageflow")
    private let sections: [SectionInfo]
    private let before: [Int]
    private let total: Int
    private var section: Int
    private var target: [String: Any]?
    private var isReady = false

    init(model: ReaderModel, book: Book) {
        self.model = model
        sections = book.sections
        var sum = 0
        before = sections.map { s in defer { sum += s.length }; return sum }
        total = max(1, sum)
        section = min(max(0, book.position.index), max(0, sections.count - 1))
        handler = BookSchemeHandler(content: model.store.content(book.id), sections: sections)

        let config = WKWebViewConfiguration()
        config.setURLSchemeHandler(handler, forURLScheme: "pageflow")
        config.websiteDataStore = .nonPersistent()
        config.defaultWebpagePreferences.allowsContentJavaScript = false
        webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 900, height: 700), configuration: config)
        super.init()
        config.userContentController.addUserScript(WKUserScript(source: ReaderAssets.script, injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: world))
        config.userContentController.add(WeakHandler(self), contentWorld: world, name: "pf")
        webView.navigationDelegate = self
        webView.underPageBackgroundColor = .clear
        webView.setValue(false, forKey: "drawsBackground")
        webView.allowsMagnification = false
        load(section, ["kind": "offset", "value": book.position.offset])
    }

    private func load(_ index: Int, _ target: [String: Any]) {
        guard sections.indices.contains(index) else { return }
        model.dismissPopover()
        section = index
        self.target = target
        isReady = false
        handler.styles = ReaderAssets.css(model.settings, theme: model.theme)
        var parts = URLComponents()
        parts.scheme = "pageflow"; parts.host = model.bookID.uuidString.lowercased(); parts.path = "/" + sections[index].path
        if let url = parts.url { webView.load(URLRequest(url: url)) }
    }

    private func call(_ js: String, _ args: [String: Any] = [:]) {
        webView.callAsyncJavaScript(js, arguments: args, in: nil, in: world) { _ in }
    }

    private var prefs: [String: Any] {
        ["margin": model.settings.margin, "columns": model.settings.layout.rawValue,
         "anchors": model.toc.filter { $0.index == section }.compactMap(\.anchor)]
    }

    func receive(_ message: WKScriptMessage) {
        guard let m = message.body as? [String: Any], let type = m["type"] as? String else { return }
        func int(_ k: String) -> Int { (m[k] as? NSNumber)?.intValue ?? 0 }
        switch type {
        case "ready":
            isReady = true
            refreshHighlights()
            call("pf.configure(p, t)", ["p": prefs, "t": target ?? ["kind": "offset", "value": 0]])
            target = nil
            webView.window?.makeFirstResponder(webView)
        case "pos":
            // 마지막 쪽에서는 남은 글자를 모두 읽은 것으로 친다.
            let page = int("page"), pages = int("pages"), length = Double(sections[section].length)
            let isEnd = model.settings.layout != .scroll && page == pages - 1
            let share = isEnd ? 1 : min(1, Double(int("offset")) / Double(max(1, int("total"))))
            let atVeryEnd = isEnd && section == sections.count - 1
            // 짧은 장은 첫 쪽이 곧 마지막 쪽이라, 진행률은 장의 시작부터 센다.
            let value = atVeryEnd ? 1 : (Double(before[section]) + length * (pages == 1 && isEnd ? 0 : share)) / Double(total)
            model.report(index: section, offset: int("offset"), page: page, pages: pages, progress: min(1, value),
                         chapter: sections[section].title, anchor: (m["anchor"] as? String).flatMap { $0.isEmpty ? nil : $0 })
        case "edge":
            let d = int("direction")
            if sections.indices.contains(section + d) { load(section + d, d > 0 ? ["kind": "offset", "value": 0] : ["kind": "end"]) }
        case "selection", "mark":
            guard let r = (m["rect"] as? [NSNumber])?.map(\.doubleValue), r.count == 4 else { return }
            let s = TextSelection(text: m["text"] as? String ?? "", context: Sentence.around(int("at"), in: m["block"] as? String ?? ""),
                                  index: section, start: int("start"), end: int("end"), highlightID: UUID(uuidString: m["id"] as? String ?? ""))
            model.present(s, at: CGRect(x: r[0], y: r[1], width: r[2], height: r[3]), in: webView)
        default: break
        }
    }

    // MARK: ReaderEngine

    func turn(_ direction: Int) { model.dismissPopover(); call("pf.turn(d)", ["d": direction]) }
    func chapter(_ direction: Int) { load(section + direction, ["kind": "offset", "value": 0]) }
    func go(_ item: TOCItem) { go(item.index, item.anchor.map { ["kind": "anchor", "value": $0] } ?? ["kind": "offset", "value": 0]) }
    func go(_ h: Highlight) { go(h.index, ["kind": "offset", "value": h.start]) }
    func go(_ hit: SearchHit, query: String) { go(hit.index, ["kind": "match", "value": query, "ordinal": hit.ordinal]) }

    private func go(_ index: Int, _ t: [String: Any]) {
        if index == section, isReady { call("pf.go(t, true)", ["t": t]) } else { load(index, t) }
    }

    func seek(_ progress: Double) {
        let want = progress * Double(total)
        let i = before.lastIndex { Double($0) <= want } ?? 0
        go(i, ["kind": "fraction", "value": min(1, (want - Double(before[i])) / Double(max(1, sections[i].length)))])
    }

    func restyle() {
        guard isReady else { return }
        call("pf.style(css); pf.configure(p, null)", ["css": ReaderAssets.css(model.settings, theme: model.theme), "p": prefs])
    }

    func refreshHighlights() {
        let list = model.store.highlights(in: model.bookID).filter { $0.index == section }
            .map { ["id": $0.id.uuidString, "color": $0.color.rawValue, "start": $0.start, "end": $0.end] as [String: Any] }
        call("pf.marks(list)", ["list": list])
    }

    func clearSelection() { call("pf.clear()") }

    func search(_ query: String) async -> [SearchHit] {
        let folder = model.store.content(model.bookID), sections = sections
        return await Task.detached {
            var out: [SearchHit] = []
            for (i, s) in sections.enumerated() {
                guard let data = try? Data(contentsOf: folder.appendingPathComponent(s.path)) else { continue }
                let html = HTMLText.decode(data)
                let text = HTMLText.plain(html)
                var from = text.startIndex, n = 0
                while let r = text.range(of: query, options: .caseInsensitive, range: from..<text.endIndex), out.count < 300 {
                    out.append(.init(index: i, ordinal: n, before: Self.squash(text[..<r.lowerBound].suffix(24)), match: String(text[r]),
                                     after: Self.squash(text[r.upperBound...].prefix(48)), place: s.title))
                    n += 1; from = r.upperBound
                }
            }
            return out
        }.value
    }
    nonisolated private static func squash(_ s: Substring) -> String { s.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression) }

    // MARK: 이동 정책

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
        guard action.navigationType == .linkActivated, let url = action.request.url else {
            decisionHandler(action.request.url?.scheme == "pageflow" ? .allow : .cancel); return
        }
        decisionHandler(.cancel)
        if url.scheme == "pageflow" {
            let path = String(url.path(percentEncoded: false).drop { $0 == "/" })
            guard let i = sections.firstIndex(where: { $0.path == path }) else { return }
            let anchor = url.fragment(percentEncoded: false)
            go(i, anchor.map { ["kind": "anchor", "value": $0] } ?? ["kind": "offset", "value": 0])
        } else if ["http", "https", "mailto"].contains(url.scheme) { NSWorkspace.shared.open(url) }
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        load(section, ["kind": "offset", "value": model.book?.position.offset ?? 0])
    }
}

struct WebReaderView: NSViewRepresentable {
    let engine: WebEngine
    func makeNSView(context: Context) -> WKWebView { engine.webView }
    func updateNSView(_ view: WKWebView, context: Context) {}
}

enum Sentence {
    /// 문단에서 주어진 위치를 품은 문장 하나를 고른다. offset은 UTF-16 기준이다.
    static func around(_ offset: Int, in block: String) -> String {
        let ns = block as NSString
        guard ns.length > 0 else { return "" }
        let at = min(max(0, offset), ns.length - 1)
        var found = ""
        ns.enumerateSubstrings(in: NSRange(location: 0, length: ns.length), options: .bySentences) { s, _, enclosing, stop in
            if NSLocationInRange(at, enclosing) { found = s ?? ""; stop.pointee = true }
        }
        let text = found.isEmpty ? block : found
        return String(text.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines).prefix(500))
    }
}
