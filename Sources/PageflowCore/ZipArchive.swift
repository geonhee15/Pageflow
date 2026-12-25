import Compression
import Foundation

/// EPUB과 DOCX를 열기 위한 작은 ZIP 리더. 외부 의존성을 두지 않으려고 직접 읽는다.
public struct ZipArchive {
    public enum Failure: LocalizedError {
        case notAnArchive, unsupported, corrupted(String)
        public var errorDescription: String? {
            switch self {
            case .notAnArchive: "압축 구조를 읽을 수 없는 파일이에요."
            case .unsupported: "지원하지 않는 방식으로 압축된 파일이에요."
            case .corrupted(let name): "파일 일부가 손상되었어요. (\(name))"
            }
        }
    }

    struct Entry { let method: UInt16; let compressed: Int; let size: Int; let offset: Int }

    private let data: Data
    private var entries: [String: Entry] = [:]
    /// 한 항목이 풀렸을 때 허용하는 최대 크기 (압축 폭탄 방지)
    private static let maxEntrySize = 512 * 1024 * 1024

    public var names: [String] { Array(entries.keys) }

    public init(url: URL) throws { try self.init(data: Data(contentsOf: url, options: .mappedIfSafe)) }

    public init(data: Data) throws {
        self.data = data.startIndex == 0 ? data : Data(data)
        let count = self.data.count
        guard count >= 22 else { throw Failure.notAnArchive }
        var eocd = -1
        var i = count - 22
        let floor = max(0, count - 22 - 65_535)
        while i >= floor {
            if u32(i) == 0x0605_4b50 { eocd = i; break }
            i -= 1
        }
        guard eocd >= 0 else { throw Failure.notAnArchive }
        let total = Int(u16(eocd + 10))
        var p = Int(u32(eocd + 16))
        for _ in 0..<total {
            guard p + 46 <= count, u32(p) == 0x0201_4b50 else { break }
            let nameLen = Int(u16(p + 28)), extra = Int(u16(p + 30)), comment = Int(u16(p + 32))
            guard p + 46 + nameLen <= count else { break }
            let raw = self.data.subdata(in: (p + 46)..<(p + 46 + nameLen))
            let name = String(data: raw, encoding: .utf8) ?? String(decoding: raw, as: UTF8.self)
            entries[name] = Entry(method: u16(p + 10), compressed: Int(u32(p + 20)),
                                  size: Int(u32(p + 24)), offset: Int(u32(p + 42)))
            p += 46 + nameLen + extra + comment
        }
        guard !entries.isEmpty else { throw Failure.notAnArchive }
    }

    public func contains(_ name: String) -> Bool { entries[name] != nil }

    public func read(_ name: String) throws -> Data? {
        guard let e = entries[name] else { return nil }
        guard e.offset + 30 <= data.count, u32(e.offset) == 0x0403_4b50 else { throw Failure.corrupted(name) }
        let start = e.offset + 30 + Int(u16(e.offset + 26)) + Int(u16(e.offset + 28))
        guard start + e.compressed <= data.count, e.size <= Self.maxEntrySize else { throw Failure.corrupted(name) }
        let body = data.subdata(in: start..<(start + e.compressed))
        switch e.method {
        case 0: return body
        case 8:
            guard e.size > 0 else { return Data() }
            var out = Data(count: e.size)
            let written = out.withUnsafeMutableBytes { dst in
                body.withUnsafeBytes { src in
                    compression_decode_buffer(
                        dst.bindMemory(to: UInt8.self).baseAddress!, e.size,
                        src.bindMemory(to: UInt8.self).baseAddress!, body.count, nil, COMPRESSION_ZLIB)
                }
            }
            guard written == e.size else { throw Failure.corrupted(name) }
            return out
        default: throw Failure.unsupported
        }
    }

    /// 폴더 밖으로 나가는 경로("../")는 건너뛰고 전체를 푼다.
    public func extractAll(to folder: URL) throws {
        let fm = FileManager.default
        for name in entries.keys where !name.hasSuffix("/") {
            guard let target = folder.contained(name) else { continue }
            guard let bytes = try read(name) else { continue }
            try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try bytes.write(to: target)
        }
    }

    private func u16(_ i: Int) -> UInt16 { UInt16(data[i]) | UInt16(data[i + 1]) << 8 }
    private func u32(_ i: Int) -> UInt32 { UInt32(u16(i)) | UInt32(u16(i + 2)) << 16 }
}

extension URL {
    /// 이 폴더 안의 상대 경로만 받아들인다. 심볼릭 링크를 풀면 같은 폴더도 다른 경로로 보일 수 있어 이름만 검사한다.
    public func contained(_ relative: String) -> URL? {
        let parts = relative.split(separator: "/")
        guard !relative.hasPrefix("/"), !parts.isEmpty, !parts.contains("..") else { return nil }
        return appendingPathComponent(parts.joined(separator: "/"))
    }
}
