// 앱 아이콘을 그린다: swift run IconForge <출력.png> [크기]
//
// 표지를 막 들춘 순간. 마블링한 면지 위로 흰 책장 한 장이 물결처럼 말려 넘어간다.
// 무늬는 앱의 표지와 같은 계산으로 만들고, 책장은 곡면의 기울기로 빛과 그림자를 매긴다.
import AppKit
import PageflowCore

let args = CommandLine.arguments
let output = args.count > 1 ? args[1] : "icon.png"
let size = args.count > 2 ? Int(args[2])! : 1024
let N = size

typealias RGB = SIMD3<Double>
func rgb(_ h: UInt32) -> RGB { RGB(Double((h >> 16) & 255), Double((h >> 8) & 255), Double(h & 255)) / 255 }
func mix(_ a: RGB, _ b: RGB, _ t: Double) -> RGB { a + (b - a) * t }
func smooth(_ a: Double, _ b: Double, _ x: Double) -> Double { let t = min(1, max(0, (x - a) / (b - a))); return t * t * (3 - 2 * t) }

// MARK: 면지

let inks: [UInt32] = [0x17324D, 0xEFE6D2, 0x1E4C70, 0xC63F2B, 0x0D1B2A, 0x6E9CB0, 0xDDA23C]
func makeBath() -> MarbleBath {
    var rng = SplitMix(seed: 2026)
    var b = MarbleBath(inks: inks)
    // 바탕의 감청이 넉넉히 남도록 어두운 잉크를 더 자주 떨어뜨린다.
    let order = [2, 1, 4, 5, 2, 0, 1, 4, 2, 6, 0, 5, 2, 4, 1, 3]
    for i in 0..<84 {
        b.drop(rng.range(-0.2, 1.2), rng.range(-0.2, 1.2), radius: i < 30 ? rng.range(0.12, 0.22) : rng.range(0.04, 0.12), ink: order[i % order.count])
    }
    b.comb(angle: .pi / 2, spacing: 0.30, shift: 0.5, sharp: 11)
    b.comb(angle: -.pi / 2, phase: 0.15, spacing: 0.30, shift: 0.5, sharp: 11)
    b.comb(angle: 0, spacing: 0.17, shift: 0.26, sharp: 17)
    b.wave(angle: 0, amplitude: 0.05, wavelength: 0.55)
    b.swirl(0.80, 0.76, angle: 3.6, radius: 0.13)
    b.swirl(0.60, 0.20, angle: -3.0, radius: 0.11)
    b.swirl(0.93, 0.36, angle: 2.8, radius: 0.09)
    return b
}
let bath = makeBath()

/// 책장 뒷면에는 꼭두서니 빛 빗살무늬를 찍어 바탕과 뚜렷이 갈라놓는다.
func makeReverse() -> MarbleBath {
    var rng = SplitMix(seed: 77)
    var b = MarbleBath(inks: [0xB6322F, 0xF1E6D0, 0xC9402F, 0x7C1A22, 0xE0A23A, 0xD8573F, 0x8E1F27])
    let order = [2, 3, 0, 1, 5, 6, 2, 4]
    for i in 0..<80 { b.drop(rng.range(-0.2, 1.2), rng.range(-0.2, 1.2), radius: rng.range(0.05, 0.16), ink: order[i % order.count]) }
    b.comb(angle: 0, spacing: 0.16, shift: 0.4, sharp: 18)
    b.comb(angle: .pi, phase: 0.08, spacing: 0.16, shift: 0.4, sharp: 18)
    b.comb(angle: 0, spacing: 0.062, shift: 0.11, sharp: 44)
    return b
}
let reverse = makeReverse()

// MARK: 책장의 모양

/// 책장의 가장자리. y(0 위, 1 아래)마다 종이가 끝나는 x.
func edge(_ y: Double) -> Double { 0.47 + 0.155 * sin((y - 0.10) * .pi * 1.55 + 0.35) - 0.05 * y }
/// 말린 부분의 폭
func curl(_ y: Double) -> Double { 0.145 + 0.05 * sin((y + 0.22) * .pi * 1.3) }

let paper = rgb(0xF6F1E6), back = rgb(0xEFE7D6)

func color(_ x: Double, _ y: Double) -> RGB {
    let e = edge(y), w = curl(y)
    if x < e {
        // 말려 올라온 뒷면: 원기둥을 따라 밝기가 변한다.
        let t = (e - x) / w
        if t < 1 {
            let nx = 1 - 2 * t                                      // -1...1
            let lit = 0.66 + 0.42 * smooth(-1.0, 0.1, nx) - 0.34 * smooth(0.35, 1, nx)
            let gloss = 0.13 * exp(-pow((nx - 0.12) / 0.26, 2))
            let u = asin(max(-1, min(1, nx))) / .pi * 0.9
            let ink = reverse.inks[reverse.ink(atX: 0.40 + u * w * 2.4, y * 0.98 + 0.01)]
            let print = RGB(Double(ink.x), Double(ink.y), Double(ink.z))
            return mix(back, print, 0.94) * lit + RGB(repeating: gloss)
        }
        // 책장의 앞면
        var c = paper
        let under = smooth(0.0, 0.10, x - (e - w - 0.10))           // 말린 부분이 드리운 그늘
        c *= 1 - 0.30 * under * under
        c *= 1 - 0.20 * (1 - smooth(0.0, 0.16, x))                  // 책등 쪽 골
        let laid = sin(y * Double(200)) * 0.006                     // 종이 발의 결
        return c * (1 + laid)
    }
    // 면지와 그 위로 떨어지는 그림자
    let ink = bath.inks[bath.ink(atX: x, y)]
    var c = RGB(Double(ink.x), Double(ink.y), Double(ink.z))
    let d = x - edge(y - 0.018)
    c *= 1 - 0.78 * exp(-max(0, d) / 0.06)
    return c
}

// MARK: 그리기

/// macOS 아이콘 격자: 1024 가운데 824 크기의 둥근 사각형
let plate = 824.0 / 1024, inset = (1 - plate) / 2
var px = [UInt8](repeating: 0, count: N * N * 4)
px.withUnsafeMutableBufferPointer { buf in
    nonisolated(unsafe) let base = buf.baseAddress!
    DispatchQueue.concurrentPerform(iterations: N) { row in
        var noise = SplitMix(seed: UInt64(row) &* 104_729 &+ 3)
        let S = 4
        for col in 0..<N {
            var sum = RGB(repeating: 0)
            for sy in 0..<S { for sx in 0..<S {
                let u = ((Double(col) + (Double(sx) + 0.5) / Double(S)) / Double(N) - inset) / plate
                let v = ((Double(row) + (Double(sy) + 0.5) / Double(S)) / Double(N) - inset) / plate
                sum += color(min(1, max(0, u)), min(1, max(0, v)))
            } }
            let grain = (noise.unit() - 0.5) * 0.035
            let c = (sum / Double(S * S) + RGB(repeating: grain)).clamped(lowerBound: .zero, upperBound: RGB(repeating: 1)) * 255
            let p = (row * N + col) * 4
            base[p] = UInt8(c.x); base[p + 1] = UInt8(c.y); base[p + 2] = UInt8(c.z); base[p + 3] = 255
        }
    }
}
let space = CGColorSpace(name: CGColorSpace.sRGB)!
let art = CGImage(width: N, height: N, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: N * 4, space: space,
                  bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                  provider: CGDataProvider(data: Data(px) as CFData)!, decode: nil, shouldInterpolate: true, intent: .defaultIntent)!

let ctx = CGContext(data: nil, width: N, height: N, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
let s = Double(N)
let rect = CGRect(x: inset * s, y: inset * s, width: plate * s, height: plate * s)

/// 애플 아이콘에 가까운 연속 곡률 모서리
func squircle(_ r: CGRect) -> CGPath {
    let p = CGMutablePath(), n = 5.0, steps = 720
    for i in 0...steps {
        let a = Double(i) / Double(steps) * 2 * .pi, c = cos(a), q = sin(a)
        let pt = CGPoint(x: r.midX + r.width / 2 * copysign(pow(abs(c), 2 / n), c), y: r.midY + r.height / 2 * copysign(pow(abs(q), 2 / n), q))
        i == 0 ? p.move(to: pt) : p.addLine(to: pt)
    }
    p.closeSubpath()
    return p
}
let shape = squircle(rect)
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -10 * s / 1024), blur: 22 * s / 1024, color: CGColor(gray: 0, alpha: 0.32))
ctx.addPath(shape); ctx.setFillColor(CGColor(gray: 0.1, alpha: 1)); ctx.fillPath()
ctx.restoreGState()
ctx.addPath(shape); ctx.clip()
ctx.draw(art, in: CGRect(x: 0, y: 0, width: s, height: s))

let rep = NSBitmapImageRep(cgImage: ctx.makeImage()!)
try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: output))
