import CoreServices
import Foundation
import NaturalLanguage

// macOS 사전 앱이 쓰는 함수들. 공개 헤더에는 DCSCopyTextDefinition만 있어서 실행 중에 찾아 쓰고,
// 찾지 못하면 공개 함수로 물러난다.
private enum DCS {
    typealias Active = @convention(c) () -> Unmanaged<CFArray>?
    typealias Available = @convention(c) () -> Unmanaged<CFSet>?
    typealias Name = @convention(c) (DCSDictionary) -> Unmanaged<CFString>?
    typealias Records = @convention(c) (DCSDictionary, CFString, Int, Int) -> Unmanaged<CFArray>?
    typealias CopyData = @convention(c) (CFTypeRef, Int) -> Unmanaged<CFString>?
    typealias Headword = @convention(c) (CFTypeRef) -> Unmanaged<CFString>?

    static func symbol<T>(_ name: String, as type: T.Type) -> T? {
        guard let p = dlsym(UnsafeMutableRawPointer(bitPattern: -2), name) else { return nil }
        return unsafeBitCast(p, to: type)
    }
    static let active = symbol("DCSGetActiveDictionaries", as: Active.self)
    static let available = symbol("DCSCopyAvailableDictionaries", as: Available.self)
    static let name = symbol("DCSDictionaryGetName", as: Name.self)
    static let identifier = symbol("DCSDictionaryGetIdentifier", as: Name.self)
    static let records = symbol("DCSCopyRecordsForSearchString", as: Records.self)
    static let data = symbol("DCSRecordCopyData", as: CopyData.self)
    static let headword = symbol("DCSRecordGetHeadword", as: Headword.self)
}

public struct DictionaryEntry: Identifiable, Hashable, Sendable {
    public struct Example: Hashable, Sendable {
        public var text: String
        public var translation: String?
    }
    public struct Sense: Hashable, Sendable {
        public var definition: String
        public var examples: [Example] = []
    }
    public struct Group: Hashable, Sendable {
        public var partOfSpeech: String
        public var senses: [Sense] = []
    }
    public var id = UUID()
    public var headword: String
    public var pronunciation: String
    public var source: String
    public var groups: [Group]

    public var summary: String {
        groups.flatMap(\.senses).prefix(2).map(\.definition).joined(separator: " / ")
    }
}

public struct LookupResult: Sendable {
    public var query: String
    public var entries: [DictionaryEntry]
}

public enum DictionaryService {
    /// 시스템 사전에서 뜻, 예문, 발음을 찾는다. 네트워크를 쓰지 않는다.
    public static func lookup(_ raw: String) -> LookupResult {
        let query = Lemmatizer.clean(raw)
        guard !query.isEmpty, query.count <= 60 else { return LookupResult(query: query, entries: []) }
        for candidate in Lemmatizer.candidates(for: query) {
            let entries = records(for: candidate)
            if !entries.isEmpty { return LookupResult(query: query, entries: entries) }
        }
        return LookupResult(query: query, entries: [])
    }

    private static func records(for term: String) -> [DictionaryEntry] {
        guard let active = DCS.active, let find = DCS.records, let copy = DCS.data, let head = DCS.headword,
              let list = active()?.takeUnretainedValue() as? [AnyObject], !list.isEmpty else { return fallback(term) }
        var dictionaries = list.map { unsafeBitCast($0, to: DCSDictionary.self) }
        let ids = Set(dictionaries.compactMap(identifier))
        // 영영 사전을 켜 두지 않았어도 맥에 내려받아져 있으면 함께 본다.
        if term.isMostlyLatin, let all = DCS.available?()?.takeRetainedValue() as? Set<NSObject> {
            let extra = all.map { unsafeBitCast($0, to: DCSDictionary.self) }
                .filter { ["com.apple.dictionary.NOAD", "com.apple.dictionary.ODE"].contains(identifier($0) ?? "") && !ids.contains(identifier($0) ?? "") }
            dictionaries += extra.prefix(1)
        }
        var out: [DictionaryEntry] = []
        for d in dictionaries {
            let id = identifier(d) ?? ""
            if id.contains("AppleDictionary") || id.contains("Wikipedia") || id.contains("TTY") { continue }
            let source = (DCS.name?(d)?.takeUnretainedValue() as String?) ?? "사전"
            guard let found = find(d, term as CFString, 0, 6)?.takeRetainedValue() as? [AnyObject] else { continue }
            for r in found.prefix(6) {
                guard let title = head(r)?.takeUnretainedValue() as String?, Lemmatizer.sameWord(title, term),
                      let html = copy(r, 0)?.takeRetainedValue() as String?,
                      let entry = parse(html, source: shortName(source, id: id)) else { continue }
                out.append(entry)
            }
        }
        return out
    }

    private static func identifier(_ d: DCSDictionary) -> String? { DCS.identifier?(d)?.takeUnretainedValue() as String? }

    private static func shortName(_ s: String, id: String) -> String {
        let known = ["com.apple.dictionary.ko.NewAce": "국어", "com.apple.dictionary.ko-en.NewAce": "영한·한영",
                     "com.apple.dictionary.NOAD": "영영", "com.apple.dictionary.ODE": "영영",
                     "com.apple.dictionary.OAWT": "유의어", "com.apple.dictionary.OTE": "유의어"]
        return known[id] ?? s.components(separatedBy: " / ").first?.trimmed ?? s
    }

    private static func fallback(_ term: String) -> [DictionaryEntry] {
        let ns = term as NSString
        guard let text = DCSCopyTextDefinition(nil, ns, CFRange(location: 0, length: ns.length))?.takeRetainedValue() as String? else { return [] }
        return [DictionaryEntry(headword: term, pronunciation: "", source: "macOS 사전",
                                groups: [.init(partOfSpeech: "", senses: [.init(definition: text)])])]
    }

    // MARK: 사전 HTML 해석

    /// 사전마다 태그 이름이 조금씩 다르지만 역할을 나타내는 class는 몇 가지로 모인다.
    static func parse(_ html: String, source: String) -> DictionaryEntry? {
        guard let doc = try? XMLDocument(xmlString: html, options: [.nodePreserveWhitespace]),
              let entry = doc.rootElement()?.descendants("entry").first else { return nil }
        let head = entry.first(class: "hw")
        let hom = head?.first(class: "ty_hom")?.stringValue ?? ""
        var word = (head?.stringValue ?? entry.attr("title") ?? "").replacingOccurrences(of: hom, with: "").trimmed
        // 표제어에 찍힌 음절 구분점은 읽을 때 거슬린다.
        if word.isMostlyLatin { word = word.replacingOccurrences(of: "·", with: "") }
        else { word = word.replacingOccurrences(of: "-", with: "") }
        if let hanja = entry.first(class: "v")?.stringValue ?? entry.first(class: "hv")?.stringValue, hanja.contains(where: \.isHanja) {
            word += " (\(hanja.trimmed))"
        }
        let pron = entry.first(class: "ph")?.stringValue?.trimmed ?? ""

        var groups: [DictionaryEntry.Group] = []
        func walk(_ e: XMLElement) {
            let cls = e.classes
            if cls.contains("drvsec") || cls.contains("subEntryBlock") || cls.contains("t_phrases") { return }
            if cls.contains("ps") || cls.contains("pos") {
                let label = e.text.trimmed
                if groups.last?.senses.isEmpty == true { groups[groups.count - 1].partOfSpeech = label }
                else { groups.append(.init(partOfSpeech: label)) }
                return
            }
            func ensure() { if groups.isEmpty { groups.append(.init(partOfSpeech: "")) } }
            if cls.contains("trgg") || cls.contains("msDict") || (cls.contains("semb") && e.first(class: "trgg") == nil) {
                let text = definition(of: e)
                if !text.isEmpty { ensure(); groups[groups.count - 1].senses.append(.init(definition: text)) }
                for x in e.all(class: "eg") + e.all(class: "exg") { addExample(x) }
                // 그 안에 다시 나뉜 뜻이 있으면 이어서 본다.
                e.elements.filter { $0.classes.contains("semb") }.forEach(walk)
                return
            }
            if cls.contains("exg") { addExample(e); return }
            e.elements.forEach(walk)
        }
        func addExample(_ e: XMLElement) {
            guard !groups.isEmpty, !groups[groups.count - 1].senses.isEmpty else { return }
            let ex = (e.first(class: "ex")?.text ?? e.text).cleanedExample(word: word.components(separatedBy: " (").first ?? word)
            guard !ex.isEmpty else { return }
            let tr = e.first(class: "trans")?.text.trimmed.trimmingCharacters(in: CharacterSet(charactersIn: ". ")).nonEmpty
            let g = groups.count - 1, s = groups[g].senses.count - 1
            groups[g].senses[s].examples.append(.init(text: ex, translation: tr))
        }
        walk(entry)
        groups.removeAll { $0.senses.isEmpty }
        guard !groups.isEmpty else { return nil }
        return DictionaryEntry(headword: word, pronunciation: pron, source: source, groups: groups)
    }

    private static func definition(of e: XMLElement) -> String {
        var out = ""
        func walk(_ n: XMLNode) {
            if let el = n as? XMLElement {
                let c = el.classes
                if c.contains("eg") || c.contains("exg") || c.contains("sn") || c.contains("semb") || c.contains("ps") || c.contains("pos") { return }
                (el.children ?? []).forEach(walk)
            } else if n.kind == .text { out += n.stringValue ?? "" }
        }
        walk(e)
        return out.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: " .;|:").union(.whitespacesAndNewlines))
    }
}

public enum Lemmatizer {
    static func clean(_ s: String) -> String {
        let junk = CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters).union(CharacterSet(charactersIn: "“”‘’…·~<>"))
        return s.replacingOccurrences(of: "\u{ad}", with: "")
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: junk)
    }

    static func sameWord(_ headword: String, _ term: String) -> Bool {
        func key(_ s: String) -> String {
            (s.components(separatedBy: " (").first ?? s).lowercased().filter { $0.isLetter || $0.isNumber }
        }
        return key(headword) == key(term)
    }

    /// 고른 그대로 → 소문자 → 기본형 순으로 찾아볼 후보
    static func candidates(for query: String) -> [String] {
        var out = [query]
        func add(_ s: String) { if !s.isEmpty, !out.contains(s) { out.append(s) } }
        add(query.lowercased())
        if query.isMostlyLatin {
            let words = query.lowercased().split(separator: " ").map(String.init)
            let lemmas = words.map(lemma)
            add(lemmas.joined(separator: " "))
            if words.count > 1 { add(([lemma(words[0])] + words.dropFirst()).joined(separator: " ")) }
        } else if query.contains(where: \.isHangul) {
            korean(query).forEach(add)
        }
        return out
    }

    static func lemma(_ word: String) -> String {
        // 태거는 문맥이 있어야 원형을 내놓으므로 짧은 문장에 넣어 본다.
        for frame in ["They \(word) it.", "The \(word) is here.", word] {
            let tagger = NLTagger(tagSchemes: [.lemma])
            tagger.string = frame
            tagger.setLanguage(.english, range: frame.startIndex..<frame.endIndex)
            guard let r = frame.range(of: word) else { continue }
            if let l = tagger.tag(at: r.lowerBound, unit: .word, scheme: .lemma).0?.rawValue, l != word, !l.isEmpty { return l }
        }
        return word
    }

    private static let particles = ["에서부터", "으로부터", "에게서", "이라는", "이라고", "으로서", "으로써", "에서는", "에서도", "까지도", "이라도",
                                    "처럼", "보다", "부터", "까지", "마다", "조차", "마저", "에게", "에서", "으로", "이나", "이란", "라는", "라고", "에는", "에도",
                                    "이다", "이고", "이며", "과는", "와는", "만은", "만이", "들이", "들은", "들을", "들의", "적인", "적으로",
                                    "은", "는", "이", "가", "을", "를", "의", "에", "로", "와", "과", "도", "만", "들", "랑", "나", "야", "여", "인", "적"]
    private static let endings = ["하였다", "했습니다", "합니다", "습니다", "었습니다", "았습니다", "었지만", "았지만", "었던", "았던", "었는데", "았는데", "었다", "았다", "였다",
                                  "는데", "은데", "지만", "면서", "으며", "으면", "으니", "도록", "거나", "려고", "는지", "네요", "어요", "아요", "세요", "지는", "지도", "지를", "어서", "아서", "어도", "아도", "어야", "아야",
                                  "는다", "고", "며", "면", "니", "는", "은", "을", "던", "게", "지", "자", "어", "아", "기", "음", "다"]

    /// 조사와 어미를 걷어내며 사전에 실릴 법한 꼴을 만든다.
    static func korean(_ word: String) -> [String] {
        var out: [String] = []
        func add(_ s: String) { if !s.isEmpty, !out.contains(s) { out.append(s) } }
        for p in particles where word.hasSuffix(p) && word.count > p.count { add(String(word.dropLast(p.count))) }
        for e in endings where word.hasSuffix(e) && word.count > e.count { stemForms(String(word.dropLast(e.count))).forEach(add) }
        stemForms(word).forEach(add)
        return out
    }

    /// 어간 후보에 '다'를 붙인다. 받침으로 녹아든 어미(-ㄴ, -ㄹ, -ㅆ, -ㅂ)와 줄어든 모음도 풀어 본다.
    private static func stemForms(_ stem: String) -> [String] {
        var out = [stem + "다"]
        guard let last = stem.unicodeScalars.last, (0xAC00...0xD7A3).contains(last.value) else { return out }
        let code = Int(last.value) - 0xAC00
        let final = code % 28, vowel = code / 28 % 21, initial = code / 588
        let front = String(stem.dropLast())
        func syllable(_ i: Int, _ v: Int, _ f: Int = 0) -> String { String(Unicode.Scalar(UInt32(0xAC00 + (i * 21 + v) * 28 + f))!) }
        let contracted: [Int: [Int]] = [6: [20], 9: [8], 14: [13], 10: [11], 1: [0], 4: [18], 0: [18]] // ㅕ→ㅣ ㅘ→ㅗ ㅝ→ㅜ ㅙ→ㅚ ㅐ→ㅏ ㅓ→ㅡ ㅏ→ㅡ
        func expand(_ v: Int) {
            if v == 1, initial == 18 { out.append(front + "하다"); if !front.isEmpty { out.append(front) } }
            out.append(front + syllable(initial, v) + "다")
            for o in contracted[v] ?? [] { out.append(front + syllable(initial, o) + "다") }
        }
        if [4, 8, 17, 20, 16].contains(final) || final == 0 { expand(vowel) }
        // ㅂ 불규칙: 아름다운, 아름다워 → 아름답다
        if initial == 11, vowel == 13 || vowel == 14, let prev = front.unicodeScalars.last, (0xAC00...0xD7A3).contains(prev.value),
           (Int(prev.value) - 0xAC00) % 28 == 0 {
            out.append(String(front.dropLast()) + String(Unicode.Scalar(prev.value + 17)!) + "다")
        }
        if [4, 8].contains(final) { out.append(front + syllable(initial, vowel, 8) + "다") }
        return out
    }
}

extension Character {
    var isHangul: Bool { unicodeScalars.contains { (0xAC00...0xD7A3).contains($0.value) } }
    var isHanja: Bool { unicodeScalars.contains { (0x4E00...0x9FFF).contains($0.value) || (0xF900...0xFAFF).contains($0.value) } }
}

extension String {
    public var isMostlyLatin: Bool {
        let letters = filter(\.isLetter)
        return !letters.isEmpty && letters.allSatisfy { $0.unicodeScalars.allSatisfy { $0.value < 0x250 } }
    }
    fileprivate func cleanedExample(word: String) -> String {
        replacingOccurrences(of: "∼", with: word).replacingOccurrences(of: "~", with: word)
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: " |▸:"))
    }
}

private extension XMLElement {
    var classes: [String] { attr("class")?.split(separator: " ").map(String.init) ?? [] }
    var text: String { stringValue ?? "" }
    func all(class name: String) -> [XMLElement] {
        elements.flatMap { ($0.classes.contains(name) ? [$0] : []) + $0.all(class: name) }
    }
    func first(class name: String) -> XMLElement? { all(class: name).first }
}
