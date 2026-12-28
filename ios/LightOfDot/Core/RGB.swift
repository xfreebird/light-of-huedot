import Foundation

/// A point in the CIE 1931 xy colour space, which is how the Hue API addresses colour.
struct XYPoint: Codable, Equatable, Hashable, Sendable {
    var x: Double
    var y: Double
}

/// An sRGB colour with components in 0...1.
struct RGB: Equatable, Hashable, Sendable {
    var r: Double
    var g: Double
    var b: Double

    init(r: Double, g: Double, b: Double) {
        self.r = min(max(r, 0), 1)
        self.g = min(max(g, 0), 1)
        self.b = min(max(b, 0), 1)
    }

    /// Creates a colour from a `0xRRGGBB` value.
    init(hex: UInt32) {
        self.init(
            r: Double((hex >> 16) & 0xFF) / 255,
            g: Double((hex >> 8) & 0xFF) / 255,
            b: Double(hex & 0xFF) / 255
        )
    }

    /// A colour from hue, saturation and value, each 0...1. The hue wraps around.
    init(hue: Double, saturation: Double, value: Double) {
        let s = min(max(saturation, 0), 1)
        let v = min(max(value, 0), 1)
        let scaled = (hue - floor(hue)) * 6
        let sector = Int(scaled) % 6
        let f = scaled - floor(scaled)
        let p = v * (1 - s)
        let q = v * (1 - s * f)
        let t = v * (1 - s * (1 - f))
        switch sector {
        case 0: self.init(r: v, g: t, b: p)
        case 1: self.init(r: q, g: v, b: p)
        case 2: self.init(r: p, g: v, b: t)
        case 3: self.init(r: p, g: q, b: v)
        case 4: self.init(r: t, g: p, b: v)
        default: self.init(r: v, g: p, b: q)
        }
    }

    static let black = RGB(hex: 0x000000)
    static let white = RGB(hex: 0xFFFFFF)

    /// Linear blend towards `other`; `amount` 0 returns this colour, 1 returns `other`.
    func mixed(with other: RGB, amount: Double) -> RGB {
        let t = min(max(amount, 0), 1)
        return RGB(r: r + (other.r - r) * t, g: g + (other.g - g) * t, b: b + (other.b - b) * t)
    }

    /// Chromaticity for colour-capable lights. The bridge clamps the point to each lamp's gamut.
    var xy: XYPoint {
        func linear(_ value: Double) -> Double {
            value > 0.04045 ? pow((value + 0.055) / 1.055, 2.4) : value / 12.92
        }
        let red = linear(r), green = linear(g), blue = linear(b)
        let x = red * 0.4124 + green * 0.3576 + blue * 0.1805
        let y = red * 0.2126 + green * 0.7152 + blue * 0.0722
        let z = red * 0.0193 + green * 0.1192 + blue * 0.9505
        let sum = x + y + z
        guard sum > 0 else { return XYPoint(x: 0.3127, y: 0.3290) }
        return XYPoint(x: (x / sum * 10_000).rounded() / 10_000, y: (y / sum * 10_000).rounded() / 10_000)
    }

    /// Warm/cool approximation for lights that only support colour temperature:
    /// bluish colours map to the cool end, reddish colours to the warm end.
    func mirek(min lower: Int, max upper: Int) -> Int {
        let warmth = Swift.min(Swift.max((r - b + 1) / 2, 0), 1)
        return lower + Int((Double(upper - lower) * warmth).rounded())
    }
}

enum Palette {
    /// Cyclic linear interpolation through `palette`: `palette[i]` sits at `t = i / count`
    /// and `t` wraps around, so 1.0 is the first colour again.
    static func sample(_ palette: [RGB], at t: Double) -> RGB {
        guard let first = palette.first else { return .white }
        guard palette.count > 1 else { return first }
        let wrapped = t - floor(t)
        let scaled = wrapped * Double(palette.count)
        let index = min(Int(scaled), palette.count - 1)
        let next = (index + 1) % palette.count
        return palette[index].mixed(with: palette[next], amount: scaled - Double(index))
    }
}
