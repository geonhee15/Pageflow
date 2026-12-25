import Foundation
import Testing
@testable import PageflowCore

/// 임시 폴더에 파일을 만들어 변환해 본다.
private func scratch(_ files: [String: String]) throws -> URL {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("pf-" + UUID().uuidString)
    for (name, text) in files {
        let url = dir.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: url, atomically: true, encoding: .utf8)
    }
    return dir
}

private func zip(_ dir: URL, as name: String) throws -> URL {
    let out = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + name)
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
    p.currentDirectoryURL = dir
    p.arguments = ["-q", "-r", out.path, "."]
    try p.run(); p.waitUntilExit()
    return out
}

@Suite struct ConverterTests {
    @Test func markdownBecomesChapters() throws {
        let md = """
        # 큰 제목

        ## 첫째 장
        **굵게**와 *기울임*, `a < b` 그리고 [링크](https://example.com), [위험](javascript:alert(1)).

        - 하나
          - 안쪽
        - 둘

        | 이름 | 값 |
        |---|---|
        | a | 1 |

        ## 둘째 장
        > 인용문

        ```
        let x = "<tag>"
        ```
        """
        let dir = try scratch(["a.md": md])
        let out = dir.appendingPathComponent("content")
        let r = try DocumentImporter.convert(dir.appendingPathComponent("a.md"), format: .markdown, into: out, shortestSection: 0)
        #expect(r.title == "큰 제목")
        #expect(r.sections.count == 2)
        #expect(r.toc.map(\.title) == ["큰 제목", "첫째 장", "둘째 장"])
        let first = try String(contentsOf: out.appendingPathComponent(r.sections[0].path), encoding: .utf8)
        #expect(first.contains("<strong>굵게</strong>와 <em>기울임</em>"))
        #expect(first.contains("<code>a &lt; b</code>"))
        #expect(first.contains("<ul><li>하나<ul><li>안쪽</li></ul></li><li>둘</li></ul>"))
        #expect(first.contains("<td>1</td>"))
        #expect(!first.contains("javascript:"))
        let second = try String(contentsOf: out.appendingPathComponent(r.sections[1].path), encoding: .utf8)
        #expect(second.contains("<blockquote><p>인용문</p></blockquote>"))
        #expect(second.contains("&lt;tag&gt;"))
    }

    @Test func shortChaptersShareASection() throws {
        let dir = try scratch(["a.md": "## 하나\n가\n\n## 둘\n나\n\n## 셋\n\(String(repeating: "글", count: 2000))\n\n## 넷\n다"])
        let r = try DocumentImporter.convert(dir.appendingPathComponent("a.md"), format: .markdown, into: dir.appendingPathComponent("c"))
        #expect(r.sections.map(\.title) == ["하나", "넷"])
        #expect(r.toc.map(\.index) == [0, 0, 0, 1])
    }

    @Test func koreanTextInCP949() throws {
        let cp949 = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.dosKorean.rawValue)))
        let text = "제1장 시작\n그는 문을 열었다.\n제2장 똠방각하\n비가 왔다."
        let dir = try scratch([:])
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".txt")
        try text.data(using: cp949)!.write(to: url)
        let r = try DocumentImporter.convert(url, format: .text, into: dir.appendingPathComponent("c"), shortestSection: 0)
        #expect(r.sections.map(\.title) == ["제1장 시작", "제2장 똠방각하"])
    }

    @Test func docxKeepsStructure() throws {
        let ns = "xmlns:w=\"http://schemas.openxmlformats.org/wordprocessingml/2006/main\""
        let dir = try scratch([
            "word/document.xml": """
            <?xml version="1.0" encoding="UTF-8"?><w:document \(ns)><w:body>
            <w:p><w:pPr><w:pStyle w:val="H1"/></w:pPr><w:r><w:t>One</w:t></w:r></w:p>
            <w:p><w:r><w:rPr><w:b/></w:rPr><w:t xml:space="preserve">bold </w:t></w:r><w:r><w:rPr><w:b w:val="0"/></w:rPr><w:t>plain</w:t></w:r><w:r><w:footnoteReference w:id="2"/></w:r></w:p>
            <w:p><w:pPr><w:numPr><w:ilvl w:val="0"/><w:numId w:val="1"/></w:numPr></w:pPr><w:r><w:t>first</w:t></w:r></w:p>
            <w:p><w:pPr><w:numPr><w:ilvl w:val="1"/><w:numId w:val="1"/></w:numPr></w:pPr><w:r><w:t>inner</w:t></w:r></w:p>
            <w:tbl><w:tr><w:tc><w:p><w:r><w:t>cell</w:t></w:r></w:p></w:tc></w:tr></w:tbl>
            <w:p><w:pPr><w:pStyle w:val="H1"/></w:pPr><w:r><w:t>Two</w:t></w:r></w:p>
            <w:p><w:r><w:t>end</w:t></w:r></w:p></w:body></w:document>
            """,
            "word/styles.xml": "<w:styles \(ns)><w:style w:styleId=\"H1\"><w:name w:val=\"heading 1\"/></w:style></w:styles>",
            "word/numbering.xml": "<w:numbering \(ns)><w:abstractNum w:abstractNumId=\"0\"><w:lvl w:ilvl=\"0\"><w:numFmt w:val=\"decimal\"/></w:lvl><w:lvl w:ilvl=\"1\"><w:numFmt w:val=\"bullet\"/></w:lvl></w:abstractNum><w:num w:numId=\"1\"><w:abstractNumId w:val=\"0\"/></w:num></w:numbering>",
            "word/footnotes.xml": "<w:footnotes \(ns)><w:footnote w:id=\"2\"><w:p><w:r><w:t>각주 내용</w:t></w:r></w:p></w:footnote></w:footnotes>",
        ])
        let out = dir.appendingPathComponent("content")
        let r = try DocumentImporter.convert(zip(dir, as: ".docx"), format: .docx, into: out, shortestSection: 0)
        #expect(r.sections.map(\.title) == ["One", "Two"])
        let html = try String(contentsOf: out.appendingPathComponent("s0000.html"), encoding: .utf8)
        #expect(html.contains("<strong>bold </strong>plain<sup>1</sup>"))
        #expect(html.contains("<ol><li>first<ul><li>inner</li></ul></li></ol>"))
        #expect(html.contains("<td><p>cell</p></td>"))
        let last = try String(contentsOf: out.appendingPathComponent("s0001.html"), encoding: .utf8)
        #expect(last.contains("각주 내용"))
    }

    @Test func rtfTableStaysTogether() throws {
        let rtf = #"{\rtf1\ansi before\par\trowd\cellx2000\cellx4000\intbl A\cell B\cell\row\trowd\cellx2000\cellx4000\intbl C\cell D\cell\row\pard after\par}"#
        let dir = try scratch(["t.rtf": rtf])
        let out = dir.appendingPathComponent("content")
        let r = try DocumentImporter.convert(dir.appendingPathComponent("t.rtf"), format: .rtf, into: out, name: "표")
        #expect(r.sections.map(\.title) == ["표"])
        let html = try String(contentsOf: out.appendingPathComponent(r.sections[0].path), encoding: .utf8)
        #expect(html.contains("<table><tr><td>A</td><td>B</td></tr><tr><td>C</td><td>D</td></tr></table>"))
    }

    @Test func epubReadsSpineAndToc() throws {
        let dir = try scratch([
            "META-INF/container.xml": "<container xmlns=\"urn:oasis:names:tc:opendocument:xmlns:container\"><rootfiles><rootfile full-path=\"OEBPS/book.opf\"/></rootfiles></container>",
            "OEBPS/book.opf": """
            <package xmlns="http://www.idpf.org/2007/opf"><metadata xmlns:dc="http://purl.org/dc/elements/1.1/"><dc:title>책</dc:title><dc:creator>지은이</dc:creator></metadata>
            <manifest><item id="a" href="text/a%20b.xhtml" media-type="application/xhtml+xml"/><item id="b" href="text/b.xhtml" media-type="application/xhtml+xml"/>
            <item id="n" href="nav.xhtml" media-type="application/xhtml+xml" properties="nav"/></manifest>
            <spine><itemref idref="a"/><itemref idref="b"/></spine></package>
            """,
            "OEBPS/nav.xhtml": "<html xmlns=\"http://www.w3.org/1999/xhtml\" xmlns:epub=\"http://www.idpf.org/2007/ops\"><body><nav epub:type=\"toc\"><ol><li><a href=\"text/a%20b.xhtml\">하나</a><ol><li><a href=\"text/b.xhtml#x\">둘</a></li></ol></li></ol></nav></body></html>",
            "OEBPS/text/a b.xhtml": "<html><head><link rel=\"stylesheet\" href=\"../s.css\"/></head><body class=\"c\"><p><a id=\"q\"/>안녕</p></body></html>",
            "OEBPS/text/b.xhtml": "<html><body><p id=\"x\">세계</p></body></html>",
        ])
        let out = dir.appendingPathComponent("content")
        let r = try DocumentImporter.convert(zip(dir, as: ".epub"), format: .epub, into: out)
        #expect(r.title == "책" && r.author == "지은이")
        #expect(r.sections.map(\.path) == ["OEBPS/text/a b.xhtml", "OEBPS/text/b.xhtml"])
        #expect(r.toc.map(\.title) == ["하나", "둘"] && r.toc[1].anchor == "x" && r.toc[1].level == 2)
        let page = SectionPage.compose(source: try String(contentsOf: out.appendingPathComponent(r.sections[0].path), encoding: .utf8), styles: "")
        #expect(page.contains("@import url(\"../s.css\") layer(book)"))
        #expect(page.contains("<a id=\"q\"></a>안녕"))
    }

    /// /tmp처럼 심볼릭 링크를 거치는 폴더에서도 풀려야 한다.
    @Test func zipExtractsThroughSymlink() throws {
        let src = try scratch(["a/b.txt": "hi"])
        let out = URL(fileURLWithPath: "/private/tmp/pf-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: out) }
        try ZipArchive(url: zip(src, as: ".zip")).extractAll(to: out)
        #expect(FileManager.default.fileExists(atPath: out.appendingPathComponent("a/b.txt").path))
    }

    @Test func zipRefusesToEscapeFolder() throws {
        // 이름이 "../evil"인 항목 하나짜리 ZIP
        func le(_ v: Int, _ n: Int) -> [UInt8] { (0..<n).map { UInt8((v >> ($0 * 8)) & 255) } }
        let name = Array("../evil.txt".utf8), body = Array("x".utf8)
        let local = le(0x04034b50, 4) + le(20, 2) + le(0, 20 - 6 + 2) + [] + le(0, 0)
        var file = Array(local.prefix(18)) + le(body.count, 4) + le(body.count, 4) + le(name.count, 2) + le(0, 2) + name + body
        let cdStart = file.count
        file += le(0x02014b50, 4) + le(0, 16) + le(body.count, 4) + le(body.count, 4) + le(name.count, 2) + le(0, 16) + name
        let size = file.count - cdStart
        file += le(0x06054b50, 4) + le(0, 4) + le(1, 2) + le(1, 2) + le(size, 4) + le(cdStart, 4) + le(0, 2)
        let archive = try ZipArchive(data: Data(file))
        #expect(try archive.read("../evil.txt") == Data("x".utf8))
        let dir = try scratch(["in/keep.txt": ""])
        try archive.extractAll(to: dir.appendingPathComponent("in"))
        #expect(!FileManager.default.fileExists(atPath: dir.appendingPathComponent("evil.txt").path))
    }
}

@Suite struct DictionaryTests {
    @Test(arguments: [("흔들렸다", "흔들리다"), ("우연히도", "우연히"), ("사랑했다", "사랑하다"), ("읽었던", "읽다"), ("도서관에서", "도서관"),
                      ("아름다운", "아름답다"), ("갔다", "가다"), ("마셨다", "마시다"), ("펼쳐지는", "펼쳐지다"), ("큰", "크다"), ("배웠다", "배우다")])
    func koreanBaseForms(_ word: String, _ base: String) {
        #expect(Lemmatizer.candidates(for: word).contains(base), "\(Lemmatizer.candidates(for: word))")
    }

    @Test(arguments: [("ran", "run"), ("books", "book"), ("went", "go")])
    func englishLemma(_ word: String, _ base: String) { #expect(Lemmatizer.lemma(word) == base) }

    @Test func parsesKoreanDictionaryMarkup() {
        let html = """
        <html xmlns:d="http://www.apple.com/DTDs/DictionaryService-1.0.rng"><body><d:entry d:title="우연"><span class="hg"><span class="hw">우연 </span><span class="v">偶然</span></span><span class="se1"><span class="posg"><span class="pos">명사</span></span><span class="se3"><span class="sn">① </span><span class="msDict t_first"><span class="df">뜻하지 않게 일어난 일. </span><span class="eg"><span class="ex"><span class="rf"> ∼</span>의 일치 </span></span></span></span></span></d:entry></body></html>
        """
        let e = DictionaryService.parse(html, source: "국어")
        #expect(e?.headword == "우연 (偶然)")
        #expect(e?.groups.first?.partOfSpeech == "명사")
        #expect(e?.groups.first?.senses.first?.definition == "뜻하지 않게 일어난 일")
        #expect(e?.groups.first?.senses.first?.examples.first?.text == "우연의 일치")
    }
}

@Suite struct MarblingTests {
    @Test func sameSeedSamePaper() {
        let a = MarbleBath.make(pattern: .bouquet, palette: .madder, seed: 7), b = MarbleBath.make(pattern: .bouquet, palette: .madder, seed: 7)
        for i in 0..<200 { let x = Double(i) / 200; #expect(a.ink(atX: x, x * 1.3) == b.ink(atX: x, x * 1.3)) }
    }
}
