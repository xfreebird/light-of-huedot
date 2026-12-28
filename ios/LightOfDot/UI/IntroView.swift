import SwiftUI

/// Lays the intro over the app's screens when the app starts, and takes it away when it is over
/// (spec/intro.md, section 3). The screens load underneath in the meantime.
struct IntroGate: ViewModifier {
    /// True once the first screen can be shown.
    let ready: Bool
    /// True when something came in that should not be kept waiting, such as a show link.
    let interrupted: Bool
    @State private var over = !Intro.plays
    #if os(tvOS)
    @Namespace private var screens
    @Environment(\.resetFocus) private var resetFocus
    #endif

    func body(content: Content) -> some View {
        content.overlay {
            if !over {
                IntroView(ready: ready, interrupted: interrupted) { over = true }
            }
        }
        #if os(tvOS)
        // The intro has the remote while it plays. When it goes, nothing would have the focus: the screens
        // are asked to take it, as they do when the app starts without an intro.
        .focusScope(screens)
        .onChange(of: over) { _, isOver in
            if isOver { resetFocus(in: screens) }
        }
        #endif
    }
}

enum Intro {
    /// Not for the pictures of the stores, not under tests, and not with `-intro NO`.
    static var plays: Bool {
        let defaults = UserDefaults.standard
        if defaults.object(forKey: "intro") != nil, !defaults.bool(forKey: "intro") { return false }
        if defaults.bool(forKey: "storeshots") || defaults.string(forKey: "screen") != nil { return false }
        if NSClassFromString("XCTestCase") != nil { return false }
        return true
    }

    /// `-introAt 1.2` holds the intro still at that many seconds, to compare it with the other apps'.
    /// Only builds made for development listen to it.
    static var heldAt: Double? {
        #if DEBUG
        UserDefaults.standard.object(forKey: "introAt") == nil ? nil : UserDefaults.standard.double(forKey: "introAt")
        #else
        nil
        #endif
    }
}

/// The icon's scene coming together, with the app's name under it.
struct IntroView: View {
    let ready: Bool
    let interrupted: Bool
    let finished: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var began = Date()
    @State private var played = false
    @State private var skipped = false
    @State private var leaving = false
    @FocusState private var focused: Bool

    private var motion: IntroMotion { IntroMotion(calm: reduceMotion) }
    private var mayLeave: Bool { Intro.heldAt == nil && ready && (played || skipped || interrupted) }

    var body: some View {
        TimelineView(.animation(paused: leaving)) { timeline in
            let t = Intro.heldAt ?? timeline.date.timeIntervalSince(began)
            GeometryReader { proxy in
                let side = Self.stageSide(in: proxy.size)
                let middle = CGPoint(x: proxy.size.width / 2, y: proxy.size.height / 2 - side * 0.06)
                ZStack {
                    Canvas(opaque: true, rendersAsynchronously: false) { context, size in
                        context.withCGContext { cg in
                            IntroPainter.paint(cg, size: size, middle: middle, side: side, motion: motion, t: t)
                        }
                    }
                    Text(verbatim: "Light of Huedot")
                        .font(.system(size: max(side * 0.105, 20), weight: .semibold, design: .rounded))
                        .foregroundStyle(Color.white.opacity(0.94))
                        .opacity(motion.nameOpacity(t))
                        .position(x: middle.x, y: middle.y + side * (0.60 + motion.nameRise(t)))
                }
            }
            .ignoresSafeArea()
        }
        .opacity(leaving ? 0 : 1)
        #if os(iOS)
        // The field is dark whatever the appearance; the clock and the battery would be dark on dark.
        .statusBarHidden(!leaving)
        #endif
        .contentShape(Rectangle())
        .onTapGesture { skipped = true }
        .focusable()
        .focused($focused)
        #if !os(tvOS)
        .focusEffectDisabled()
        .onKeyPress { _ in
            skipped = true
            return .handled
        }
        #endif
        .accessibilityElement()
        .accessibilityLabel(Text(verbatim: "Light of Huedot"))
        .accessibilityAddTraits(.isImage)
        .task {
            focused = true
            try? await Task.sleep(for: .seconds(motion.length))
            played = true
        }
        .onChange(of: mayLeave, initial: true) { _, may in
            guard may, !leaving else { return }
            let fade = motion.leave
            withAnimation(.easeInOut(duration: fade)) { leaving = true }
            Task {
                try? await Task.sleep(for: .seconds(fade))
                finished()
            }
        }
    }

    /// The stage is a square in the middle: most of a phone's width, and no more than a comfortable size
    /// in a large window or on a television.
    static func stageSide(in size: CGSize) -> CGFloat {
        #if os(tvOS)
        let share: CGFloat = 0.52, limits: ClosedRange<CGFloat> = 320...560
        #else
        let share: CGFloat = 0.80, limits: ClosedRange<CGFloat> = 200...440
        #endif
        return min(max(min(size.width, size.height) * share, limits.lowerBound), limits.upperBound)
    }
}

/// Draws the scene with Core Graphics, as the icon is drawn (tools/platform_icons.swift), here with y
/// growing downwards as SwiftUI has it.
enum IntroPainter {
    private static let space = CGColorSpace(name: CGColorSpace.sRGB)!

    private static func colour(_ r: Double, _ g: Double, _ b: Double, _ a: Double = 1) -> CGColor {
        CGColor(colorSpace: space, components: [CGFloat(r / 255), CGFloat(g / 255), CGFloat(b / 255), CGFloat(a)])!
    }

    private static func gradient(_ stops: [(Double, CGColor)]) -> CGGradient {
        CGGradient(colorsSpace: space, colors: stops.map(\.1) as CFArray, locations: stops.map { CGFloat($0.0) })!
    }

    static func paint(_ cg: CGContext, size: CGSize, middle: CGPoint, side: CGFloat, motion: IntroMotion, t: Double) {
        // The field: near black, with a little indigo in the middle.
        cg.setFillColor(colour(8, 9, 18))
        cg.fill(CGRect(origin: .zero, size: size))
        let reach = max(size.width, size.height) * 0.78
        cg.drawRadialGradient(gradient([(0, colour(34, 36, 84)), (0.5, colour(17, 19, 42)), (1, colour(8, 9, 18))]),
                              startCenter: middle, startRadius: 0, endCenter: middle, endRadius: reach, options: [])

        let unit = side * CGFloat(IntroMotion.stageScale)
        let amount = motion.glow(t)
        glow(cg, at: middle, radius: unit * 0.47, stops: [
            (0, colour(255, 168, 60, 0.66 * amount)), (0.46, colour(255, 150, 48, 0.42 * amount)),
            (0.72, colour(255, 128, 40, 0.10 * amount)), (1, colour(255, 120, 30, 0)),
        ])
        let placed = motion.placed(t)
        ring(cg, middle: middle, unit: unit, near: false, opacity: motion.ringOpacity(t))
        for item in placed where item.near < 0 { orb(cg, item, middle: middle, unit: unit) }
        cg.saveGState()
        cg.setAlpha(CGFloat(motion.sphereOpacity(t)))
        ball(cg, at: middle, radius: unit * CGFloat(IntroMotion.sphereRadius * motion.sphereScale(t)),
             stops: [(0, colour(255, 253, 240)), (0.16, colour(255, 240, 178)), (0.46, colour(255, 200, 84)),
                     (0.76, colour(250, 148, 40)), (0.93, colour(214, 100, 24)), (1, colour(160, 66, 18))],
             shine: 1, edge: (255, 214, 170, 0.34))
        cg.restoreGState()
        ring(cg, middle: middle, unit: unit, near: true, opacity: motion.ringOpacity(t))
        for item in placed where item.near >= 0 { orb(cg, item, middle: middle, unit: unit) }
    }

    /// Light that adds to what is under it.
    private static func glow(_ cg: CGContext, at centre: CGPoint, radius: CGFloat, stops: [(Double, CGColor)]) {
        cg.saveGState()
        cg.setBlendMode(.plusLighter)
        cg.drawRadialGradient(gradient(stops), startCenter: centre, startRadius: 0, endCenter: centre, endRadius: radius, options: [])
        cg.restoreGState()
    }

    /// A lit ball: bright where the light falls (upper left), darker towards the far edge, a soft shine,
    /// and a thin lighter edge on the side away from the light.
    private static func ball(_ cg: CGContext, at centre: CGPoint, radius: CGFloat, stops: [(Double, CGColor)], shine: Double,
                             edge: (Double, Double, Double, Double)) {
        guard radius > 0.5 else { return }
        cg.saveGState()
        cg.addEllipse(in: CGRect(x: centre.x - radius, y: centre.y - radius, width: radius * 2, height: radius * 2))
        cg.clip()
        cg.drawRadialGradient(gradient(stops), startCenter: CGPoint(x: centre.x - radius * 0.34, y: centre.y - radius * 0.38), startRadius: 0,
                              endCenter: centre, endRadius: radius, options: [.drawsAfterEndLocation])
        let pushed = CGPoint(x: centre.x - radius * 0.20, y: centre.y - radius * 0.22)
        let clear = colour(edge.0, edge.1, edge.2, 0)
        cg.drawRadialGradient(gradient([(0, clear), (0.86, clear), (1, colour(edge.0, edge.1, edge.2, edge.3))]),
                              startCenter: pushed, startRadius: 0, endCenter: pushed, endRadius: radius * 1.26, options: [])
        cg.translateBy(x: centre.x - radius * 0.36, y: centre.y - radius * 0.44)
        cg.rotate(by: -40 * .pi / 180)
        cg.scaleBy(x: 1, y: 0.62)
        cg.drawRadialGradient(gradient([(0, colour(255, 255, 255, shine)), (0.45, colour(255, 255, 255, shine * 0.35)), (1, colour(255, 255, 255, 0))]),
                              startCenter: .zero, startRadius: 0, endCenter: .zero, endRadius: radius * 0.42, options: [])
        cg.restoreGState()
    }

    /// One half of the ring: one shape, thicker and brighter where it is nearer.
    private static func ring(_ cg: CGContext, middle: CGPoint, unit: CGFloat, near: Bool, opacity: Double) {
        guard opacity > 0 else { return }
        let across = CGFloat(IntroMotion.ringAcross) * unit, along = CGFloat(IntroMotion.ringAlong) * unit
        var outer: [CGPoint] = [], inner: [CGPoint] = []
        let steps = 120
        for step in 0...steps {
            // In the ring's own frame, y upwards: the near half is the lower one.
            let angle = (near ? CGFloat.pi : 0) + CGFloat.pi * CGFloat(step) / CGFloat(steps)
            let point = CGPoint(x: across * cos(angle), y: along * sin(angle))
            var normal = CGPoint(x: along * cos(angle), y: across * sin(angle))
            let length = max(hypot(normal.x, normal.y), 0.0001)
            normal = CGPoint(x: normal.x / length, y: normal.y / length)
            let half = unit * (0.0040 + 0.0062 * (1 - sin(angle)) / 2) / 2
            outer.append(CGPoint(x: point.x + normal.x * half, y: point.y + normal.y * half))
            inner.append(CGPoint(x: point.x - normal.x * half, y: point.y - normal.y * half))
        }
        cg.saveGState()
        cg.translateBy(x: middle.x, y: middle.y)
        cg.rotate(by: CGFloat(-IntroMotion.ringRoll))
        cg.scaleBy(x: 1, y: -1)
        let outline = CGMutablePath()
        outline.addLines(between: outer + inner.reversed())
        outline.closeSubpath()
        cg.addPath(outline)
        cg.clip()
        cg.drawLinearGradient(gradient([(0, colour(200, 206, 255, 0.16 * opacity)), (1, colour(206, 212, 255, 0.74 * opacity))]),
                              start: CGPoint(x: 0, y: along), end: CGPoint(x: 0, y: -along),
                              options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        cg.restoreGState()
    }

    private static func orb(_ cg: CGContext, _ item: IntroMotion.Placed, middle: CGPoint, unit: CGFloat) {
        guard item.opacity > 0 else { return }
        let at = CGPoint(x: middle.x + CGFloat(item.x) * unit, y: middle.y - CGFloat(item.y) * unit)
        let radius = CGFloat(item.radius) * unit
        let far = item.near < 0
        let (r, g, b) = (item.orb.red, item.orb.green, item.orb.blue)
        func mix(_ value: Double, _ towards: Double, _ amount: Double) -> Double { value + (towards - value) * amount }
        cg.saveGState()
        cg.setAlpha(CGFloat(item.opacity))
        glow(cg, at: at, radius: radius * 3.6, stops: [(0, colour(r, g, b, far ? 0.34 : 0.50)), (0.4, colour(r, g, b, far ? 0.12 : 0.18)), (1, colour(r, g, b, 0))])
        ball(cg, at: at, radius: radius,
             stops: [(0, colour(mix(r, 255, 0.72), mix(g, 255, 0.72), mix(b, 255, 0.72))), (0.34, colour(r, g, b)),
                     (1, colour(mix(r, 0, 0.58), mix(g, 0, 0.58), mix(b, 0, 0.58)))],
             shine: 0.85, edge: (210, 214, 255, 0.35))
        cg.restoreGState()
    }
}
