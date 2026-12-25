import Foundation

public enum HTMLText {
    public static func escape(_ s: String) -> String {
        var out = ""
        out.reserveCapacity(s.utf8.count)
        for ch in s.unicodeScalars {
            switch ch {
            case "&": out += "&amp;"
            case "<": out += "&lt;"
            case ">": out += "&gt;"
            case "\"": out += "&quot;"
            default:
                // XML/HTML에서 쓸 수 없는 제어 문자는 버린다.
                if ch.value < 32 && ch != "\n" && ch != "\t" { continue }
                out.unicodeScalars.append(ch)
            }
        }
        return out
    }

    private static let named: [String: String] = [
        "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": "\u{a0}", "mdash": "—", "ndash": "–",
        "hellip": "…", "lsquo": "‘", "rsquo": "’", "ldquo": "“", "rdquo": "”", "middot": "·", "copy": "©",
        "eacute": "é", "egrave": "è", "agrave": "à", "ccedil": "ç", "ouml": "ö", "uuml": "ü", "auml": "ä",
        "shy": "\u{ad}", "times": "×", "deg": "°", "laquo": "«", "raquo": "»", "bull": "•", "ensp": " ", "emsp": " ",
    ]

    public static func decodeEntities(_ s: String) -> String {
        guard s.contains("&") else { return s }
        var out = ""
        var rest = Substring(s)
        while let amp = rest.firstIndex(of: "&") {
            out += rest[..<amp]
            let tail = rest[rest.index(after: amp)...]
            guard let semi = tail.prefix(12).firstIndex(of: ";") else { out += "&"; rest = tail; continue }
            let name = String(tail[..<semi])
            var decoded = named[name]
            if name.hasPrefix("#x") || name.hasPrefix("#X") {
                decoded = UInt32(name.dropFirst(2), radix: 16).flatMap(Unicode.Scalar.init).map { String(Character($0)) }
            } else if name.hasPrefix("#") {
                decoded = UInt32(name.dropFirst()).flatMap(Unicode.Scalar.init).map { String(Character($0)) }
            }
            out += decoded ?? "&\(name);"
            rest = tail[tail.index(after: semi)...]
        }
        return out + rest
    }

    /// 태그를 걷어낸 본문 글자
    public static func plain(_ html: String) -> String {
        var s = html
        for tag in ["script", "style", "head"] {
            s = s.replacingOccurrences(of: "<\(tag)\\b[^>]*>[\\s\\S]*?</\(tag)>", with: "",
                                       options: [.regularExpression, .caseInsensitive])
        }
        s = s.replacingOccurrences(of: "<!--[\\s\\S]*?-->", with: "", options: .regularExpression)
        s = s.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        return decodeEntities(s)
    }

    /// 여러 인코딩을 차례로 시도한다. 오래된 한글 텍스트 파일은 대부분 CP949다.
    public static func decode(_ data: Data) -> String {
        if data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF]) {
            if let s = String(data: data, encoding: .utf16) { return s }
        }
        var body = data
        if data.starts(with: [0xEF, 0xBB, 0xBF]) { body = data.dropFirst(3) }
        if let s = String(data: body, encoding: .utf8) { return s }
        let cp949 = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(
            CFStringEncoding(CFStringEncodings.dosKorean.rawValue)))
        if let s = String(data: body, encoding: cp949) { return s }
        var guess: NSString?
        if NSString.stringEncoding(for: body, encodingOptions: nil, convertedString: &guess, usedLossyConversion: nil) != 0,
           let guess { return guess as String }
        return String(decoding: body, as: UTF8.self)
    }

    static func firstMatch(_ pattern: String, in s: String, group: Int = 1) -> String? {
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
              let m = re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)),
              m.numberOfRanges > group, let r = Range(m.range(at: group), in: s) else { return nil }
        return String(s[r])
    }

    static func matches(_ pattern: String, in s: String) -> [[String]] {
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return [] }
        return re.matches(in: s, range: NSRange(s.startIndex..., in: s)).map { m in
            (0..<m.numberOfRanges).map { i in Range(m.range(at: i), in: s).map { String(s[$0]) } ?? "" }
        }
    }
}

/// 저장된 섹션 파일을 리더가 띄울 수 있는 한 장의 HTML로 만든다.
public enum SectionPage {
    private static let voidTags: Set<String> = ["area", "base", "br", "col", "embed", "hr", "img", "input", "link", "meta",
                                                "param", "source", "track", "wbr"]

    public static func compose(source: String, styles: String) -> String {
        let html = expandSelfClosing(source)
        let head = HTMLText.firstMatch("<head\\b[^>]*>([\\s\\S]*?)</head>", in: html) ?? ""
        let body = HTMLText.firstMatch("<body\\b[^>]*>([\\s\\S]*)</body>", in: html) ?? html
        let bodyClass = HTMLText.firstMatch("<body\\b[^>]*\\bclass=[\"']([^\"']*)[\"']", in: html) ?? ""

        // 책에 들어 있는 스타일은 'book' 레이어에 가둔다. 레이어 밖에 있는 독자 설정이 언제나 이긴다.
        var bookCSS = ""
        for link in HTMLText.matches("<link\\b[^>]*>", in: head).map({ $0[0] })
        where link.range(of: "stylesheet", options: .caseInsensitive) != nil {
            if let href = HTMLText.firstMatch("href=[\"']([^\"']+)[\"']", in: link), !href.contains(":") {
                bookCSS += "@import url(\"\(href.replacingOccurrences(of: "\"", with: ""))\") layer(book);\n"
            }
        }
        for style in HTMLText.matches("<style\\b[^>]*>([\\s\\S]*?)</style>", in: head) {
            bookCSS += "</style><style>@layer book {\n\(style[1])\n}\n"
        }
        return """
        <!DOCTYPE html>
        <html><head><meta charset="utf-8">
        <style>@layer base, book;
        \(bookCSS)</style>
        <style id="pf-style">\(styles)</style>
        </head><body><main id="pf" class="\(HTMLText.escape(bodyClass))">\(body)</main></body></html>
        """
    }

    /// XHTML의 <a id="x"/> 같은 표기는 HTML로 읽으면 닫히지 않으므로 풀어 쓴다.
    static func expandSelfClosing(_ s: String) -> String {
        guard let re = try? NSRegularExpression(pattern: "<([A-Za-z][A-Za-z0-9:]*)((?:\\s+[^<>]*?)?)\\s*/>") else { return s }
        let ns = s as NSString
        var out = ""
        var last = 0
        re.enumerateMatches(in: s, range: NSRange(location: 0, length: ns.length)) { m, _, _ in
            guard let m else { return }
            let tag = ns.substring(with: m.range(at: 1))
            guard !voidTags.contains(tag.lowercased()) else { return }
            out += ns.substring(with: NSRange(location: last, length: m.range.location - last))
            out += "<\(tag)\(ns.substring(with: m.range(at: 2)))></\(tag)>"
            last = m.range.location + m.range.length
        }
        return out + ns.substring(from: last)
    }
}
