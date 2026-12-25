import AVFoundation
import PageflowCore
import SwiftUI
import Translation
import _Translation_SwiftUI

/// 고른 말 곁에 뜨는 사전 카드
struct LookupCard: View {
    let model: ReaderModel
    let selection: TextSelection
    var startsCollapsed = false

    @State private var term = ""
    @State private var result: LookupResult?
    @State private var source = 0
    @State private var showsAll = false
    @State private var explanation: Explanation?
    @State private var explaining = false
    @State private var problem: String?
    @State private var note = ""
    @State private var showsNote = false
    @State private var translating = false
    @State private var expanded = false
    @State private var height: CGFloat = 60
    @FocusState private var noteFocused: Bool

    private static let voice = AVSpeechSynthesizer()

    private var isPhrase: Bool { selection.text.count > 60 || selection.text.split(separator: " ").count > 6 }
    private var highlight: Highlight? { model.existing(selection) }
    private var sources: [String] {
        var seen: [String] = []
        for e in result?.entries ?? [] where !seen.contains(e.source) { seen.append(e.source) }
        return seen
    }
    private var entries: [DictionaryEntry] {
        guard let all = result?.entries, sources.indices.contains(source) else { return [] }
        return all.filter { $0.source == sources[source] }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            tools.padding(.horizontal, 14).padding(.vertical, 10)
            if showsNote { noteField }
            if expanded {
                Divider()
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) { heading; definitions; contextual }
                        .padding(16)
                        .frame(width: 372, alignment: .leading)
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
                }
                .frame(height: min(max(height, 60), 400))
                .scrollBounceBehavior(.basedOnSize)
            }
        }
        .frame(width: 372)
        .tint(.madder)
        .translationPresentation(isPresented: $translating, text: selection.text)
        .onAppear {
            expanded = !startsCollapsed
            note = highlight?.note ?? ""
            showsNote = !note.isEmpty
            if term.isEmpty { look(selection.text) }
        }
        .onDisappear { Self.voice.stopSpeaking(at: .immediate) }
    }

    // MARK: 도구 줄

    private var tools: some View {
        HStack(spacing: 7) {
            ForEach(HighlightColor.allCases, id: \.self) { c in
                Button { model.paint(selection, c) } label: {
                    Circle().fill(Color(hex: c.hex)).frame(width: 19, height: 19)
                        .overlay { Circle().strokeBorder(.primary.opacity(0.18), lineWidth: 0.5) }
                        .overlay { if highlight?.color == c { Image(systemName: "checkmark").font(.system(size: 9, weight: .bold)).foregroundStyle(.black.opacity(0.7)) } }
                        .contentShape(.circle)
                }
                .buttonStyle(.plain)
                .help(highlight?.color == c ? "하이라이트 지우기" : "\(c.label)색으로 칠하기")
                .accessibilityLabel("\(c.label) 하이라이트")
            }
            Spacer()
            tool("메모", "square.and.pencil") {
                if highlight == nil { model.paint(selection, .ochre) }
                showsNote.toggle(); noteFocused = showsNote
            }
            tool("번역", "translate") { translating = true }
            tool("복사", "doc.on.doc") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(selection.text, forType: .string)
                model.dismissPopover()
            }
            if !expanded { tool("뜻 보기", "character.book.closed") { expanded = true } }
        }
    }

    private func tool(_ label: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol).frame(width: 24, height: 22).contentShape(.rect) }
            .buttonStyle(.borderless).help(label).accessibilityLabel(label)
    }

    private var noteField: some View {
        TextField("메모를 남겨 보세요", text: $note, axis: .vertical)
            .textFieldStyle(.plain).lineLimit(1...5).focused($noteFocused)
            .padding(.horizontal, 10).padding(.vertical, 7)
            .background(.primary.opacity(0.05), in: .rect(cornerRadius: 7))
            .padding(.horizontal, 14).padding(.bottom, 11)
            .onChange(of: note) { if let h = highlight { model.store.updateHighlight(h.id) { $0.note = note } } }
    }

    // MARK: 뜻

    @ViewBuilder private var heading: some View {
        if isPhrase, term == selection.text {
            Text(selection.text).font(.book(15)).lineSpacing(4).lineLimit(5)
        } else {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(entries.first?.headword ?? term).font(.book(24, weight: .bold)).textSelection(.enabled)
                    if let p = entries.first?.pronunciation, !p.isEmpty { Text("[\(p)]").font(.callout).foregroundStyle(.secondary) }
                }
                Spacer(minLength: 4)
                Button { speak(term) } label: { Image(systemName: "speaker.wave.2") }.help("발음 듣기").accessibilityLabel("발음 듣기")
                Button(action: toggleWord) { Image(systemName: isSaved ? "bookmark.fill" : "bookmark") }
                    .help(isSaved ? "단어장에서 빼기" : "단어장에 담기").accessibilityLabel(isSaved ? "단어장에서 빼기" : "단어장에 담기")
            }
            .buttonStyle(.borderless)
        }
    }

    @ViewBuilder private var definitions: some View {
        if sources.count > 1 {
            let picker = Picker("사전", selection: $source) { ForEach(sources.indices, id: \.self) { Text(sources[$0]).tag($0) } }.labelsHidden()
            if sources.count <= 4 { picker.pickerStyle(.segmented).fixedSize() } else { picker.pickerStyle(.menu).fixedSize() }
        }
        if !entries.isEmpty {
            let groups = entries.flatMap(\.groups)
            ForEach(Array((showsAll ? groups : Array(groups.prefix(2))).enumerated()), id: \.offset) { _, g in GroupView(group: g, limit: showsAll ? 99 : 3) }
            if !showsAll, groups.count > 2 || groups.prefix(2).contains(where: { $0.senses.count > 3 }) {
                Button("뜻 모두 보기") { showsAll = true }.buttonStyle(.plain).foregroundStyle(Color.madder)
            }
        } else if result != nil {
            if chips.count > 1 {
                VStack(alignment: .leading, spacing: 8) {
                    Text(isPhrase ? "낱말로 살펴보기" : "통째로 실린 뜻은 없어요. 낱말로 살펴보세요.").font(.callout).foregroundStyle(.secondary)
                    FlowLayout(spacing: 6) {
                        ForEach(chips, id: \.self) { w in Button(w) { look(w) }.buttonStyle(.bordered).controlSize(.small).buttonBorderShape(.capsule) }
                    }
                }
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    Text("이 맥의 사전에서 찾지 못했어요.").foregroundStyle(.secondary)
                    Button("위키낱말사전에서 찾기") { openWiktionary() }.buttonStyle(.plain).foregroundStyle(Color.madder)
                }
            }
        }
        if term != selection.text, isPhrase || chips.count > 1 {
            Button { look(selection.text) } label: { Label("처음으로", systemImage: "arrow.uturn.backward") }.buttonStyle(.plain).foregroundStyle(Color.madder)
        }
    }

    @ViewBuilder private var contextual: some View {
        if model.settings.provider == .off { EmptyView() }
        else if let blocked = Explainer.problem(model.settings.provider) {
            Text("문맥 풀이는 \(blocked)").font(.caption).foregroundStyle(.secondary)
        } else {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(isPhrase ? "문장 풀이" : "이 문장에서는").font(.subheadline.weight(.semibold))
                    Spacer()
                    if explaining { ProgressView().controlSize(.small) }
                }
                if let e = explanation {
                    Text(e.meaning).fixedSize(horizontal: false, vertical: true)
                    if !e.nuance.isEmpty { Text(e.nuance).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
                    ForEach(Array(e.examples.enumerated()), id: \.offset) { _, x in ExampleView(text: x.sentence, translation: x.translation.isEmpty ? nil : x.translation) }
                } else {
                    if !isPhrase { Text(quoted).font(.book(13)).lineSpacing(3).foregroundStyle(.secondary).lineLimit(4) }
                    if let problem {
                        Text(problem).font(.callout).foregroundStyle(.secondary)
                    } else if !explaining {
                        Button("문맥 풀이 보기", action: explain).controlSize(.small)
                    }
                }
            }
            .padding(12)
            .background(.primary.opacity(0.045), in: .rect(cornerRadius: 9))
        }
    }

    private var quoted: AttributedString {
        var a = AttributedString(selection.context)
        if let r = a.range(of: selection.text) { a[r].foregroundColor = .madder }
        return a
    }

    private var chips: [String] {
        var seen: Set<String> = []
        return selection.text.split { !$0.isLetter && $0 != "'" && $0 != "’" && $0 != "-" }.map(String.init)
            .filter { ($0.isMostlyLatin ? $0.count > 3 : $0.count > 1) && seen.insert($0.lowercased()).inserted }.prefix(14).map { $0 }
    }

    // MARK: 동작

    private func look(_ word: String) {
        term = word; result = nil; source = 0; showsAll = false; explanation = nil; problem = nil
        Task {
            let found = await Task.detached(priority: .userInitiated) { DictionaryService.lookup(word) }.value
            guard term == word else { return }
            result = found
            // 영어 낱말은 우리말 뜻이 있는 사전을 먼저 보여 준다.
            if word.isMostlyLatin, let i = sources.firstIndex(of: "영한·한영") { source = i }
        }
    }

    private func explain() {
        explaining = true; problem = nil
        let word = term, s = model.settings
        Task {
            do {
                let e = try await Explainer.explain(word, context: selection.context, provider: s.provider, model: s.ollamaModel)
                if term == word { explanation = e }
            } catch { if term == word { problem = error.localizedDescription } }
            explaining = false
        }
    }

    private var key: String { entries.first?.headword ?? term }
    private var isSaved: Bool { model.store.word(key) != nil }
    private func toggleWord() {
        if let w = model.store.word(key) { model.store.removeWord(w.id); return }
        let meaning = explanation?.meaning ?? entries.first?.summary ?? ""
        model.store.add(SavedWord(term: key, pronunciation: entries.first?.pronunciation ?? "", meaning: meaning, context: selection.context, bookID: model.bookID))
    }

    private func speak(_ text: String) {
        Self.voice.stopSpeaking(at: .immediate)
        let u = AVSpeechUtterance(string: text)
        u.voice = AVSpeechSynthesisVoice(language: text.isMostlyLatin ? "en-US" : "ko-KR")
        u.rate = 0.45
        Self.voice.speak(u)
    }

    private func openWiktionary() {
        var c = URLComponents(string: "https://ko.wiktionary.org/w/index.php")!
        c.queryItems = [.init(name: "search", value: term)]
        if let url = c.url { NSWorkspace.shared.open(url) }
    }
}

private struct GroupView: View {
    let group: DictionaryEntry.Group
    let limit: Int
    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            if !group.partOfSpeech.isEmpty { Text(group.partOfSpeech).font(.callout.weight(.semibold)).foregroundStyle(Color.madder) }
            ForEach(Array(group.senses.prefix(limit).enumerated()), id: \.offset) { i, s in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    if group.senses.count > 1 { Text("\(i + 1)").font(.callout.monospacedDigit()).foregroundStyle(.secondary) }
                    VStack(alignment: .leading, spacing: 6) {
                        Text(s.definition).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                        ForEach(Array(s.examples.prefix(limit > 3 ? 8 : 2).enumerated()), id: \.offset) { _, x in ExampleView(text: x.text, translation: x.translation) }
                    }
                }
            }
        }
    }
}

private struct ExampleView: View {
    let text: String
    let translation: String?
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(text).font(.book(13)).lineSpacing(2)
            if let translation { Text(translation).font(.callout).foregroundStyle(.secondary) }
        }
        .textSelection(.enabled)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.leading, 10)
        .overlay(alignment: .leading) { Capsule().fill(.primary.opacity(0.16)).frame(width: 1.5) }
    }
}

/// 줄이 차면 다음 줄로 넘기는 배치
struct FlowLayout: Layout {
    var spacing: CGFloat = 6
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize { arrange(proposal.width ?? 320, subviews).0 }
    func placeSubviews(in b: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (v, p) in zip(subviews, arrange(b.width, subviews).1) { v.place(at: CGPoint(x: b.minX + p.x, y: b.minY + p.y), proposal: .unspecified) }
    }
    private func arrange(_ width: CGFloat, _ subviews: Subviews) -> (CGSize, [CGPoint]) {
        var x: CGFloat = 0, y: CGFloat = 0, row: CGFloat = 0, widest: CGFloat = 0, out: [CGPoint] = []
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x > 0, x + s.width > width { x = 0; y += row + spacing; row = 0 }
            out.append(CGPoint(x: x, y: y))
            x += s.width + spacing; row = max(row, s.height); widest = max(widest, x - spacing)
        }
        return (CGSize(width: widest, height: y + row), out)
    }
}
