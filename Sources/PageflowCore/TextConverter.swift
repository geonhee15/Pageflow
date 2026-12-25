import Foundation

enum TextConverter {
    static func blocks(from raw: String) -> [Block] {
        let lines = raw.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
            .components(separatedBy: "\n")
        var paragraphs: [String] = []
        if isHardWrapped(lines) {
            var current: [String] = []
            for line in lines {
                let t = line.trimmed
                if t.isEmpty {
                    if !current.isEmpty { paragraphs.append(current.joined(separator: " ")); current = [] }
                } else { current.append(t) }
            }
            if !current.isEmpty { paragraphs.append(current.joined(separator: " ")) }
        } else {
            paragraphs = lines.map(\.trimmed).filter { !$0.isEmpty }
        }
        return paragraphs.map { p in
            if isHeading(p) { return Block(html: HTMLText.escape(p), headingLevel: 2, text: p) }
            if p.wholeMatch(of: /[*\-=·•※~\s]{3,}/) != nil { return Block(html: "<hr>", text: "") }
            return Block(html: "<p>\(HTMLText.escape(p))</p>", text: p)
        }
    }

    /// 일정한 폭에서 줄을 꺾어 둔 텍스트(구텐베르크 문고 등)인지 본다.
    static func isHardWrapped(_ lines: [String]) -> Bool {
        let filled = lines.prefix(3000).map(\.trimmed).filter { !$0.isEmpty }
        guard filled.count > 12, lines.contains(where: { $0.trimmed.isEmpty }) else { return false }
        let lengths = filled.map(\.count).sorted()
        let median = lengths[lengths.count / 2], top = lengths[lengths.count * 98 / 100]
        guard median >= 30, median <= 90, top <= 100 else { return false }
        let near = filled.filter { Double($0.count) > Double(top) * 0.75 }.count
        return Double(near) / Double(filled.count) > 0.45
    }

    static func isHeading(_ p: String) -> Bool {
        guard p.count <= 60 else { return false }
        return p.wholeMatch(of: /제\s*[0-9일이삼사오육칠팔구십백]+\s*[장화부편권막](?:[\s.:\-–—].*)?/) != nil
            || p.wholeMatch(of: /[0-9]{1,4}\s*[장화](?:[\s.:\-–—].*)?/) != nil
            || p.wholeMatch(of: /(?i:chapter|book|part)\s+(?:[0-9]+|[IVXLC]+|[A-Z][a-z]+)\b.*/) != nil
            || p.wholeMatch(of: /(?:프롤로그|에필로그|서문|머리말|맺음말|후기|작가의 말)(?:[\s.:\-–—].*)?/) != nil
            || p.wholeMatch(of: /(?i:prologue|epilogue|preface|introduction)\.?/) != nil
    }
}
