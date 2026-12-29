import CAdwaita
import Foundation

/// The intro (spec/intro.md): the icon's scene comes together over a dark field that fills the window, with
/// the app's name under it, and then gives way to the first screen. The first screen loads underneath in
/// the meantime; nothing waits for the intro.
///
/// Where everything is at a moment comes from the shared `IntroMotion`; this draws it with Cairo, in the
/// order and the colours of `IntroPainter` in the iOS app.
@MainActor
final class IntroView {
    let area: Widget
    private let motion: IntroMotion
    /// With a number the intro stands still at that many seconds and does not leave, to compare it with
    /// the other apps'.
    private let heldAt: Double?
    private let began = monotonicSeconds()
    private var ready = false
    private var skipped = false
    private var leavingSince: Double?
    private let finished: () -> Void

    init(heldAt: Double?, finished: @escaping () -> Void) {
        self.heldAt = heldAt
        self.finished = finished
        motion = IntroMotion(calm: !animationsEnabled())
        area = gtk_drawing_area_new()
        gtk_widget_set_hexpand(area, 1)
        gtk_widget_set_vexpand(area, 1)
        gtk_widget_set_focusable(area, 1)
        setAccessibleLabel(area, "Light of Huedot")

        setDrawFunc(area) { [weak self] cr, width, height in
            MainActor.assumeIsolated {
                self?.draw(cr, width, height)
            }
        }
        onTick(area) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.tick() ?? false
            }
        }
        // A click or a key ends it at once.
        let click = gtk_gesture_click_new()!
        onPressed(click) { [weak self] _, _ in
            MainActor.assumeIsolated { self?.skip() }
        }
        gtk_widget_add_controller(area, click.cast())
        let keys = gtk_event_controller_key_new()!
        onKeyPressed(keys) { [weak self] _ in
            MainActor.assumeIsolated { self?.skip() }
            return true
        }
        gtk_widget_add_controller(area, keys)
        keepAlive(self, with: area)
    }

    /// The first screen can be shown now.
    func becameReady() {
        ready = true
    }

    /// Something came in that should not be kept waiting, such as a show link, or the person clicked.
    func skip() {
        skipped = true
    }

    private var time: Double {
        heldAt ?? (monotonicSeconds() - began)
    }

    private func tick() -> Bool {
        let now = time
        if heldAt == nil, leavingSince == nil, ready, skipped || now >= motion.length {
            leavingSince = monotonicSeconds()
        }
        if let leavingSince, monotonicSeconds() - leavingSince >= motion.leave {
            finished()
            return false
        }
        if heldAt == nil {
            gtk_widget_queue_draw(area)
        }
        return true
    }

    /// The stage is a square in the middle, no larger than is comfortable in a large window.
    static func stageSide(width: Double, height: Double) -> Double {
        min(max(min(width, height) * 0.80, 200), 440)
    }

    private func draw(_ cr: OpaquePointer, _ width: Double, _ height: Double) {
        let t = time
        let side = Self.stageSide(width: width, height: height)
        let middle = (x: width / 2, y: height / 2 - side * 0.06)

        // The whole intro fades as it leaves, and the first screen shows through.
        var leaving = 0.0
        if let leavingSince {
            leaving = min(max((monotonicSeconds() - leavingSince) / motion.leave, 0), 1)
        }
        let whole = leaving > 0
        if whole {
            cairo_push_group(cr)
        }
        IntroPainter.paint(cr, width: width, height: height, middle: middle, side: side, motion: motion, t: t)
        drawName(cr, middle: middle, side: side, t: t)
        if whole {
            cairo_pop_group_to_source(cr)
            // Eased in and out.
            let eased = leaving < 0.5 ? 2 * leaving * leaving : 1 - pow(-2 * leaving + 2, 2) / 2
            cairo_paint_with_alpha(cr, 1 - eased)
        }
    }

    private func drawName(_ cr: OpaquePointer, middle: (x: Double, y: Double), side: Double, t: Double) {
        let opacity = motion.nameOpacity(t)
        guard opacity > 0, let layout = gtk_widget_create_pango_layout(area, "Light of Huedot") else { return }
        defer { g_object_unref(layout.raw) }
        // The desktop's own font, heavier and at the size the stage asks for.
        let font = pango_font_description_copy(pango_context_get_font_description(pango_layout_get_context(layout)))
        pango_font_description_set_weight(font, PANGO_WEIGHT_SEMIBOLD)
        pango_font_description_set_absolute_size(font, max(side * 0.105, 20) * Double(PANGO_SCALE))
        pango_layout_set_font_description(layout, font)
        pango_font_description_free(font)
        var textWidth: Int32 = 0
        var textHeight: Int32 = 0
        pango_layout_get_pixel_size(layout, &textWidth, &textHeight)
        cairo_move_to(cr, middle.x - Double(textWidth) / 2, middle.y + side * (0.60 + motion.nameRise(t)) - Double(textHeight) / 2)
        cairo_set_source_rgba(cr, 1, 1, 1, 0.94 * opacity)
        pango_cairo_show_layout(cr, layout)
    }
}

/// Draws the intro's scene, y growing downwards. Each step is the one of the same name in the iOS app's
/// `IntroPainter`, which draws with Core Graphics.
enum IntroPainter {
    private typealias Stop = (at: Double, r: Double, g: Double, b: Double, a: Double)

    private static func stop(_ at: Double, _ r: Double, _ g: Double, _ b: Double, _ a: Double = 1) -> Stop {
        (at, r / 255, g / 255, b / 255, a)
    }

    /// A radial gradient from a point out to `radius` around `end`. Core Graphics draws nothing outside a
    /// gradient unless told to; Cairo carries the last colour on, so that is switched off unless `carriesOn`.
    private static func radial(
        from start: (x: Double, y: Double), to end: (x: Double, y: Double), radius: Double, _ stops: [Stop], carriesOn: Bool = false
    ) -> OpaquePointer {
        let pattern = cairo_pattern_create_radial(start.x, start.y, 0, end.x, end.y, radius)!
        for stop in stops {
            cairo_pattern_add_color_stop_rgba(pattern, stop.at, stop.r, stop.g, stop.b, stop.a)
        }
        cairo_pattern_set_extend(pattern, carriesOn ? CAIRO_EXTEND_PAD : CAIRO_EXTEND_NONE)
        return pattern
    }

    private static func paint(_ cr: OpaquePointer, _ pattern: OpaquePointer, alpha: Double = 1) {
        cairo_set_source(cr, pattern)
        cairo_paint_with_alpha(cr, alpha)
        cairo_pattern_destroy(pattern)
    }

    static func paint(
        _ cr: OpaquePointer, width: Double, height: Double, middle: (x: Double, y: Double), side: Double, motion: IntroMotion, t: Double
    ) {
        // The field: near black, with a little indigo in the middle.
        cairo_set_source_rgb(cr, 8 / 255, 9 / 255, 18 / 255)
        cairo_paint(cr)
        let reach = max(width, height) * 0.78
        paint(cr, radial(from: middle, to: middle, radius: reach, [stop(0, 34, 36, 84), stop(0.5, 17, 19, 42), stop(1, 8, 9, 18)]))

        let unit = side * IntroMotion.stageScale
        let amount = motion.glow(t)
        glow(cr, at: middle, radius: unit * 0.47, [
            stop(0, 255, 168, 60, 0.66 * amount), stop(0.46, 255, 150, 48, 0.42 * amount),
            stop(0.72, 255, 128, 40, 0.10 * amount), stop(1, 255, 120, 30, 0),
        ])
        let placed = motion.placed(t)
        ring(cr, middle: middle, unit: unit, near: false, opacity: motion.ringOpacity(t))
        for item in placed where item.near < 0 {
            orb(cr, item, middle: middle, unit: unit)
        }
        ball(cr, at: middle, radius: unit * IntroMotion.sphereRadius * motion.sphereScale(t),
             stops: [stop(0, 255, 253, 240), stop(0.16, 255, 240, 178), stop(0.46, 255, 200, 84),
                     stop(0.76, 250, 148, 40), stop(0.93, 214, 100, 24), stop(1, 160, 66, 18)],
             shine: 1, edge: (255, 214, 170, 0.34), alpha: motion.sphereOpacity(t))
        ring(cr, middle: middle, unit: unit, near: true, opacity: motion.ringOpacity(t))
        for item in placed where item.near >= 0 {
            orb(cr, item, middle: middle, unit: unit)
        }
    }

    /// Light that adds to what is under it.
    private static func glow(_ cr: OpaquePointer, at centre: (x: Double, y: Double), radius: Double, _ stops: [Stop], alpha: Double = 1) {
        cairo_save(cr)
        cairo_set_operator(cr, CAIRO_OPERATOR_ADD)
        paint(cr, radial(from: centre, to: centre, radius: radius, stops), alpha: alpha)
        cairo_restore(cr)
    }

    /// A lit ball: bright where the light falls (upper left), darker towards the far edge, a soft shine,
    /// and a thin lighter edge on the side away from the light.
    private static func ball(
        _ cr: OpaquePointer, at centre: (x: Double, y: Double), radius: Double, stops: [Stop], shine: Double,
        edge: (Double, Double, Double, Double), alpha: Double
    ) {
        guard radius > 0.5, alpha > 0 else { return }
        cairo_save(cr)
        cairo_arc(cr, centre.x, centre.y, radius, 0, 2 * Double.pi)
        cairo_clip(cr)
        paint(cr, radial(from: (centre.x - radius * 0.34, centre.y - radius * 0.38), to: centre, radius: radius, stops, carriesOn: true), alpha: alpha)
        let pushed = (x: centre.x - radius * 0.20, y: centre.y - radius * 0.22)
        paint(cr, radial(from: pushed, to: pushed, radius: radius * 1.26, [
            stop(0, edge.0, edge.1, edge.2, 0), stop(0.86, edge.0, edge.1, edge.2, 0), stop(1, edge.0, edge.1, edge.2, edge.3),
        ]), alpha: alpha)
        cairo_translate(cr, centre.x - radius * 0.36, centre.y - radius * 0.44)
        cairo_rotate(cr, -40 * Double.pi / 180)
        cairo_scale(cr, 1, 0.62)
        paint(cr, radial(from: (0, 0), to: (0, 0), radius: radius * 0.42, [
            stop(0, 255, 255, 255, shine), stop(0.45, 255, 255, 255, shine * 0.35), stop(1, 255, 255, 255, 0),
        ]), alpha: alpha)
        cairo_restore(cr)
    }

    /// One half of the ring: one shape, thicker and brighter where it is nearer.
    private static func ring(_ cr: OpaquePointer, middle: (x: Double, y: Double), unit: Double, near: Bool, opacity: Double) {
        guard opacity > 0 else { return }
        let across = IntroMotion.ringAcross * unit, along = IntroMotion.ringAlong * unit
        var outer: [(Double, Double)] = [], inner: [(Double, Double)] = []
        let steps = 120
        for step in 0...steps {
            // In the ring's own frame, y upwards: the near half is the lower one.
            let angle = (near ? Double.pi : 0) + Double.pi * Double(step) / Double(steps)
            let point = (x: across * cos(angle), y: along * sin(angle))
            var normal = (x: along * cos(angle), y: across * sin(angle))
            let length = max(hypot(normal.x, normal.y), 0.0001)
            normal = (normal.x / length, normal.y / length)
            let half = unit * (0.0040 + 0.0062 * (1 - sin(angle)) / 2) / 2
            outer.append((point.x + normal.x * half, point.y + normal.y * half))
            inner.append((point.x - normal.x * half, point.y - normal.y * half))
        }
        cairo_save(cr)
        cairo_translate(cr, middle.x, middle.y)
        cairo_rotate(cr, -IntroMotion.ringRoll)
        cairo_scale(cr, 1, -1)
        cairo_new_path(cr)
        for (index, point) in (outer + inner.reversed()).enumerated() {
            if index == 0 {
                cairo_move_to(cr, point.0, point.1)
            } else {
                cairo_line_to(cr, point.0, point.1)
            }
        }
        cairo_close_path(cr)
        cairo_clip(cr)
        let gradient = cairo_pattern_create_linear(0, along, 0, -along)!
        cairo_pattern_add_color_stop_rgba(gradient, 0, 200 / 255, 206 / 255, 1, 0.16 * opacity)
        cairo_pattern_add_color_stop_rgba(gradient, 1, 206 / 255, 212 / 255, 1, 0.74 * opacity)
        cairo_pattern_set_extend(gradient, CAIRO_EXTEND_PAD)
        paint(cr, gradient)
        cairo_restore(cr)
    }

    private static func orb(_ cr: OpaquePointer, _ item: IntroMotion.Placed, middle: (x: Double, y: Double), unit: Double) {
        guard item.opacity > 0 else { return }
        let at = (x: middle.x + item.x * unit, y: middle.y - item.y * unit)
        let radius = item.radius * unit
        let far = item.near < 0
        let (r, g, b) = (item.orb.red, item.orb.green, item.orb.blue)
        func mix(_ value: Double, _ towards: Double, _ amount: Double) -> Double { value + (towards - value) * amount }
        glow(cr, at: at, radius: radius * 3.6, [
            stop(0, r, g, b, far ? 0.34 : 0.50), stop(0.4, r, g, b, far ? 0.12 : 0.18), stop(1, r, g, b, 0),
        ], alpha: item.opacity)
        ball(cr, at: at, radius: radius,
             stops: [stop(0, mix(r, 255, 0.72), mix(g, 255, 0.72), mix(b, 255, 0.72)), stop(0.34, r, g, b),
                     stop(1, mix(r, 0, 0.58), mix(g, 0, 0.58), mix(b, 0, 0.58))],
             shine: 0.85, edge: (210, 214, 255, 0.35), alpha: item.opacity)
    }
}
