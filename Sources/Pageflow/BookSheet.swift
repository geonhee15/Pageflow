import PageflowCore
import PDFKit
import SwiftUI
import UniformTypeIdentifiers

/// 파일을 책으로 만드는 자리. 이미 꽂은 책을 고칠 때도 쓴다.
struct BookSheet: View {
    @State var draft: Book
    let isNew: Bool
    let onDone: (Book?) -> Void

    @State private var hasImage = false
    @State private var picking = false
    @State private var newShelf = ""
    @State private var imageVersion = 0
    private let store = LibraryStore.shared

    var body: some View {
        HStack(spacing: 0) {
            VStack {
                CoverView(book: draft, width: 196, showsRibbon: false).id(imageVersion)
                    .animation(.easeOut(duration: 0.2), value: draft.cover)
            }
            .frame(width: 276).frame(maxHeight: .infinity)
            .background(.primary.opacity(0.045))
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(isNew ? "책으로 만들기" : "책 정보").font(.title2.weight(.semibold))
                    Text(facts).font(.callout).foregroundStyle(.secondary)
                }
                VStack(spacing: 8) {
                    TextField("제목", text: $draft.title)
                    TextField("지은이", text: $draft.author)
                }
                .textFieldStyle(.roundedBorder).controlSize(.large)
                cover
                shelves
                Spacer(minLength: 0)
                HStack {
                    Spacer()
                    Button("취소", role: .cancel) { onDone(nil) }.keyboardShortcut(.cancelAction)
                    Button(isNew ? "서재에 꽂기" : "저장") {
                        addShelf()
                        draft.title = draft.title.trimmingCharacters(in: .whitespacesAndNewlines)
                        onDone(draft)
                    }
                    .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                    .disabled(draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                .controlSize(.large)
            }
            .padding(24).frame(width: 400)
        }
        .frame(height: 500)
        .tint(.madder)
        .onAppear { hasImage = FileManager.default.fileExists(atPath: store.coverFile(draft.id).path) }
        .fileImporter(isPresented: $picking, allowedContentTypes: [.image]) { r in if case .success(let url) = r { useImage(url) } }
    }

    private var facts: String {
        draft.format == .pdf ? "PDF · \(draft.pageCount)쪽" : "\(draft.format.label) · 약 \(draft.totalLength.formatted())자"
    }

    private var cover: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Picker("표지", selection: $draft.cover.kind) {
                    Text("마블지").tag(CoverStyle.Kind.marbled)
                    Text(draft.format == .pdf ? "첫 쪽·그림" : "그림").tag(CoverStyle.Kind.image)
                }
                .pickerStyle(.segmented).labelsHidden().disabled(!hasImage)
                Button("그림 고르기") { picking = true }
            }
            if draft.cover.kind == .marbled {
                HStack(spacing: 8) {
                    ForEach(MarblePalette.allCases, id: \.self) { p in
                        Button { draft.cover.palette = p } label: {
                            HStack(spacing: 0) { ForEach([0, 1, 3], id: \.self) { Color(hex: p.inks[$0]) } }
                                .frame(width: 32, height: 22).clipShape(.rect(cornerRadius: 5))
                                .padding(2.5)
                                .overlay { RoundedRectangle(cornerRadius: 7).strokeBorder(draft.cover.palette == p ? Color.madder : .clear, lineWidth: 2) }
                        }
                        .buttonStyle(.plain).help(p.label).accessibilityLabel(p.label)
                    }
                    Spacer()
                }
                HStack {
                    Picker("무늬", selection: $draft.cover.pattern) { ForEach(MarblePattern.allCases, id: \.self) { Text($0.label).tag($0) } }.fixedSize()
                    Spacer()
                    Button { draft.cover.seed = .random(in: 1 ... .max) } label: { Label("새로 뜨기", systemImage: "drop") }
                        .help("잉크를 다시 떨어뜨려 새 무늬를 만들어요")
                }
            }
        }
    }

    private var shelves: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("책장").font(.headline)
            FlowLayout(spacing: 6) {
                ForEach(store.shelves) { s in
                    Toggle(s.name, isOn: Binding(get: { draft.shelves.contains(s.id) },
                                                 set: { if $0 { draft.shelves.insert(s.id) } else { draft.shelves.remove(s.id) } }))
                        .toggleStyle(.button).buttonBorderShape(.capsule)
                }
                TextField("새 책장", text: $newShelf).textFieldStyle(.roundedBorder).frame(width: 110)
                    .onSubmit(addShelf)
            }
        }
    }

    private func addShelf() {
        let name = newShelf.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return }
        draft.shelves.insert(store.addShelf(name).id)
        newShelf = ""
    }

    private func useImage(_ url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url), NSImage(data: data) != nil, (try? data.write(to: store.coverFile(draft.id))) != nil else {
            store.lastError = "그림을 읽지 못했어요."; return
        }
        hasImage = true; draft.cover.kind = .image; imageVersion += 1
    }
}
