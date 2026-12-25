import AppKit
import PageflowCore
import PDFKit
import SwiftUI

/// 책, 책장, 하이라이트, 단어를 한곳에서 다룬다. 모두 Application Support/Pageflow 안에 저장된다.
@MainActor @Observable
final class LibraryStore {
    static let shared = LibraryStore()

    private(set) var books: [Book] = []
    private(set) var shelves: [Shelf] = []
    private(set) var highlights: [Highlight] = []
    private(set) var words: [SavedWord] = []
    var lastError: String?

    @ObservationIgnored let root: URL
    @ObservationIgnored private var saveTask: Task<Void, Never>?

    private struct Snapshot: Codable {
        var books: [Book], shelves: [Shelf], highlights: [Highlight], words: [SavedWord]
    }

    private init() {
        if let home = ProcessInfo.processInfo.environment["PAGEFLOW_HOME"] {
            root = URL(fileURLWithPath: home)
        } else {
            root = URL.applicationSupportDirectory.appendingPathComponent("Pageflow")
        }
        try? FileManager.default.createDirectory(at: root.appendingPathComponent("Books"), withIntermediateDirectories: true)
        load()
    }

    // MARK: 저장

    private var file: URL { root.appendingPathComponent("library.json") }

    private func load() {
        guard let data = try? Data(contentsOf: file) else {
            Task { await addWelcomeBook() }
            return
        }
        do {
            let s = try JSONDecoder().decode(Snapshot.self, from: data)
            books = s.books; shelves = s.shelves; highlights = s.highlights; words = s.words
        } catch {
            // 읽지 못한 파일을 새 내용으로 덮어쓰지 않도록 옆으로 옮겨 둔다.
            let backup = root.appendingPathComponent("library-\(Int(Date.now.timeIntervalSince1970)).broken.json")
            try? FileManager.default.moveItem(at: file, to: backup)
            lastError = "서재 정보를 읽지 못했어요. 기존 파일은 \(backup.lastPathComponent)로 남겨 두었어요."
        }
    }

    private func save() {
        saveTask?.cancel()
        saveTask = Task {
            try? await Task.sleep(for: .milliseconds(400))
            if !Task.isCancelled { flush() }
        }
    }

    func flush() {
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            try encoder.encode(Snapshot(books: books, shelves: shelves, highlights: highlights, words: words)).write(to: file, options: .atomic)
        } catch { lastError = "서재를 저장하지 못했어요. \(error.localizedDescription)" }
    }

    // MARK: 파일 위치

    nonisolated static func folder(_ id: UUID, in root: URL) -> URL { root.appendingPathComponent("Books/\(id.uuidString)") }
    func folder(_ id: UUID) -> URL { Self.folder(id, in: root) }
    func original(_ book: Book) -> URL { folder(book.id).appendingPathComponent(book.fileName) }
    func content(_ id: UUID) -> URL { folder(id).appendingPathComponent("content") }
    func coverFile(_ id: UUID) -> URL { folder(id).appendingPathComponent("cover.img") }

    // MARK: 가져오기

    /// 파일을 서재 폴더로 복사하고 읽을 수 있게 바꾼다. 아직 서재에 꽂지는 않는다.
    func prepare(_ url: URL) async throws -> Book {
        guard let format = BookFormat(fileExtension: url.pathExtension) else { throw DocumentImporter.Failure.unsupported(url.pathExtension) }
        let id = UUID(), dir = folder(id)
        return try await Task.detached(priority: .userInitiated) {
            do {
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                let fm = FileManager.default
                try fm.createDirectory(at: dir, withIntermediateDirectories: true)
                let copy = dir.appendingPathComponent("original." + url.pathExtension.lowercased())
                try fm.copyItem(at: url, to: copy)
                let name = url.deletingPathExtension().lastPathComponent.precomposedStringWithCanonicalMapping
                var book = Book(id: id, title: name, author: "", format: format, fileName: copy.lastPathComponent, cover: CoverStyle(title: name))
                let coverFile = dir.appendingPathComponent("cover.img")

                if format == .pdf {
                    guard let pdf = PDFDocument(url: copy), pdf.pageCount > 0 else { throw DocumentImporter.Failure.unreadable }
                    if pdf.isLocked { throw DocumentImporter.Failure.protected }
                    book.pageCount = pdf.pageCount
                    let info = pdf.documentAttributes
                    if let t = (info?[PDFDocumentAttribute.titleAttribute] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                       t.count > 2, !t.lowercased().hasPrefix("microsoft word"), !t.lowercased().hasPrefix("untitled") { book.title = t }
                    book.author = (info?[PDFDocumentAttribute.authorAttribute] as? String) ?? ""
                    if let page = pdf.page(at: 0) {
                        if let png = Self.thumbnail(page) { try png.write(to: coverFile) }
                        // 글이 거의 없는 첫 쪽은 진짜 표지일 가능성이 높다.
                        if (page.string ?? "").filter({ !$0.isWhitespace }).count < 220 { book.cover.kind = .image }
                    }
                } else {
                    let r = try DocumentImporter.convert(copy, format: format, into: dir.appendingPathComponent("content"),
                                                        name: url.deletingPathExtension().lastPathComponent)
                    if let t = r.title { book.title = t }
                    book.author = r.author ?? ""
                    book.sections = r.sections; book.toc = r.toc
                    if let data = r.coverImage, NSImage(data: data) != nil {
                        try data.write(to: coverFile); book.cover.kind = .image
                    }
                }
                let kind = book.cover.kind
                book.cover = CoverStyle(title: book.title)
                book.cover.kind = kind
                return book
            } catch {
                try? FileManager.default.removeItem(at: dir)
                throw error
            }
        }.value
    }

    nonisolated static func thumbnail(_ page: PDFPage) -> Data? {
        let box = page.bounds(for: .cropBox)
        guard box.width > 0, box.height > 0 else { return nil }
        let image = page.thumbnail(of: CGSize(width: 600, height: 600 * box.height / box.width), for: .cropBox)
        guard let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) else { return nil }
        return rep.representation(using: .png, properties: [:])
    }

    func add(_ book: Book) { books.append(book); save() }

    /// 꽂지 않기로 한 책의 임시 폴더를 지운다.
    func discard(_ book: Book) {
        guard !books.contains(where: { $0.id == book.id }) else { return }
        try? FileManager.default.removeItem(at: folder(book.id))
    }

    private func addWelcomeBook() async {
        guard let url = Bundle.main.url(forResource: "Welcome", withExtension: "md"), var book = try? await prepare(url) else { return }
        book.author = "Pageflow"
        book.cover = CoverStyle(seed: 11, pattern: .bouquet, palette: .prussian)
        add(book)
    }

    // MARK: 책

    func book(_ id: UUID?) -> Book? { id.flatMap { id in books.first { $0.id == id } } }

    func update(_ id: UUID, _ change: (inout Book) -> Void) {
        guard let i = books.firstIndex(where: { $0.id == id }) else { return }
        var b = books[i]
        change(&b)
        if b != books[i] { books[i] = b; save() }
    }

    /// 책 폴더는 휴지통으로 보내 되돌릴 수 있게 한다.
    func remove(_ book: Book) {
        do {
            try FileManager.default.trashItem(at: folder(book.id), resultingItemURL: nil)
        } catch CocoaError.fileNoSuchFile {
        } catch { lastError = "책을 휴지통으로 옮기지 못했어요. \(error.localizedDescription)"; return }
        books.removeAll { $0.id == book.id }
        highlights.removeAll { $0.bookID == book.id }
        save()
    }

    func move(_ id: UUID, to position: ReadingPosition) {
        update(id) {
            $0.position = position
            if position.progress >= 0.995, $0.finishedAt == nil { $0.finishedAt = .now }
        }
    }

    // MARK: 책장

    @discardableResult
    func addShelf(_ name: String) -> Shelf {
        let s = Shelf(name: name)
        shelves.append(s); save()
        return s
    }
    func renameShelf(_ id: UUID, _ name: String) {
        guard let i = shelves.firstIndex(where: { $0.id == id }) else { return }
        shelves[i].name = name; save()
    }
    func removeShelf(_ id: UUID) {
        shelves.removeAll { $0.id == id }
        for i in books.indices { books[i].shelves.remove(id) }
        save()
    }

    // MARK: 하이라이트와 단어

    func highlights(in id: UUID) -> [Highlight] {
        highlights.filter { $0.bookID == id }.sorted { ($0.index, $0.start, $1.rects.first?.y ?? 0) < ($1.index, $1.start, $0.rects.first?.y ?? 0) }
    }
    func add(_ h: Highlight) { highlights.append(h); save() }
    func updateHighlight(_ id: UUID, _ change: (inout Highlight) -> Void) {
        guard let i = highlights.firstIndex(where: { $0.id == id }) else { return }
        change(&highlights[i]); save()
    }
    func removeHighlight(_ id: UUID) { highlights.removeAll { $0.id == id }; save() }

    func add(_ w: SavedWord) { words.append(w); save() }
    func word(_ term: String) -> SavedWord? { words.first { $0.term == term } }
    func removeWord(_ id: UUID) { words.removeAll { $0.id == id }; save() }
    func toggleLearned(_ id: UUID) {
        guard let i = words.firstIndex(where: { $0.id == id }) else { return }
        words[i].isLearned.toggle(); save()
    }
}
