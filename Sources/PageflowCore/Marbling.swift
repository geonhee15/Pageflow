import CoreGraphics
import Foundation

/// 옛 제본에서 면지로 쓰던 마블지 무늬
public enum MarblePattern: String, Codable, CaseIterable, Sendable {
    case stone, gelgit, nonpareil, bouquet, swirl
    public var label: String {
        switch self {
        case .stone: "돌무늬"
        case .gelgit: "물결"
        case .nonpareil: "빗살"
        case .bouquet: "공작"
        case .swirl: "소용돌이"
        }
    }
}

public enum MarblePalette: String, Codable, CaseIterable, Sendable {
    case prussian, madder, moss, plum, ink, saffron
    public var label: String {
        switch self {
        case .prussian: "감청"
        case .madder: "꼭두서니"
        case .moss: "이끼"
        case .plum: "자두"
        case .ink: "먹"
        case .saffron: "치자"
        }
    }
    /// 첫 색이 바탕, 이후로 떨어뜨리는 잉크
    public var inks: [UInt32] {
        switch self {
        case .prussian: [0x16324F, 0xE9E1CF, 0x1F4E79, 0xC8452F, 0x0E1D2E, 0x7FA3B5, 0xD9A441]
        case .madder: [0x7A1F2B, 0xEFE3D0, 0xB4353A, 0x1E2A38, 0xD98E73, 0x4B1019, 0xD7A84B]
        case .moss: [0x2F4632, 0xE8E3CC, 0x5E7B4C, 0x14231B, 0xC46A3C, 0xA9B98A, 0xD8B45A]
        case .plum: [0x3C2440, 0xEADFD8, 0x6E3F6B, 0xC4576A, 0x1B1224, 0xA48FB0, 0xD9A070]
        case .ink: [0x1B1C1F, 0xE7E4DC, 0x4A4D52, 0x8C9094, 0x0C0D0F, 0xB9B6AD, 0xB5402F]
        case .saffron: [0xC98A1E, 0xF2E8D2, 0xE0B04A, 0x7C2F1D, 0x23303B, 0xB85A2A, 0x5D7A72]
        }
    }
    /// 책등을 감싸는 천의 색
    public var cloth: UInt32 {
        switch self {
        case .prussian: 0x1A2B3F
        case .madder: 0x5E1822
        case .moss: 0x26382A
        case .plum: 0x32203A
        case .ink: 0x222326
        case .saffron: 0x6E3A1C
        }
    }
}

/// 물 위에 잉크를 떨어뜨리고 빗으로 끄는 과정을 그대로 계산한다.
/// 픽셀마다 조작을 거꾸로 되짚어 "이 자리의 잉크가 처음에 어느 방울이었나"를 찾으므로 번짐 없이 선명하다.
public struct MarbleBath: Sendable {
    enum Op: Sendable {
        case drop(x: Double, y: Double, r2: Double, ink: Int)
        /// 방향 (dx,dy)로 끄는 빗. 간격이 0이면 한 줄만 긋는다.
        case comb(dx: Double, dy: Double, phase: Double, spacing: Double, shift: Double, sharp: Double)
        /// 지그재그로 움직이는 빗
        case wave(dx: Double, dy: Double, amp: Double, freq: Double, phase: Double)
        case swirl(x: Double, y: Double, angle: Double, falloff: Double)
    }

    private(set) var ops: [Op] = []
    public let inks: [SIMD3<Float>]

    public init(inks: [UInt32]) {
        self.inks = inks.map {
            SIMD3(Float(($0 >> 16) & 255) / 255, Float(($0 >> 8) & 255) / 255, Float($0 & 255) / 255)
        }
    }

    public mutating func drop(_ x: Double, _ y: Double, radius: Double, ink: Int) {
        ops.append(.drop(x: x, y: y, r2: radius * radius, ink: ink % inks.count))
    }
    public mutating func comb(angle: Double, phase: Double = 0, spacing: Double, shift: Double, sharp: Double) {
        ops.append(.comb(dx: cos(angle), dy: sin(angle), phase: phase, spacing: spacing, shift: shift, sharp: sharp))
    }
    public mutating func wave(angle: Double, amplitude: Double, wavelength: Double, phase: Double = 0) {
        ops.append(.wave(dx: cos(angle), dy: sin(angle), amp: amplitude, freq: 2 * .pi / wavelength, phase: phase))
    }
    public mutating func swirl(_ x: Double, _ y: Double, angle: Double, radius: Double) {
        ops.append(.swirl(x: x, y: y, angle: angle, falloff: radius))
    }

    /// 단위 좌표(짧은 변이 1)에서 잉크 번호를 찾는다.
    public func ink(atX px: Double, _ py: Double) -> Int {
        ops.withUnsafeBufferPointer { Self.trace($0, px, py) }
    }

    /// 배열을 그대로 넘기면 코어끼리 참조 횟수를 다투느라 느려지므로 포인터로 훑는다.
    @inline(__always)
    private static func trace(_ ops: UnsafeBufferPointer<Op>, _ px: Double, _ py: Double) -> Int {
        var x = px, y = py
        var i = ops.count - 1
        while i >= 0 {
            switch ops[i] {
            case let .drop(cx, cy, r2, ink):
                let dx = x - cx, dy = y - cy
                let d2 = dx * dx + dy * dy
                if d2 <= r2 { return ink }
                let k = (1 - r2 / d2).squareRoot()
                x = cx + dx * k; y = cy + dy * k
            case let .comb(dx, dy, phase, spacing, shift, sharp):
                var d = -x * dy + y * dx - phase
                if spacing > 0 { d -= (d / spacing).rounded() * spacing }
                let s = shift * exp(-abs(d) * sharp)
                x -= dx * s; y -= dy * s
            case let .wave(dx, dy, amp, freq, phase):
                let s = amp * sin((-x * dy + y * dx) * freq + phase)
                x -= dx * s; y -= dy * s
            case let .swirl(cx, cy, angle, falloff):
                let dx = x - cx, dy = y - cy
                let a = -angle * exp(-(dx * dx + dy * dy).squareRoot() / falloff)
                let c = cos(a), s = sin(a)
                x = cx + dx * c - dy * s; y = cy + dx * s + dy * c
            }
            i -= 1
        }
        return 0
    }

    public static func make(pattern: MarblePattern, palette: MarblePalette, seed: UInt64, aspect: Double = 1.5) -> MarbleBath {
        var rng = SplitMix(seed: seed ^ 0xA5A5)
        var bath = MarbleBath(inks: palette.inks)
        let inks = palette.inks.count
        let rounds = pattern == .stone ? 70 : 90
        for n in 0..<rounds {
            let big = n < rounds / 3
            bath.drop(rng.range(-0.25, 1.25), rng.range(-0.25, aspect + 0.25),
                      radius: big ? rng.range(0.10, 0.22) : rng.range(0.03, 0.12), ink: 1 + rng.int(inks - 1))
        }
        switch pattern {
        case .stone:
            for _ in 0..<45 {
                bath.drop(rng.range(-0.05, 1.05), rng.range(-0.05, aspect + 0.05), radius: rng.range(0.008, 0.035),
                          ink: 1 + rng.int(inks - 1))
            }
        case .gelgit, .nonpareil, .bouquet:
            let gap = 0.24
            bath.comb(angle: .pi / 2, spacing: gap, shift: 0.55, sharp: 14)
            bath.comb(angle: -.pi / 2, phase: gap / 2, spacing: gap, shift: 0.55, sharp: 14)
            bath.comb(angle: 0, spacing: gap * 0.7, shift: 0.32, sharp: 16)
            bath.comb(angle: .pi, phase: gap * 0.35, spacing: gap * 0.7, shift: 0.32, sharp: 16)
            if pattern != .gelgit {
                bath.comb(angle: .pi / 2, spacing: 0.055, shift: 0.09, sharp: 50)
            }
            if pattern == .bouquet {
                bath.wave(angle: 0, amplitude: 0.05, wavelength: 0.42)
                bath.comb(angle: -.pi / 2, spacing: 0.25, shift: 0.16, sharp: 20)
                bath.wave(angle: 0, amplitude: 0.035, wavelength: 0.30, phase: 1.2)
            }
        case .swirl:
            bath.comb(angle: .pi / 2, spacing: 0.2, shift: 0.4, sharp: 14)
            bath.comb(angle: 0, spacing: 0.17, shift: 0.22, sharp: 18)
            for row in 0..<4 {
                for col in 0..<3 {
                    let flip: Double = (row + col).isMultiple(of: 2) ? 1 : -1
                    bath.swirl(0.17 + Double(col) * 0.33 + rng.range(-0.04, 0.04),
                               0.18 + Double(row) * 0.38 + rng.range(-0.05, 0.05),
                               angle: flip * rng.range(3.2, 5.2), radius: rng.range(0.07, 0.10))
                }
            }
        }
        return bath
    }

    /// 여러 코어로 나누어 그린다. samples는 픽셀당 한 변의 표본 수.
    public func render(width: Int, height: Int, samples: Int = 2, grain: Float = 0.035) -> CGImage {
        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        let scale = 1 / Double(width)
        let inv = 1 / Double(samples)
        let weight = 1 / Float(samples * samples)
        ops.withUnsafeBufferPointer { opsBuffer in inks.withUnsafeBufferPointer { inkBuffer in pixels.withUnsafeMutableBufferPointer { buffer in
            nonisolated(unsafe) let base = buffer.baseAddress!, ops = opsBuffer, inks = inkBuffer
            DispatchQueue.concurrentPerform(iterations: height) { row in
                var noise = SplitMix(seed: UInt64(row) &* 7919 &+ 13)
                var p = row * width * 4
                for col in 0..<width {
                    var sum = SIMD3<Float>(repeating: 0)
                    for sy in 0..<samples {
                        for sx in 0..<samples {
                            sum += inks[Self.trace(ops, (Double(col) + (Double(sx) + 0.5) * inv) * scale,
                                                    (Double(row) + (Double(sy) + 0.5) * inv) * scale)]
                        }
                    }
                    let g = Float(noise.unit() - 0.5) * grain
                    let c = simd_clamp01(sum * weight + SIMD3(repeating: g)) * 255
                    base[p] = UInt8(c.x); base[p + 1] = UInt8(c.y); base[p + 2] = UInt8(c.z)
                    p += 4
                }
            }
        } } }
        let provider = CGDataProvider(data: Data(pixels) as CFData)!
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                       space: CGColorSpace(name: CGColorSpace.sRGB)!,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)!
    }
}

@inline(__always)
private func simd_clamp01(_ v: SIMD3<Float>) -> SIMD3<Float> {
    v.clamped(lowerBound: SIMD3(repeating: 0), upperBound: SIMD3(repeating: 1))
}
