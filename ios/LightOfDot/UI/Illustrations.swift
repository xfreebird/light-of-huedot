import SwiftUI
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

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

/// The picture that stands for a show: a small scene drawn in the show's own colours, gently moving.
/// Always 3:2. With `animated` false, or with Reduce Motion on, it stands still as it is at time 0.
/// It is decoration, so VoiceOver skips it; the card around it carries the show's name.
///
/// Every outline is a layer, and its movement is handed to Core Animation once. The system's compositor
/// then moves the layers; the app draws nothing and runs no code while the picture plays.
struct ShowIllustration: View {
    let config: ShowConfig
    var animated = true

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let canvasWidth = 120.0
    static let canvasHeight = 80.0

    var body: some View {
        IllustrationLayers(
            showID: config.id,
            palette: config.palette.isEmpty ? [RGB.white] : config.palette,
            moves: animated && !reduceMotion
        )
        .aspectRatio(Self.canvasWidth / Self.canvasHeight, contentMode: .fit)
        .accessibilityHidden(true)
    }
}

#if canImport(UIKit)
private typealias PlatformViewRepresentable = UIViewRepresentable
typealias PlatformView = UIView
#else
private typealias PlatformViewRepresentable = NSViewRepresentable
typealias PlatformView = NSView
#endif

private struct IllustrationLayers: PlatformViewRepresentable {
    let showID: String
    let palette: [RGB]
    let moves: Bool

    private func update(_ view: IllustrationLayerView) {
        view.show(
            IllustrationCache.outlines(for: showID),
            key: IllustrationCache.key(for: showID),
            palette: palette,
            moves: moves
        )
    }

    #if canImport(UIKit)
    func makeUIView(context: Context) -> IllustrationLayerView {
        IllustrationLayerView()
    }

    func updateUIView(_ view: IllustrationLayerView, context: Context) {
        update(view)
    }
    #else
    func makeNSView(context: Context) -> IllustrationLayerView {
        IllustrationLayerView()
    }

    func updateNSView(_ view: IllustrationLayerView, context: Context) {
        update(view)
    }
    #endif
}

/// A drawing as layers: the backdrop, then one shape layer for each outline, in a stage that is scaled
/// from the drawing's 120 × 80 units to the size of the view.
final class IllustrationLayerView: PlatformView {
    /// Holds everything. Its y axis points down on both platforms, which is how the drawings are written.
    private let root = CALayer()
    private let backdrop = CAGradientLayer()
    private let stage = CALayer()
    private var shapes: [(layer: CAShapeLayer, motion: Motion?)] = []
    private var shown: (key: String, palette: [RGB])?
    private var moves = false

    private static let canvas = CGRect(x: 0, y: 0, width: ShowIllustration.canvasWidth, height: ShowIllustration.canvasHeight)
    /// Movement this slow needs no more frames a second than this, also on a display that can show 120.
    private static let frameRate = CAFrameRateRange(minimum: 15, maximum: 30, preferred: 30)

    override init(frame: CGRect) {
        super.init(frame: frame)
        #if canImport(UIKit)
        // The picture is part of a card; touches belong to the card.
        isUserInteractionEnabled = false
        layer.addSublayer(root)
        // The system drops running animations when the app leaves the screen.
        NotificationCenter.default.addObserver(
            self, selector: #selector(restartMotion), name: UIApplication.willEnterForegroundNotification, object: nil
        )
        #else
        wantsLayer = true
        layer?.addSublayer(root)
        // A view on a Mac counts upwards from its bottom edge; the drawings count down from the top.
        root.isGeometryFlipped = true
        #endif
        root.anchorPoint = .zero
        // Outlines that move may reach past the picture's edge.
        root.masksToBounds = true
        backdrop.startPoint = CGPoint(x: 0.5, y: 0)
        backdrop.endPoint = CGPoint(x: 0.5, y: 1)
        stage.anchorPoint = .zero
        stage.bounds = Self.canvas
        root.addSublayer(backdrop)
        root.addSublayer(stage)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("not used from a storyboard")
    }

    func show(_ outlines: [IllustrationOutline], key: String, palette: [RGB], moves: Bool) {
        let isNew = shown?.key != key || shown?.palette != palette
        guard isNew || moves != self.moves else { return }
        self.moves = moves
        Self.withoutImplicitAnimation {
            if isNew {
                shown = (key, palette)
                build(outlines, palette)
            }
            applyMotion()
        }
    }

    #if canImport(UIKit)
    override func layoutSubviews() {
        super.layoutSubviews()
        fitToBounds()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        // Layers lose their animations when they leave the screen, as a card does behind a pushed screen.
        restartMotion()
    }
    #else
    override func layout() {
        super.layout()
        fitToBounds()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        // Layers lose their animations when they leave the window, as a card does behind a pushed screen.
        restartMotion()
    }

    /// The picture is part of a card; clicks belong to the card.
    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }
    #endif

    private func fitToBounds() {
        Self.withoutImplicitAnimation {
            root.position = .zero
            root.bounds = CGRect(origin: .zero, size: bounds.size)
            backdrop.frame = root.bounds
            stage.position = .zero
            let scale = bounds.width / Self.canvas.width
            stage.setAffineTransform(CGAffineTransform(scaleX: scale, y: scale))
        }
    }

    @objc private func restartMotion() {
        Self.withoutImplicitAnimation { applyMotion() }
    }

    private func build(_ outlines: [IllustrationOutline], _ palette: [RGB]) {
        let top = RGB(hex: 0x0B0D17).mixed(with: palette[0], amount: 0.30)
        let bottom = RGB(hex: 0x07080F).mixed(with: palette[1 % palette.count], amount: 0.12)
        backdrop.colors = [Self.color(top, 1), Self.color(bottom, 1)]

        shapes.forEach { $0.layer.removeFromSuperlayer() }
        shapes = outlines.map { outline in
            let shape = outline.shape
            let layer = CAShapeLayer()
            // The layer's own coordinates are the drawing's, and it turns and grows around the movement's point.
            let pivot = CGPoint(x: shape.motion?.px ?? Self.canvas.midX, y: shape.motion?.py ?? Self.canvas.midY)
            layer.bounds = Self.canvas
            layer.anchorPoint = CGPoint(x: pivot.x / Self.canvas.width, y: pivot.y / Self.canvas.height)
            layer.position = pivot
            layer.path = outline.path.cgPath
            layer.fillColor = shape.fill.map { Self.color($0, palette) }
            layer.strokeColor = shape.stroke.map { Self.color($0, palette) }
            layer.lineWidth = shape.width
            layer.lineCap = .round
            layer.lineJoin = .round
            stage.addSublayer(layer)
            return (layer, shape.motion)
        }
    }

    /// Puts every outline where it is at time 0 and, if the picture moves and is on screen, sets it going.
    private func applyMotion() {
        for (layer, motion) in shapes {
            layer.removeAllAnimations()
            guard let motion else { continue }
            let rest = motion.pose(at: 0)
            layer.setValue(rest.dx, forKeyPath: MotionTrack.Property.moveX.rawValue)
            layer.setValue(rest.dy, forKeyPath: MotionTrack.Property.moveY.rawValue)
            layer.setValue(rest.degrees * .pi / 180, forKeyPath: MotionTrack.Property.turn.rawValue)
            layer.setValue(rest.scale, forKeyPath: MotionTrack.Property.scale.rawValue)
            layer.opacity = Float(rest.opacity)
            guard moves, window != nil else { continue }
            for track in motion.tracks {
                let animation = CAKeyframeAnimation(keyPath: track.property.rawValue)
                animation.values = track.values
                animation.calculationMode = .linear
                animation.duration = track.duration
                animation.timeOffset = track.timeOffset
                animation.repeatCount = .infinity
                animation.isRemovedOnCompletion = false
                animation.preferredFrameRateRange = Self.frameRate
                layer.add(animation, forKey: track.property.rawValue)
            }
        }
    }

    private static func withoutImplicitAnimation(_ change: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        change()
        CATransaction.commit()
    }

    private static func color(_ ink: Ink, _ palette: [RGB]) -> CGColor {
        switch ink {
        case .palette(let index, let alpha):
            return color(palette[index % palette.count], alpha)
        case .fixed(let hex, let alpha):
            return color(RGB(hex: hex), alpha)
        }
    }

    private static func color(_ rgb: RGB, _ alpha: Double) -> CGColor {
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
private enum IllustrationCache {
    private static var built: [String: [IllustrationOutline]] = [:]

    /// The name of the drawing a show uses. All shows made in the editor share one.
    static func key(for showID: String) -> String {
        showID.hasPrefix(CustomShow.idPrefix) ? IllustrationData.customID : showID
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
