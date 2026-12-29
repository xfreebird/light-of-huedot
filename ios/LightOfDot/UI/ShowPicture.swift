import SwiftUI

// The drawings of the shows, and one of them as a still picture. The widget extension is built with this
// file too: it cannot show the moving view of Illustrations.swift.

/// Where a shape gets its colour: from the show's own palette (the index wraps around), or a fixed `0xRRGGBB`.
/// The second value is the opacity.
enum Ink: Equatable, Sendable {
    case palette(Int, Double = 1)
    case fixed(UInt32, Double = 1)
}

/// One filled or stroked outline of an illustration, drawn on a 120 × 80 canvas, and how it moves if it does.
struct IllustrationShape: Equatable, Sendable {
    let path: String
    let fill: Ink?
    let stroke: Ink?
    let width: Double
    let motion: Motion?

    init(_ path: String, fill: Ink? = nil, stroke: Ink? = nil, width: Double = 0, motion: Motion? = nil) {
        self.path = path
        self.fill = fill
        self.stroke = stroke
        self.width = width
        self.motion = motion
    }
}

/// A show's drawing as a still picture, as it is at time 0, for the places that take a picture and no view: the
/// player in Control Centre and on the Lock Screen, and the widgets.
enum ShowPicture {
    /// Fills `width` × `height` pixels. The drawing is 3:2; where the picture is not,
    /// its middle is shown.
    @MainActor
    static func draw(showID: String, palette: [RGB], width: Int, height: Int) -> CGImage? {
        let palette = palette.isEmpty ? [RGB.white] : palette
        guard width > 0, height > 0, let space = CGColorSpace(name: CGColorSpace.sRGB), let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        let size = CGSize(width: width, height: height)
        // The drawings count down from the top.
        context.translateBy(x: 0, y: size.height)
        context.scaleBy(x: 1, y: -1)
        if let gradient = CGGradient(colorsSpace: space, colors: backdrop(palette) as CFArray, locations: [0, 1]) {
            context.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 0, y: size.height), options: [])
        }
        let scale = max(size.width / canvasWidth, size.height / canvasHeight)
        context.translateBy(x: (size.width - canvasWidth * scale) / 2, y: (size.height - canvasHeight * scale) / 2)
        context.scaleBy(x: scale, y: scale)
        context.setLineCap(.round)
        context.setLineJoin(.round)
        for outline in IllustrationCache.outlines(for: showID) {
            let shape = outline.shape
            context.saveGState()
            if let motion = shape.motion {
                // The layers of the moving view: moved, then turned and grown around the movement's point.
                let rest = motion.pose(at: 0)
                context.translateBy(x: motion.px + rest.dx, y: motion.py + rest.dy)
                context.rotate(by: rest.degrees * .pi / 180)
                context.scaleBy(x: rest.scale, y: rest.scale)
                context.translateBy(x: -motion.px, y: -motion.py)
                context.setAlpha(rest.opacity)
            }
            // An outline that is filled and stroked fades as one.
            context.beginTransparencyLayer(auxiliaryInfo: nil)
            if let fill = shape.fill {
                context.setFillColor(color(fill, palette))
                context.addPath(outline.path.cgPath)
                context.fillPath()
            }
            if let stroke = shape.stroke {
                context.setStrokeColor(color(stroke, palette))
                context.setLineWidth(shape.width)
                context.addPath(outline.path.cgPath)
                context.strokePath()
            }
            context.endTransparencyLayer()
            context.restoreGState()
        }
        return context.makeImage()
    }

    static let canvasWidth = 120.0
    static let canvasHeight = 80.0

    /// The two colours behind a drawing, from the top to the bottom.
    static func backdrop(_ palette: [RGB]) -> [CGColor] {
        let top = RGB(hex: 0x0B0D17).mixed(with: palette[0], amount: 0.30)
        let bottom = RGB(hex: 0x07080F).mixed(with: palette[1 % palette.count], amount: 0.12)
        return [color(top, 1), color(bottom, 1)]
    }

    static func color(_ ink: Ink, _ palette: [RGB]) -> CGColor {
        switch ink {
        case .palette(let index, let alpha):
            return color(palette[index % palette.count], alpha)
        case .fixed(let hex, let alpha):
            return color(RGB(hex: hex), alpha)
        }
    }

    static func color(_ rgb: RGB, _ alpha: Double) -> CGColor {
        CGColor(srgbRed: rgb.r, green: rgb.g, blue: rgb.b, alpha: alpha)
    }
}

/// An illustration shape with its outline already built.
struct IllustrationOutline: Sendable {
    let shape: IllustrationShape
    let path: Path
}

/// Outlines are read from text once per drawing, not on every redraw.
@MainActor
enum IllustrationCache {
    private static var built: [String: [IllustrationOutline]] = [:]

    /// The name of the drawing a show uses. All shows made in the editor share one.
    static func key(for showID: String) -> String {
        showID.hasPrefix("custom-") ? IllustrationData.customID : showID
    }

    static func outlines(for showID: String) -> [IllustrationOutline] {
        let key = key(for: showID)
        if let ready = built[key] {
            return ready
        }
        let outlines = IllustrationData.shapes(for: showID).map {
            IllustrationOutline(shape: $0, path: Path(commands: VectorPath.parse($0.path)))
        }
        built[key] = outlines
        return outlines
    }
}

extension Path {
    init(commands: [VectorCommand]) {
        self.init()
        for command in commands {
            switch command {
            case .move(let x, let y):
                move(to: CGPoint(x: x, y: y))
            case .line(let x, let y):
                addLine(to: CGPoint(x: x, y: y))
            case .quad(let cx, let cy, let x, let y):
                addQuadCurve(to: CGPoint(x: x, y: y), control: CGPoint(x: cx, y: cy))
            case .cubic(let c1x, let c1y, let c2x, let c2y, let x, let y):
                addCurve(to: CGPoint(x: x, y: y), control1: CGPoint(x: c1x, y: c1y), control2: CGPoint(x: c2x, y: c2y))
            case .close:
                closeSubpath()
            }
        }
    }
}
