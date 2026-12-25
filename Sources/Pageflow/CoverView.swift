import PageflowCore
import SwiftUI

/// 마블지는 한 번만 그려 메모리에 둔다.
@MainActor
enum MarbleCache {
    private struct Key: Hashable { let seed: UInt64, pattern: MarblePattern, palette: MarblePalette }
    private static var images: [Key: CGImage] = [:]
    private static var tasks: [Key: Task<CGImage, Never>] = [:]

    static func cached(_ s: CoverStyle) -> CGImage? { images[Key(seed: s.seed, pattern: s.pattern, palette: s.palette)] }

    static func image(_ s: CoverStyle) async -> CGImage {
        let key = Key(seed: s.seed, pattern: s.pattern, palette: s.palette)
        if let done = images[key] { return done }
        if let running = tasks[key] { return await running.value }
        let task = Task.detached(priority: .utility) {
            MarbleBath.make(pattern: key.pattern, palette: key.palette, seed: key.seed).render(width: 480, height: 720)
        }
        tasks[key] = task
        let image = await task.value
        images[key] = image; tasks[key] = nil
        return image
    }
}

struct MarbleImage: View {
    let style: CoverStyle
    @State private var image: CGImage?
    var body: some View {
        ZStack {
            Color(hex: style.palette.cloth)
            if let image = image ?? MarbleCache.cached(style) {
                Image(decorative: image, scale: 2).resizable().aspectRatio(contentMode: .fill)
            }
        }
        .task(id: style) { image = MarbleCache.cached(style); image = await MarbleCache.image(style) }
    }
}

@MainActor
enum CoverImages {
    private static var cache: [URL: (Date, NSImage)] = [:]
    static func load(_ url: URL) -> NSImage? {
        let date = (try? FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate] as? Date) ?? .distantPast
        if let hit = cache[url], hit.0 == date { return hit.1 }
        guard let data = try? Data(contentsOf: url), let img = NSImage(data: data) else { return nil }
        cache[url] = (date, img)
        return img
    }
}

/// 반가죽 장정처럼 책등에는 천을, 판에는 마블지를, 그 위에 제목 종이를 붙인 표지
struct CoverView: View {
    let title: String
    let author: String
    let style: CoverStyle
    let imageURL: URL?
    var width: CGFloat = 132
    var progress: Double?

    init(book: Book, width: CGFloat = 132, showsRibbon: Bool = true) {
        title = book.title; author = book.author; style = book.cover
        imageURL = LibraryStore.shared.coverFile(book.id)
        self.width = width
        progress = showsRibbon && book.openedAt != nil && book.position.progress > 0 ? book.position.progress : nil
    }

    private var picture: NSImage? { style.kind == .image ? imageURL.flatMap(CoverImages.load) : nil }

    private var height: CGFloat {
        guard let p = picture, p.size.width > 0 else { return width * 1.5 }
        return width * min(1.65, max(1.0, p.size.height / p.size.width))
    }

    var body: some View {
        let shape = UnevenRoundedRectangle(topLeadingRadius: 2, bottomLeadingRadius: 2, bottomTrailingRadius: width * 0.03, topTrailingRadius: width * 0.03)
        Group {
            if let picture {
                Image(nsImage: picture).resizable().aspectRatio(contentMode: .fill)
            } else { marbled }
        }
        .frame(width: width, height: height)
        .overlay(alignment: .leading) { hinge }
        .clipShape(shape)
        .overlay { shape.strokeBorder(.black.opacity(0.18), lineWidth: 0.5) }
        .overlay(alignment: .topTrailing) {
            if let progress {
                Ribbon().fill(Color(hex: 0xA3303F))
                    .frame(width: max(6, width * 0.055), height: height * (0.10 + 0.72 * progress))
                    .shadow(color: .black.opacity(0.35), radius: 1.5, x: 0.5, y: 1)
                    .padding(.trailing, width * 0.034)
                    .offset(y: -3)
            }
        }
        .shadow(color: .black.opacity(0.28), radius: width * 0.035, x: width * 0.012, y: width * 0.03)
        .accessibilityElement()
        .accessibilityLabel(author.isEmpty ? title : "\(title), \(author)")
    }

    private var hinge: some View {
        HStack(spacing: 0) {
            Color.white.opacity(0.14).frame(width: 1)
            Color.clear.frame(width: width * 0.035)
            Color.black.opacity(0.16).frame(width: 1.2)
            Color.white.opacity(0.10).frame(width: 0.8)
        }
    }

    private var marbled: some View {
        MarbleImage(style: style)
            .frame(width: width, height: height)
            .overlay(alignment: .leading) {
                Color(hex: style.palette.cloth).frame(width: width * 0.17)
                    .overlay(alignment: .trailing) { Color.black.opacity(0.25).frame(width: 0.8) }
            }
            .overlay(alignment: .top) {
                VStack(spacing: width * 0.035) {
                    Text(title).font(.book(titleSize, weight: .bold)).lineLimit(4).multilineTextAlignment(.center)
                        .minimumScaleFactor(0.7).lineSpacing(1)
                    if !author.isEmpty {
                        Text(author).font(.book(width * 0.062)).lineLimit(1).opacity(0.75)
                    }
                }
                .foregroundStyle(Color.labelInk)
                .padding(.horizontal, width * 0.05).padding(.vertical, width * 0.075)
                .frame(width: width * 0.62)
                .background(Color.label)
                .overlay { Rectangle().strokeBorder(Color.labelInk.opacity(0.55), lineWidth: max(0.5, width * 0.005)).padding(width * 0.022) }
                .shadow(color: .black.opacity(0.3), radius: 0.8, y: 0.6)
                .padding(.top, height * 0.16)
                .padding(.leading, width * 0.17)
            }
    }

    private var titleSize: CGFloat { width * (title.count > 26 ? 0.075 : title.count > 12 ? 0.088 : 0.105) }
}

/// 읽은 만큼 길어지는 가름끈
struct Ribbon: Shape {
    func path(in r: CGRect) -> Path {
        Path { p in
            p.move(to: r.origin)
            p.addLine(to: CGPoint(x: r.maxX, y: r.minY))
            p.addLine(to: CGPoint(x: r.maxX, y: r.maxY))
            p.addLine(to: CGPoint(x: r.midX, y: r.maxY - r.width * 0.6))
            p.addLine(to: CGPoint(x: r.minX, y: r.maxY))
            p.closeSubpath()
        }
    }
}

/// 책장에 꽂힌 책등
struct SpineView: View {
    let book: Book
    var height: CGFloat = 230

    static func width(_ book: Book) -> CGFloat { min(66, 28 + sqrt(CGFloat(book.estimatedPages)) * 1.7) }
    private var stacked: Bool { book.title.contains { $0.unicodeScalars.contains { (0xAC00...0xD7A3).contains($0.value) } } && book.title.count <= 13 }

    var body: some View {
        let w = Self.width(book), h = height - CGFloat(book.cover.seed % 5) * 9
        ZStack {
            Color(hex: book.cover.palette.cloth)
            VStack(spacing: 0) {
                MarbleImage(style: book.cover).frame(width: w, height: h * 0.13).clipped()
                rule
                Spacer(minLength: 0)
                rule
                MarbleImage(style: book.cover).frame(width: w, height: h * 0.07).clipped()
            }
            title.foregroundStyle(Color.label)
                .frame(width: w, height: h * 0.72)
                .offset(y: h * 0.03)
            LinearGradient(stops: [.init(color: .black.opacity(0.35), location: 0), .init(color: .white.opacity(0.12), location: 0.28),
                                   .init(color: .clear, location: 0.6), .init(color: .black.opacity(0.32), location: 1)], startPoint: .leading, endPoint: .trailing)
        }
        .frame(width: w, height: h)
        .clipShape(RoundedRectangle(cornerRadius: 2.5))
        .shadow(color: .black.opacity(0.25), radius: 2, x: 1, y: 1)
        .accessibilityElement()
        .accessibilityLabel(book.title)
    }

    private var rule: some View { Color(hex: 0xD9B768).opacity(0.85).frame(height: 1.2) }

    @ViewBuilder private var title: some View {
        if stacked {
            VStack(spacing: -1) {
                ForEach(Array(book.title.enumerated()), id: \.offset) { _, c in
                    Text(String(c)).font(.book(13, weight: .bold)).frame(height: c == " " ? 6 : 15)
                }
            }
        } else {
            Text(book.title).font(.book(12.5, weight: .bold)).lineLimit(Self.width(book) > 44 ? 2 : 1)
                .frame(width: height * 0.66).fixedSize().rotationEffect(.degrees(90))
        }
    }
}
