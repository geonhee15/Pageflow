import PageflowCore
import SwiftUI
import UniformTypeIdentifiers

enum LibrarySection: Hashable {
    case all, reading, finished, favorites, shelf(UUID), highlights, words
}

enum LibrarySort: String, CaseIterable, Identifiable {
    case recent, added, title, author
    var id: String { rawValue }
    var label: String {
        switch self {
        case .recent: "최근 읽은 순"
        case .added: "꽂은 순"
        case .title: "제목순"
        case .author: "지은이순"
        }
    }
}

struct LibraryView: View {
    @Bindable private var store = LibraryStore.shared
    @Bindable private var settings = AppSettings.shared
    @State private var section: LibrarySection? = .all
    @State private var search = ""
    @AppStorage("sort") private var sort = LibrarySort.recent
    @State private var draft: Book?
    @State private var editing: Book?
    @State private var deleting: Book?
    @State private var working = 0
    @State private var importing = false
    @State private var targeted = false
    @State private var renaming: Shelf?
    @State private var shelfName = ""
    @State private var addingShelf = false
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        NavigationSplitView {
            sidebar.navigationSplitViewColumnWidth(min: 180, ideal: 210, max: 280)
        } detail: {
            detail
                .navigationTitle(title)
                .toolbar { toolbar }
                .searchable(text: $search, placement: .toolbar, prompt: "제목, 지은이")
        }
        .tint(.madder)
        .frame(minWidth: 760, minHeight: 520)
        .dropDestination(for: URL.self) { urls, _ in Task { await take(urls) }; return true } isTargeted: { targeted = $0 }
        .overlay { if targeted { dropHint } }
        .fileImporter(isPresented: $importing, allowedContentTypes: Self.types, allowsMultipleSelection: true) { r in
            if case .success(let urls) = r { Task { await take(urls) } }
        }
        .sheet(item: $draft) { b in
            BookSheet(draft: b, isNew: true) { done in
                if let done { store.add(done) } else { store.discard(b) }
                draft = nil
            }
            .interactiveDismissDisabled()
        }
        .sheet(item: $editing) { b in
            BookSheet(draft: b, isNew: false) { done in
                if let done { store.update(b.id) { $0.title = done.title; $0.author = done.author; $0.cover = done.cover; $0.shelves = done.shelves } }
                editing = nil
            }
        }
        .alert("‘\(deleting?.title ?? "")’을(를) 서재에서 뺄까요?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } })) {
            Button("휴지통으로 옮기기", role: .destructive) { if let b = deleting { store.remove(b) } }
            Button("취소", role: .cancel) {}
        } message: { Text("서재에 있는 사본이 휴지통으로 가고, 이 책의 하이라이트도 지워져요. 처음 가져온 원본 파일은 그대로예요.") }
        .alert("문제가 생겼어요", isPresented: Binding(get: { store.lastError != nil }, set: { if !$0 { store.lastError = nil } })) {
            Button("확인") {}
        } message: { Text(store.lastError ?? "") }
        .alert(renaming == nil ? "새 책장" : "책장 이름 바꾸기", isPresented: $addingShelf) {
            TextField("이름", text: $shelfName)
            Button(renaming == nil ? "만들기" : "바꾸기") {
                let name = shelfName.trimmingCharacters(in: .whitespaces)
                guard !name.isEmpty else { return }
                if let r = renaming { store.renameShelf(r.id, name) } else { section = .shelf(store.addShelf(name).id) }
            }
            Button("취소", role: .cancel) {}
        }
        .onReceive(NotificationCenter.default.publisher(for: .importBooks)) { note in
            if let urls = note.object as? [URL] { Task { await take(urls) } } else { importing = true }
        }
    }

    static let types: [UTType] = BookFormat.fileExtensions.compactMap { UTType(filenameExtension: $0) }

    private func take(_ urls: [URL]) async {
        let files = urls.filter(\.isFileURL)
        guard !files.isEmpty else { return }
        working += 1
        defer { working -= 1 }
        var failures: [String] = []
        for url in files {
            do {
                let book = try await store.prepare(url)
                // 한 권이면 제목과 표지를 고르게 하고, 여러 권이면 바로 꽂는다.
                if files.count == 1 { draft = book } else { store.add(book) }
            } catch { failures.append("\(url.lastPathComponent): \(error.localizedDescription)") }
        }
        if !failures.isEmpty { store.lastError = failures.joined(separator: "\n") }
    }

    // MARK: 옆 막대

    private var sidebar: some View {
        List(selection: $section) {
            Section("서재") {
                row("모든 책", "books.vertical", .all, store.books.count)
                row("읽는 중", "book", .reading, store.books.filter(\.isReading).count)
                row("다 읽은 책", "checkmark.circle", .finished, store.books.filter { $0.finishedAt != nil }.count)
                row("즐겨찾기", "heart", .favorites, store.books.filter(\.isFavorite).count)
            }
            Section("책장") {
                ForEach(store.shelves) { s in
                    row(s.name, "square.stack.3d.up", .shelf(s.id), store.books.filter { $0.shelves.contains(s.id) }.count)
                        .dropDestination(for: String.self) { ids, _ in
                            ids.compactMap(UUID.init).forEach { id in store.update(id) { $0.shelves.insert(s.id) } }
                            return true
                        }
                        .contextMenu {
                            Button("이름 바꾸기") { renaming = s; shelfName = s.name; addingShelf = true }
                            Button("책장 없애기", role: .destructive) { if section == .shelf(s.id) { section = .all }; store.removeShelf(s.id) }
                        }
                }
                Button { renaming = nil; shelfName = ""; addingShelf = true } label: { Label("새 책장", systemImage: "plus") }
                    .buttonStyle(.plain).foregroundStyle(.secondary)
            }
            Section("기록") {
                row("하이라이트", "highlighter", .highlights, store.highlights.count)
                row("단어장", "character.book.closed", .words, store.words.count)
            }
        }
    }

    private func row(_ title: String, _ symbol: String, _ tag: LibrarySection, _ count: Int) -> some View {
        Label(title, systemImage: symbol).badge(count).tag(tag)
    }

    private var title: String {
        switch section ?? .all {
        case .all: "모든 책"
        case .reading: "읽는 중"
        case .finished: "다 읽은 책"
        case .favorites: "즐겨찾기"
        case .shelf(let id): store.shelves.first { $0.id == id }?.name ?? "책장"
        case .highlights: "하이라이트"
        case .words: "단어장"
        }
    }

    // MARK: 본문

    private var books: [Book] {
        var list = store.books
        switch section ?? .all {
        case .reading: list = list.filter(\.isReading)
        case .finished: list = list.filter { $0.finishedAt != nil }
        case .favorites: list = list.filter(\.isFavorite)
        case .shelf(let id): list = list.filter { $0.shelves.contains(id) }
        default: break
        }
        if !search.isEmpty { list = list.filter { $0.title.localizedCaseInsensitiveContains(search) || $0.author.localizedCaseInsensitiveContains(search) } }
        return switch sort {
        case .recent: list.sorted { ($0.openedAt ?? $0.addedAt) > ($1.openedAt ?? $1.addedAt) }
        case .added: list.sorted { $0.addedAt > $1.addedAt }
        case .title: list.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        case .author: list.sorted { ($0.author, $0.title) < ($1.author, $1.title) }
        }
    }

    @ViewBuilder private var detail: some View {
        switch section ?? .all {
        case .highlights: HighlightsView(search: search)
        case .words: WordsView(search: search)
        default:
            if books.isEmpty { emptyShelf } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 34) {
                        if section == .all, search.isEmpty, let book = store.books.filter({ $0.isReading }).max(by: { $0.openedAt! < $1.openedAt! }) {
                            ContinueReading(book: book) { open(book) }
                        }
                        ShelfRows(books: books, spines: settings.spineView) { cell($0) }
                    }
                    .padding(.vertical, 26)
                }
            }
        }
    }

    private func cell(_ book: Book) -> some View {
        Button { open(book) } label: {
            if settings.spineView { SpineView(book: book) } else { CoverView(book: book) }
        }
        .buttonStyle(LiftStyle())
        .help(book.author.isEmpty ? book.title : "\(book.title) · \(book.author)")
        .draggable(book.id.uuidString)
        .contextMenu {
            Button("펼치기") { open(book) }
            Button(book.isFavorite ? "즐겨찾기에서 빼기" : "즐겨찾기에 넣기") { store.update(book.id) { $0.isFavorite.toggle() } }
            Button(book.finishedAt == nil ? "다 읽음으로 표시" : "다시 읽는 중으로") {
                store.update(book.id) { $0.finishedAt = $0.finishedAt == nil ? .now : nil }
            }
            if !store.shelves.isEmpty {
                Menu("책장") {
                    ForEach(store.shelves) { s in
                        Toggle(s.name, isOn: Binding(get: { book.shelves.contains(s.id) },
                                                     set: { on in store.update(book.id) { if on { $0.shelves.insert(s.id) } else { $0.shelves.remove(s.id) } } }))
                    }
                }
            }
            Divider()
            Button("책 정보…") { editing = book }
            Button("Finder에서 보기") { NSWorkspace.shared.activateFileViewerSelecting([store.original(book)]) }
            Divider()
            Button("서재에서 빼기…", role: .destructive) { deleting = book }
        }
    }

    private func open(_ book: Book) { openWindow(id: "reader", value: book.id) }

    @ViewBuilder private var emptyShelf: some View {
        if !search.isEmpty { ContentUnavailableView.search(text: search) } else {
            ContentUnavailableView {
                Label(section == .all ? "서재가 비어 있어요" : "아직 꽂힌 책이 없어요", systemImage: "books.vertical")
            } description: {
                Text(section == .all ? "PDF, EPUB, Word, 텍스트 파일을 창에 끌어다 놓으면 책이 됩니다." : "책을 옆 막대의 책장으로 끌어다 놓거나, 책을 오른쪽 클릭해 고를 수 있어요.")
            } actions: { if section == .all { Button("파일 고르기") { importing = true }.buttonStyle(.borderedProminent) } }
        }
    }

    private var dropHint: some View {
        RoundedRectangle(cornerRadius: 14).strokeBorder(Color.madder, style: StrokeStyle(lineWidth: 2.5, dash: [9, 7]))
            .background(.ultraThinMaterial.opacity(0.85), in: .rect(cornerRadius: 14))
            .overlay { Text("놓으면 책이 됩니다").font(.book(26, weight: .bold)) }
            .padding(12).allowsHitTesting(false)
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        if section != .highlights, section != .words {
            ToolbarItem {
                Picker("보기", selection: $settings.spineView) {
                    Label("표지", systemImage: "square.grid.2x2").tag(false)
                    Label("책등", systemImage: "books.vertical").tag(true)
                }
                .pickerStyle(.segmented).help("표지로 보기, 책등으로 보기")
            }
            ToolbarItem {
                Menu { Picker("정렬", selection: $sort) { ForEach(LibrarySort.allCases) { Text($0.label).tag($0) } }.pickerStyle(.inline) }
                    label: { Label("정렬", systemImage: "arrow.up.arrow.down") }
            }
        }
        ToolbarItem {
            if working > 0 { ProgressView().controlSize(.small) } else {
                Button { importing = true } label: { Label("책 가져오기", systemImage: "plus") }.help("파일을 책으로 가져오기 (⌘O)")
            }
        }
    }
}

/// 손을 대면 살짝 뽑혀 올라온다.
private struct LiftStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Lift(configuration: configuration) }

    private struct Lift: View {
        let configuration: Configuration
        @State private var hovering = false
        @Environment(\.accessibilityReduceMotion) private var still
        var body: some View {
            configuration.label
                .offset(y: hovering && !still ? -7 : 0)
                .brightness(configuration.isPressed ? -0.06 : 0)
                .animation(.spring(duration: 0.25), value: hovering)
                .onHover { hovering = $0 }
        }
    }
}

private struct ContinueReading: View {
    let book: Book
    let open: () -> Void
    var body: some View {
        HStack(alignment: .center, spacing: 30) {
            Button(action: open) { CoverView(book: book, width: 158) }.buttonStyle(LiftStyle())
            VStack(alignment: .leading, spacing: 0) {
                Text(book.title).font(.book(30, weight: .bold)).lineLimit(2).lineSpacing(3)
                if !book.author.isEmpty { Text(book.author).font(.title3).foregroundStyle(.secondary).padding(.top, 6) }
                Text(status).foregroundStyle(.secondary).padding(.top, 14)
                Button("이어 읽기", action: open).buttonStyle(.borderedProminent).controlSize(.large).padding(.top, 16)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 36)
    }

    private var status: String {
        var parts = ["\(Int(book.position.progress * 100))% 읽음"]
        if let place, !place.isEmpty, place != book.title { parts.insert(place, at: 0) }
        if let d = book.openedAt { parts.append(d.formatted(.relative(presentation: .named).locale(Locale(identifier: "ko_KR")))) }
        return parts.joined(separator: " · ")
    }
    private var place: String? {
        if book.format == .pdf { return "\(book.position.index + 1)쪽" }
        return book.sections.indices.contains(book.position.index) ? book.sections[book.position.index].title : nil
    }
}

/// 폭에 맞춰 책을 줄 세우고 줄마다 선반을 깐다.
private struct ShelfRows<Cell: View>: View {
    let books: [Book]
    let spines: Bool
    @ViewBuilder let cell: (Book) -> Cell
    @State private var width: CGFloat = 800

    private var gap: CGFloat { spines ? 3 : 30 }

    private var rows: [[Book]] {
        let room = width - 72
        var out: [[Book]] = [[]], x: CGFloat = 0
        for b in books {
            let w = spines ? SpineView.width(b) : 132
            if x + w > room, !out[out.count - 1].isEmpty { out.append([]); x = 0 }
            out[out.count - 1].append(b)
            x += w + gap
        }
        return out
    }

    var body: some View {
        VStack(spacing: 38) {
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                VStack(spacing: 0) {
                    HStack(alignment: .bottom, spacing: gap) {
                        ForEach(row) { cell($0) }
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 36)
                    Plank()
                    if !spines {
                        HStack(alignment: .top, spacing: gap) {
                            ForEach(row) { b in
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(b.title).font(.callout.weight(.medium)).lineLimit(1)
                                    Text(caption(b)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                }
                                .frame(width: 132, alignment: .leading)
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 36).padding(.top, 11)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    }

    private func caption(_ b: Book) -> String {
        if b.finishedAt != nil { return "다 읽음" }
        if !b.author.isEmpty { return b.author }
        return b.format.label
    }
}

/// 선반 한 장
private struct Plank: View {
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let dark = scheme == .dark
        VStack(spacing: 0) {
            (dark ? Color(white: 0.32) : Color(white: 0.985)).frame(height: 1)
            (dark ? Color(white: 0.23) : Color(white: 0.90)).frame(height: 8)
            (dark ? Color.black.opacity(0.6) : Color(white: 0.74)).frame(height: 0.7)
        }
        .clipShape(.rect(cornerRadius: 1.5))
        .shadow(color: .black.opacity(dark ? 0.5 : 0.16), radius: 5, y: 5)
        .padding(.horizontal, 20)
    }
}

// MARK: 기록

private struct HighlightsView: View {
    let search: String
    private let store = LibraryStore.shared
    @Environment(\.openWindow) private var openWindow

    private var groups: [(Book, [Highlight])] {
        store.books.compactMap { b in
            let list = store.highlights(in: b.id).filter { search.isEmpty || $0.text.localizedCaseInsensitiveContains(search) || $0.note.localizedCaseInsensitiveContains(search) }
            return list.isEmpty ? nil : (b, list)
        }
    }

    var body: some View {
        if groups.isEmpty {
            if search.isEmpty { ContentUnavailableView("모아 둔 문장이 없어요", systemImage: "highlighter", description: Text("책을 읽다가 글을 끌어 고르고 색을 누르면 여기에 모여요.")) }
            else { ContentUnavailableView.search(text: search) }
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 36) {
                    ForEach(groups, id: \.0.id) { book, list in
                        HStack(alignment: .top, spacing: 24) {
                            Button { openWindow(id: "reader", value: book.id) } label: { CoverView(book: book, width: 84, showsRibbon: false) }.buttonStyle(.plain)
                            VStack(alignment: .leading, spacing: 10) {
                                HStack(alignment: .firstTextBaseline) {
                                    Text(book.title).font(.book(20, weight: .bold))
                                    Spacer()
                                    Button("모두 복사") { copy(book, list) }.buttonStyle(.plain).foregroundStyle(Color.madder)
                                }
                                ForEach(list) { h in
                                    HighlightRow(highlight: h, place: place(h, book))
                                        .contextMenu {
                                            Button("문장 복사") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(h.text, forType: .string) }
                                            Button("하이라이트 지우기", role: .destructive) { store.removeHighlight(h.id) }
                                        }
                                }
                            }
                        }
                    }
                }
                .padding(32).frame(maxWidth: 820, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
        }
    }

    private func place(_ h: Highlight, _ b: Book) -> String {
        b.format == .pdf ? "\(h.index + 1)쪽" : b.sections.indices.contains(h.index) ? b.sections[h.index].title : ""
    }

    private func copy(_ book: Book, _ list: [Highlight]) {
        let body = list.map { h in "> \(h.text)" + (h.note.isEmpty ? "" : "\n\n\(h.note)") }.joined(separator: "\n\n")
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString("# \(book.title)\n\n\(body)\n", forType: .string)
    }
}

private struct WordsView: View {
    let search: String
    private let store = LibraryStore.shared
    @AppStorage("hideMeaning") private var hides = false
    @State private var shown: Set<UUID> = []

    private var words: [SavedWord] {
        store.words.filter { search.isEmpty || $0.term.localizedCaseInsensitiveContains(search) || $0.meaning.localizedCaseInsensitiveContains(search) }
            .sorted { ($0.isLearned ? 1 : 0, $1.createdAt) < ($1.isLearned ? 1 : 0, $0.createdAt) }
    }

    var body: some View {
        if words.isEmpty {
            if search.isEmpty { ContentUnavailableView("담아 둔 단어가 없어요", systemImage: "character.book.closed", description: Text("책에서 뜻을 찾은 뒤 책갈피 단추를 누르면 여기에 모여요.")) }
            else { ContentUnavailableView.search(text: search) }
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Toggle("뜻 가리고 외우기", isOn: $hides).toggleStyle(.switch).controlSize(.small).padding(.bottom, 14)
                        .onChange(of: hides) { shown = [] }
                    ForEach(words) { w in
                        row(w)
                        Divider()
                    }
                }
                .padding(32).frame(maxWidth: 820, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
        }
    }

    private func row(_ w: SavedWord) -> some View {
        let hidden = hides && !shown.contains(w.id)
        return HStack(alignment: .top, spacing: 20) {
            VStack(alignment: .leading, spacing: 3) {
                Text(w.term).font(.book(20, weight: .bold)).textSelection(.enabled)
                if !w.pronunciation.isEmpty { Text("[\(w.pronunciation)]").font(.callout).foregroundStyle(.secondary) }
            }
            .frame(width: 190, alignment: .leading)
            VStack(alignment: .leading, spacing: 6) {
                Text(w.meaning.isEmpty ? "뜻 없이 담은 단어" : w.meaning)
                    .redacted(reason: hidden ? .placeholder : [])
                Text(w.context).font(.book(13)).lineSpacing(3).foregroundStyle(.secondary).lineLimit(3)
                if let b = store.book(w.bookID) { Text(b.title).font(.caption).foregroundStyle(.secondary) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button { store.toggleLearned(w.id) } label: { Image(systemName: w.isLearned ? "checkmark.circle.fill" : "circle").font(.title3) }
                .buttonStyle(.borderless).help(w.isLearned ? "다시 외우기" : "외웠어요").accessibilityLabel(w.isLearned ? "다시 외우기" : "외웠어요")
        }
        .opacity(w.isLearned ? 0.5 : 1)
        .padding(.vertical, 16).contentShape(.rect)
        .onTapGesture { if hides { shown.formSymmetricDifference([w.id]) } }
        .contextMenu { Button("단어장에서 빼기", role: .destructive) { store.removeWord(w.id) } }
    }
}
