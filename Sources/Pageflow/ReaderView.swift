import PageflowCore
import SwiftUI

struct ReaderWindow: View {
    let bookID: UUID
    @State private var model: ReaderModel?
    @State private var failed = false
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Group {
            if let model, model.book != nil { ReaderView(model: model) }
            else if failed {
                ContentUnavailableView("책을 열 수 없어요", systemImage: "book.closed", description: Text("서재에서 지워졌거나 파일을 찾을 수 없어요."))
            } else { Color.clear }
        }
        .frame(minWidth: 560, minHeight: 480)
        .task(id: bookID) { open() }
    }

    private func open() {
        guard model == nil else { return }
        guard let book = LibraryStore.shared.book(bookID) else { failed = true; return }
        let m = ReaderModel(bookID: bookID)
        m.isDark = NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        if book.format == .pdf { m.engine = PDFEngine(model: m, book: book) } else { m.engine = WebEngine(model: m, book: book) }
        guard m.engine != nil else { failed = true; return }
        LibraryStore.shared.update(bookID) { $0.openedAt = .now }
        model = m
    }
}

struct ReaderView: View {
    @Bindable var model: ReaderModel
    @State private var showsStyle = false

    private var theme: ReaderTheme { model.theme }
    private var background: Color { Color(hex: theme.background) }

    /// 값이 바뀌면 본문 모양을 다시 입힌다.
    private var styleKey: String {
        let s = model.settings
        return "\(theme.rawValue)|\(s.fontID)|\(s.fontSize)|\(s.lineHeight)|\(s.margin)|\(s.layout.rawValue)|\(s.justify)"
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            page
            footer
        }
        .background(background.ignoresSafeArea())
        .overlay(alignment: .top) {
            // 이어서 읽을 때 글이 제목 막대 밑으로 비치지 않게 한다.
            if model.settings.layout == .scroll, model.engine is WebEngine {
                LinearGradient(stops: [.init(color: background, location: 0.72), .init(color: background.opacity(0), location: 1)], startPoint: .top, endPoint: .bottom)
                    .frame(height: 68).ignoresSafeArea(edges: .top).allowsHitTesting(false)
            }
        }
        .overlay { edges }
        .inspector(isPresented: $model.showsPanel) {
            ReaderPanelView(model: model).inspectorColumnWidth(min: 250, ideal: 290, max: 380)
        }
        .navigationTitle(model.book?.title ?? "")
        .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
        .toolbar { toolbar }
        .preferredColorScheme(model.settings.theme == .system ? nil : theme.isDark ? .dark : .light)
        .focusedSceneValue(\.reader, model)
        .onChange(of: styleKey) { model.engine?.restyle() }
        .onReceive(DistributedNotificationCenter.default().publisher(for: .init("AppleInterfaceThemeChangedNotification"))) { _ in
            // 알림 직후에는 아직 옛 값이라 한 박자 쉬고 읽는다.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                model.isDark = UserDefaults.standard.string(forKey: "AppleInterfaceStyle") == "Dark"
            }
        }
        .onDisappear { model.dismissPopover(); model.store.flush() }
    }

    @ViewBuilder private var page: some View {
        if let e = model.engine as? WebEngine { WebReaderView(engine: e).ignoresSafeArea(edges: .top) }
        else if let e = model.engine as? PDFEngine { PDFReaderView(engine: e).padding(.bottom, 44) }
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            Button { showsStyle.toggle() } label: { Label("보기 설정", systemImage: "textformat.size") }
                .help("보기 설정")
                .popover(isPresented: $showsStyle, arrowEdge: .bottom) { 
                    StylePanel(isPDF: model.book?.format == .pdf)
                        .background(Color(hex: theme.card).ignoresSafeArea())
                        .environment(\.colorScheme, theme.isDark ? .dark : .light)
                }
            ForEach(ReaderPanel.allCases) { p in
                Toggle(isOn: Binding(get: { model.showsPanel && model.panel == p }, set: { _ in model.open(p) })) { Label(p.label, systemImage: p.symbol) }
                    .help(p.label)
            }
        }
    }

    private var edges: some View {
        HStack { EdgeButton(direction: -1, model: model); Spacer(minLength: 0); EdgeButton(direction: 1, model: model) }
            .padding(.vertical, 90)
            .opacity(model.settings.layout == .scroll ? 0 : 1)
            .allowsHitTesting(model.settings.layout != .scroll)
    }

    private var footer: some View {
        HStack(spacing: 14) {
            Text(model.chapterTitle).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
            Scrubber(value: model.progress, text: Color(hex: theme.text)) { model.engine?.seek($0) }.frame(maxWidth: 260)
            Text(place).monospacedDigit().lineLimit(1).frame(maxWidth: .infinity, alignment: .trailing)
        }
        .font(.callout)
        .foregroundStyle(Color(hex: theme.text).opacity(0.62))
        .padding(.horizontal, 24).frame(height: 44)
        .background(background)
    }

    private var place: String {
        let percent = "\(Int((model.progress * 100).rounded(.down)))%"
        if model.book?.format == .pdf { return "\(model.pages)쪽 중 \(model.page + 1)쪽 · \(percent)" }
        if model.settings.layout == .scroll { return percent }
        let left = model.pages - model.page - 1
        return (left > 0 ? "이 장 \(left)쪽 남음" : "이 장 마지막 쪽") + " · \(percent)"
    }
}

/// 책 전체에서 지금 있는 곳. 끌거나 눌러 옮겨 간다.
private struct Scrubber: View {
    let value: Double
    let text: Color
    let seek: (Double) -> Void
    @State private var drag: Double?
    @State private var hovering = false

    var body: some View {
        GeometryReader { g in
            let v = drag ?? value
            ZStack(alignment: .leading) {
                Capsule().fill(text.opacity(0.16)).frame(height: 3)
                Capsule().fill(Color(hex: 0xB9444F)).frame(width: max(3, g.size.width * v), height: 3)
                Circle().fill(Color(hex: 0xB9444F)).frame(width: 11, height: 11).offset(x: (g.size.width - 11) * v).opacity(hovering || drag != nil ? 1 : 0)
            }
            .frame(maxHeight: .infinity)
            .contentShape(.rect)
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { drag = min(1, max(0, $0.location.x / g.size.width)) }
                .onEnded { _ in if let d = drag { seek(d) }; drag = nil })
        }
        .frame(height: 24)
        .onHover { hovering = $0 }
        .help("\(Int((drag ?? value) * 100))%")
        .accessibilityElement()
        .accessibilityLabel("읽은 위치")
        .accessibilityValue("\(Int(value * 100))퍼센트")
        .accessibilityAdjustableAction { seek(min(1, max(0, value + ($0 == .increment ? 0.05 : -0.05)))) }
    }
}

private struct EdgeButton: View {
    let direction: Int
    let model: ReaderModel
    @State private var hovering = false
    var body: some View {
        Button { model.engine?.turn(direction) } label: {
            Image(systemName: direction < 0 ? "chevron.left" : "chevron.right").font(.system(size: 20, weight: .light))
                .foregroundStyle(Color(hex: model.theme.text).opacity(hovering ? 0.65 : 0))
                .frame(width: 40).frame(maxHeight: .infinity).contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.15), value: hovering)
        .accessibilityLabel(direction < 0 ? "이전 쪽" : "다음 쪽")
    }
}

private struct StylePanel: View {
    @Bindable var settings = AppSettings.shared
    let isPDF: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 8) {
                ForEach(ReaderTheme.allCases) { t in
                    Button { settings.theme = t } label: {
                        VStack(spacing: 5) {
                            swatch(t).frame(width: 46, height: 40).clipShape(.rect(cornerRadius: 7))
                                .overlay { RoundedRectangle(cornerRadius: 7).strokeBorder(settings.theme == t ? Color.madder : .primary.opacity(0.18), lineWidth: settings.theme == t ? 2 : 0.5) }
                            Text(t.label).font(.caption).foregroundStyle(settings.theme == t ? .primary : .secondary)
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(settings.theme == t ? .isSelected : [])
                }
            }
            Picker("쪽 배치", selection: $settings.layout) {
                ForEach(PageLayout.allCases) { Label($0.label, systemImage: $0.symbol).tag($0) }
            }
            .pickerStyle(.segmented).labelsHidden()
            if !isPDF {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 3), spacing: 6) {
                    ForEach(ReaderFont.all) { f in
                        Button { settings.fontID = f.id } label: {
                            Text(f.label).font(f.preview).lineLimit(1).minimumScaleFactor(0.7)
                                .frame(maxWidth: .infinity).frame(height: 34)
                                .background(settings.fontID == f.id ? Color.madder.opacity(0.14) : .primary.opacity(0.05), in: .rect(cornerRadius: 7))
                                .overlay { if settings.fontID == f.id { RoundedRectangle(cornerRadius: 7).strokeBorder(Color.madder, lineWidth: 1.5) } }
                                .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(settings.fontID == f.id ? .isSelected : [])
                    }
                }
                Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 10) {
                    slider("글자 크기", $settings.fontSize, 13...32, 1)
                    slider("줄 간격", $settings.lineHeight, 1.3...2.4, 0.1)
                    slider("여백", $settings.margin, 28...130, 6)
                }
                Toggle("양쪽 맞춤", isOn: $settings.justify)
            }
        }
        .padding(18).frame(width: 312).tint(.madder)
    }

    @ViewBuilder private func swatch(_ t: ReaderTheme) -> some View {
        if t == .system {
            HStack(spacing: 0) {
                Color(hex: ReaderTheme.white.background).overlay { Text("가").foregroundStyle(Color(hex: ReaderTheme.white.text)) }
                Color(hex: ReaderTheme.ink.background).overlay { Text("가").foregroundStyle(Color(hex: ReaderTheme.ink.text)) }
            }
            .font(.book(14))
        } else {
            Color(hex: t.background).overlay { Text("가").font(.book(17)).foregroundStyle(Color(hex: t.text)) }
        }
    }

    private func slider(_ label: String, _ value: Binding<Double>, _ range: ClosedRange<Double>, _ step: Double) -> some View {
        GridRow {
            Text(label).gridColumnAlignment(.leading)
            Slider(value: Binding(get: { value.wrappedValue }, set: { value.wrappedValue = ($0 / step).rounded() * step }), in: range).controlSize(.small)
                .accessibilityLabel(label)
        }
    }
}

private struct ReaderPanelView: View {
    @Bindable var model: ReaderModel
    @FocusState private var searching: Bool

    var body: some View {
        VStack(spacing: 0) {
            Text(model.panel.label).font(.headline).frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 18).padding(.top, 14).padding(.bottom, 10)
            Group {
                switch model.panel {
                case .toc: toc
                case .highlights: highlights
                case .words: words
                case .search: search
                }
            }
            .frame(maxHeight: .infinity)
        }
    }

    private var currentTOC: UUID? { model.currentTOC }

    @ViewBuilder private var toc: some View {
        if model.toc.isEmpty { empty("목차가 없는 책이에요", "list.bullet", "아래 막대를 끌어 원하는 곳으로 갈 수 있어요.") } else {
            ScrollViewReader { proxy in
                List(model.toc) { item in
                    Button { model.engine?.go(item) } label: {
                        HStack(alignment: .firstTextBaseline) {
                            Text(item.title).font(item.level == 1 ? .body : .callout).foregroundStyle(item.id == currentTOC ? Color.madder : .primary)
                                .fontWeight(item.id == currentTOC ? .semibold : .regular)
                            Spacer(minLength: 8)
                            if model.book?.format == .pdf { Text("\(item.index + 1)").font(.caption.monospacedDigit()).foregroundStyle(.secondary) }
                        }
                        .padding(.leading, CGFloat(item.level - 1) * 14).padding(.vertical, 3)
                        .frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
                    }
                    .buttonStyle(.plain).id(item.id)
                }
                .scrollContentBackground(.hidden)
                .onAppear { proxy.scrollTo(currentTOC, anchor: .center) }
            }
        }
    }

    @ViewBuilder private var highlights: some View {
        let list = model.store.highlights(in: model.bookID)
        if list.isEmpty { empty("아직 칠한 곳이 없어요", "highlighter", "본문에서 글을 끌어 고른 뒤 색을 눌러 보세요.") } else {
            List(list) { h in
                Button { model.engine?.go(h) } label: { HighlightRow(highlight: h, place: model.place(h.index)) }
                    .buttonStyle(.plain)
                    .contextMenu {
                        Button("문장 복사") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(h.text, forType: .string) }
                        Button("하이라이트 지우기", role: .destructive) { model.remove(h) }
                    }
            }
            .scrollContentBackground(.hidden)
        }
    }

    @ViewBuilder private var words: some View {
        let list = model.store.words.filter { $0.bookID == model.bookID }.reversed().map { $0 }
        if list.isEmpty { empty("담아 둔 단어가 없어요", "character.book.closed", "뜻을 찾은 뒤 책갈피 단추를 누르면 여기에 모여요.") } else {
            List(list) { w in
                VStack(alignment: .leading, spacing: 3) {
                    Text(w.term).font(.book(16, weight: .bold))
                    Text(w.meaning).font(.callout).foregroundStyle(.secondary).lineLimit(3)
                }
                .padding(.vertical, 4)
                .contextMenu { Button("단어장에서 빼기", role: .destructive) { model.store.removeWord(w.id) } }
            }
            .scrollContentBackground(.hidden)
        }
    }

    private var search: some View {
        VStack(spacing: 0) {
            TextField("책에서 찾기", text: $model.query)
                .textFieldStyle(.roundedBorder).focused($searching)
                .onSubmit { Task { await model.runSearch() } }
                .padding(.horizontal, 12).padding(.bottom, 8)
            if model.isSearching { ProgressView().frame(maxHeight: .infinity) }
            else if model.hits.isEmpty {
                if model.searched.isEmpty { Spacer() } else { empty("찾은 곳이 없어요", "magnifyingglass", "‘\(model.searched)’이(가) 이 책에 없어요.") }
            } else {
                Text(model.hits.count >= 300 ? "처음 300곳" : "\(model.hits.count)곳").font(.caption).foregroundStyle(.secondary)
                List(model.hits) { h in
                    Button { model.engine?.go(h, query: model.searched) } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            (Text(h.lead) + Text(h.match).bold().foregroundStyle(Color.madder) + Text(h.after)).font(.callout).lineLimit(3)
                            Text(h.place).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                        .padding(.vertical, 3).frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                }
                .scrollContentBackground(.hidden)
            }
        }
        .onAppear { searching = true }
    }

    private func empty(_ title: String, _ symbol: String, _ text: String) -> some View {
        ContentUnavailableView(title, systemImage: symbol, description: Text(text)).controlSize(.small)
    }
}

struct HighlightRow: View {
    let highlight: Highlight
    let place: String
    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            RoundedRectangle(cornerRadius: 1.5).fill(Color(hex: highlight.color.hex)).frame(width: 3.5)
            VStack(alignment: .leading, spacing: 5) {
                Text(highlight.text).font(.book(14)).lineSpacing(3).lineLimit(6)
                if !highlight.note.isEmpty { Text(highlight.note).font(.callout) }
                if !place.isEmpty { Text(place).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 5).contentShape(.rect)
    }
}

// @Entry 매크로는 Command Line Tools에 들어 있지 않아 풀어 쓴다.
private struct ReaderKey: FocusedValueKey { typealias Value = ReaderModel }
extension FocusedValues {
    var reader: ReaderModel? {
        get { self[ReaderKey.self] }
        set { self[ReaderKey.self] = newValue }
    }
}
