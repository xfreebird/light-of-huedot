import CAdwaita
import CHuedot
import Foundation

// What the app draws itself, with Cairo: the dots that stand for lights, the pictures of the shows, and
// the small colour samples of the editor.

func setSource(_ cr: OpaquePointer, _ rgb: RGB, _ alpha: Double = 1) {
    cairo_set_source_rgba(cr, rgb.r, rgb.g, rgb.b, alpha)
}

func roundedRectangle(_ cr: OpaquePointer, x: Double, y: Double, width: Double, height: Double, radius: Double) {
    let r = max(0, min(radius, min(width, height) / 2))
    cairo_new_sub_path(cr)
    cairo_arc(cr, x + width - r, y + r, r, -Double.pi / 2, 0)
    cairo_arc(cr, x + width - r, y + height - r, r, 0, Double.pi / 2)
    cairo_arc(cr, x + r, y + height - r, r, Double.pi / 2, Double.pi)
    cairo_arc(cr, x + r, y + r, r, Double.pi, Double.pi * 1.5)
    cairo_close_path(cr)
}

/// Seconds on the clock GTK's frames are timed by.
func monotonicSeconds() -> Double {
    Double(g_get_monotonic_time()) / 1_000_000
}

// MARK: - The dots

/// One glowing dot per light, each fading to its next colour in the time the lamp takes.
/// The sizes and the glow are those of `ios/LightOfDot/UI/DotField.swift`.
@MainActor
final class DotFieldView {
    let area: Widget
    /// Above 1 the dots may grow past their usual size, for stages with room to spare.
    var scale = 1.0 {
        didSet { gtk_widget_queue_draw(area) }
    }

    private struct Look {
        var r: Double, g: Double, b: Double
        var level: Double

        init(_ state: DotState) {
            r = state.color.r
            g = state.color.g
            b = state.color.b
            level = state.brightness
        }

        func towards(_ other: Look, _ part: Double) -> Look {
            var mixed = self
            mixed.r += (other.r - r) * part
            mixed.g += (other.g - g) * part
            mixed.b += (other.b - b) * part
            mixed.level += (other.level - level) * part
            return mixed
        }
    }

    private struct Fading {
        var from: Look
        var to: Look
        var start: Double
        var seconds: Double
        var revision: Int

        func look(at now: Double) -> Look {
            guard seconds > 0.001, now < start + seconds else { return to }
            let part = max(0, (now - start) / seconds)
            // Ease in and out, as the lamps themselves do.
            let eased = part < 0.5 ? 2 * part * part : 1 - pow(-2 * part + 2, 2) / 2
            return from.towards(to, eased)
        }

        func isMoving(at now: Double) -> Bool {
            now < start + seconds
        }
    }

    private var dots: [Fading] = []
    private var lastDrawn = 0.0
    /// True until the picture after the last movement has been drawn, so that the dots end where they belong.
    private var settling = false

    init(minimumHeight: Int32 = 120) {
        area = gtk_drawing_area_new()
        gtk_widget_set_hexpand(area, 1)
        gtk_drawing_area_set_content_height(area.cast(), minimumHeight)
        setDrawFunc(area) { [weak self] cr, width, height in
            MainActor.assumeIsolated {
                self?.draw(cr, width, height)
            }
        }
        // While a dot is on its way to a colour the stage is drawn again, thirty times a second: a glide
        // of a lamp needs no more, and every picture costs where there is no graphics card.
        onTick(area) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return false }
                let now = monotonicSeconds()
                if now - self.lastDrawn >= 1.0 / 31, self.dots.contains(where: { $0.isMoving(at: now) }) || self.settling {
                    self.settling = self.dots.contains(where: { $0.isMoving(at: now) })
                    self.lastDrawn = now
                    gtk_widget_queue_draw(self.area)
                }
                return true
            }
        }
        keepAlive(self, with: area)
    }

    /// Where the dots are heading now. A dot whose `revision` is new starts from what it shows at this moment.
    func show(_ visuals: [DotVisual]) {
        let now = monotonicSeconds()
        var next: [Fading] = []
        next.reserveCapacity(visuals.count)
        for (index, visual) in visuals.enumerated() {
            let target = Look(visual.state)
            if index < dots.count, dots.count == visuals.count {
                let old = dots[index]
                if old.revision == visual.revision, old.to.level == target.level, old.to.r == target.r, old.to.g == target.g, old.to.b == target.b {
                    next.append(old)
                } else {
                    let moves = animationsEnabled() ? visual.transitionMs / 1_000 : 0
                    next.append(Fading(from: old.look(at: now), to: target, start: now, seconds: moves, revision: visual.revision))
                }
            } else {
                next.append(Fading(from: target, to: target, start: now, seconds: 0, revision: visual.revision))
            }
        }
        dots = next
        gtk_widget_queue_draw(area)
    }

    static func columns(for count: Int) -> Int {
        switch count {
        case ...1: return 1
        case 2...4: return count
        case 5...8: return 4
        case 9...15: return 5
        case 16...24: return 6
        default: return 8
        }
    }

    static func spacing(for count: Int) -> Double {
        count > 15 ? 12 : 18
    }

    static func maxDotSize(for count: Int) -> Double {
        switch count {
        case ...4: return 96
        case 5...8: return 84
        case 9...15: return 70
        default: return 56
        }
    }

    private func draw(_ cr: OpaquePointer, _ width: Double, _ height: Double) {
        let count = dots.count
        guard count > 0 else { return }
        let columns = Self.columns(for: count)
        let rows = Int((Double(count) / Double(columns)).rounded(.up))
        let gap = Self.spacing(for: count)
        // The glow reaches past a dot; the margin keeps it on the stage.
        let margin = 26.0
        let widest = Double(columns) * Self.maxDotSize(for: count) * scale
        let across = min(widest, width - margin * 2)
        let down = height - margin * 2
        var size = (across - gap * Double(columns - 1)) / Double(columns)
        size = min(size, (down - gap * Double(rows - 1)) / Double(rows), Self.maxDotSize(for: count) * scale)
        guard size > 2 else { return }
        let gridWidth = size * Double(columns) + gap * Double(columns - 1)
        let gridHeight = size * Double(rows) + gap * Double(rows - 1)
        let left = (width - gridWidth) / 2
        let top = (height - gridHeight) / 2
        let now = monotonicSeconds()

        for (index, dot) in dots.enumerated() {
            let row = index / columns
            let column = index % columns
            // A last row that is not full is centred.
            let inRow = row == rows - 1 ? count - row * columns : columns
            let rowLeft = left + (gridWidth - (size * Double(inRow) + gap * Double(inRow - 1))) / 2
            let cx = rowLeft + Double(column) * (size + gap) + size / 2
            let cy = top + Double(row) * (size + gap) + size / 2
            drawDot(cr, dot.look(at: now), cx: cx, cy: cy, radius: size / 2)
        }
    }

    private func drawDot(_ cr: OpaquePointer, _ look: Look, cx: Double, cy: Double, radius: Double) {
        let level = min(max(look.level, 0), 1)
        // The light it throws: strongest at the dot's edge, gone a little way out.
        if level > 0.001 {
            let reach = radius + (4 + 20 * level) * 1.6
            let glow = cairo_pattern_create_radial(cx, cy, radius * 0.6, cx, cy, reach)
            cairo_pattern_add_color_stop_rgba(glow, 0, look.r, look.g, look.b, 0.55 * level)
            cairo_pattern_add_color_stop_rgba(glow, 0.45, look.r, look.g, look.b, 0.22 * level)
            cairo_pattern_add_color_stop_rgba(glow, 1, look.r, look.g, look.b, 0)
            cairo_set_source(cr, glow)
            cairo_arc(cr, cx, cy, reach, 0, 2 * Double.pi)
            cairo_fill(cr)
            cairo_pattern_destroy(glow)
        }
        cairo_arc(cr, cx, cy, radius, 0, 2 * Double.pi)
        cairo_set_source_rgba(cr, look.r, look.g, look.b, level <= 0.001 ? 0.08 : 0.25 + 0.75 * pow(level, 0.6))
        cairo_fill_preserve(cr)
        cairo_set_source_rgba(cr, 1, 1, 1, 0.14)
        cairo_set_line_width(cr, 1)
        cairo_stroke(cr)
    }
}

/// The stage: the dots on their dark field, with a line of words under them and room for more on top.
@MainActor
final class StageView {
    let root: Widget
    let field: DotFieldView
    private let caption: Widget
    private let overlay: Widget

    init(minimumHeight: Int32) {
        field = DotFieldView(minimumHeight: minimumHeight)
        gtk_widget_set_vexpand(field.area, 1)
        caption = label("", "huedot-stage-caption", centred: true)
        gtk_widget_set_halign(caption, GTK_ALIGN_CENTER)
        gtk_widget_set_valign(caption, GTK_ALIGN_END)
        setMargins(caption, bottom: 14)
        // The words do not take the clicks meant for what is under them.
        gtk_widget_set_can_target(caption, 0)

        overlay = gtk_overlay_new()
        gtk_overlay_set_child(overlay.cast(), field.area)
        gtk_overlay_add_overlay(overlay.cast(), caption)
        addClasses(overlay, "huedot-stage")
        // The glow of a dot near the edge stays on the stage.
        gtk_widget_set_overflow(overlay, GTK_OVERFLOW_HIDDEN)
        root = overlay
    }

    func setCaption(_ text: String) {
        setText(caption, text)
        gtk_widget_set_visible(caption, text.trimmingCharacters(in: .whitespaces).isEmpty ? 0 : 1)
    }

    /// Puts a widget on the stage, in one of its corners.
    func add(_ widget: Widget, horizontal: GtkAlign, vertical: GtkAlign) {
        gtk_widget_set_halign(widget, horizontal)
        gtk_widget_set_valign(widget, vertical)
        setMargins(widget, all: 12)
        gtk_overlay_add_overlay(overlay.cast(), widget)
    }
}

// MARK: - The pictures of the shows

/// The picture that stands for a show: a small scene drawn in the show's own colours, gently moving.
/// Always 3:2. The outlines are the shared ones (`IllustrationData`), drawn on their 120 × 80 canvas.
@MainActor
final class IllustrationView {
    static let canvasWidth = 120.0
    static let canvasHeight = 80.0

    /// The aspect widget; put this one into a layout.
    let root: Widget
    private let area: Widget
    private var showID: String
    private var palette: [RGB]
    private let cornerRadius: Double

    private struct Outline {
        let shape: IllustrationShape
        let commands: [VectorCommand]
    }

    /// Outlines are read from text once per drawing, not on every redraw.
    private static var built: [String: [Outline]] = [:]

    private static func outlines(for showID: String) -> [Outline] {
        let key = showID.hasPrefix(CustomShow.idPrefix) ? IllustrationData.customID : showID
        if let ready = built[key] {
            return ready
        }
        let outlines = IllustrationData.shapes(for: showID).map { Outline(shape: $0, commands: VectorPath.parse($0.path)) }
        built[key] = outlines
        return outlines
    }

    /// - Parameters:
    ///   - minimumWidth, naturalWidth: what the picture asks for across; its height follows.
    init(config: ShowConfig, minimumWidth: Int32, naturalWidth: Int32, cornerRadius: Double = 13) {
        showID = config.id
        palette = config.palette.isEmpty ? [RGB.white] : config.palette
        self.cornerRadius = cornerRadius
        area = gtk_drawing_area_new()
        root = huedot_aspect_new(Self.canvasWidth / Self.canvasHeight, minimumWidth, naturalWidth)
        huedot_aspect_set_child(root, area)
        // The picture is part of a card; clicks belong to the card.
        gtk_widget_set_can_target(root, 0)
        setDrawFunc(area) { [weak self] cr, width, height in
            MainActor.assumeIsolated {
                self?.draw(cr, width, height)
            }
        }
        IllustrationClock.shared.add(area)
        keepAlive(self, with: area)
    }

    func show(_ config: ShowConfig) {
        let colours = config.palette.isEmpty ? [RGB.white] : config.palette
        guard config.id != showID || colours != palette else { return }
        showID = config.id
        palette = colours
        gtk_widget_queue_draw(area)
    }

    private func colour(_ ink: Ink) -> (RGB, Double) {
        switch ink {
        case .palette(let index, let alpha):
            return (palette[index % palette.count], alpha)
        case .fixed(let hex, let alpha):
            return (RGB(hex: hex), alpha)
        }
    }

    private func draw(_ cr: OpaquePointer, _ width: Double, _ height: Double) {
        guard width > 1, height > 1 else { return }
        let time = IllustrationClock.shared.time

        roundedRectangle(cr, x: 0, y: 0, width: width, height: height, radius: cornerRadius)
        cairo_clip(cr)

        let top = RGB(hex: 0x0B0D17).mixed(with: palette[0], amount: 0.30)
        let bottom = RGB(hex: 0x07080F).mixed(with: palette[1 % palette.count], amount: 0.12)
        let backdrop = cairo_pattern_create_linear(0, 0, 0, height)
        cairo_pattern_add_color_stop_rgb(backdrop, 0, top.r, top.g, top.b)
        cairo_pattern_add_color_stop_rgb(backdrop, 1, bottom.r, bottom.g, bottom.b)
        cairo_set_source(cr, backdrop)
        cairo_paint(cr)
        cairo_pattern_destroy(backdrop)

        let scale = width / Self.canvasWidth
        cairo_scale(cr, scale, scale)
        cairo_set_line_cap(cr, CAIRO_LINE_CAP_ROUND)
        cairo_set_line_join(cr, CAIRO_LINE_JOIN_ROUND)

        for outline in Self.outlines(for: showID) {
            let shape = outline.shape
            cairo_save(cr)
            var opacity = 1.0
            if let motion = shape.motion {
                // Moved, then turned and grown around the movement's own point.
                let pose = motion.pose(at: time)
                cairo_translate(cr, pose.dx + motion.px, pose.dy + motion.py)
                cairo_rotate(cr, pose.degrees * Double.pi / 180)
                cairo_scale(cr, pose.scale, pose.scale)
                cairo_translate(cr, -motion.px, -motion.py)
                opacity = min(max(pose.opacity, 0), 1)
            }
            // An outline that is both filled and stroked fades as one thing, not as two that show through.
            let grouped = opacity < 0.999 && shape.fill != nil && shape.stroke != nil
            if grouped {
                cairo_push_group(cr)
            }
            let alpha = grouped ? 1 : opacity
            Self.trace(cr, outline.commands)
            if let fill = shape.fill {
                let (rgb, own) = colour(fill)
                setSource(cr, rgb, own * alpha)
                if shape.stroke != nil {
                    cairo_fill_preserve(cr)
                } else {
                    cairo_fill(cr)
                }
            }
            if let stroke = shape.stroke {
                let (rgb, own) = colour(stroke)
                setSource(cr, rgb, own * alpha)
                cairo_set_line_width(cr, shape.width)
                cairo_stroke(cr)
            }
            cairo_new_path(cr)
            if grouped {
                cairo_pop_group_to_source(cr)
                cairo_paint_with_alpha(cr, opacity)
            }
            cairo_restore(cr)
        }
    }

    private static func trace(_ cr: OpaquePointer, _ commands: [VectorCommand]) {
        cairo_new_path(cr)
        var x = 0.0, y = 0.0
        for command in commands {
            switch command {
            case .move(let toX, let toY):
                cairo_move_to(cr, toX, toY)
                (x, y) = (toX, toY)
            case .line(let toX, let toY):
                cairo_line_to(cr, toX, toY)
                (x, y) = (toX, toY)
            case .quad(let cx, let cy, let toX, let toY):
                // Cairo has cubic curves only; this is the same curve.
                cairo_curve_to(cr, x + 2 / 3 * (cx - x), y + 2 / 3 * (cy - y), toX + 2 / 3 * (cx - toX), toY + 2 / 3 * (cy - toY), toX, toY)
                (x, y) = (toX, toY)
            case .cubic(let c1x, let c1y, let c2x, let c2y, let toX, let toY):
                cairo_curve_to(cr, c1x, c1y, c2x, c2y, toX, toY)
                (x, y) = (toX, toY)
            case .close:
                cairo_close_path(cr)
            }
        }
    }
}

/// Moves the pictures that can be seen, twenty times a second: movement this slow needs no more, and every
/// picture is drawn by the processor.
///
/// A picture is drawn again only while somebody can look at it: its window is the one in use, nothing lies
/// over it, and it is not scrolled out of view. The others wait and go on from where they were. When the
/// desktop asks for less motion they all stand still, as they are at time 0.
@MainActor
final class IllustrationClock {
    static let shared = IllustrationClock()

    /// Seconds the pictures have been moving for. It stands still while none is drawn.
    private(set) var time = 0.0
    private var areas: [Widget] = []
    private var running = false
    private var lastTick: Double?

    func add(_ area: Widget) {
        areas.append(area)
        // The clock forgets a picture when its widget goes.
        onSignal(area, "destroy") { [weak self] in
            MainActor.assumeIsolated {
                self?.areas.removeAll { $0 == area }
            }
        }
        start()
    }

    private func start() {
        guard !running else { return }
        running = true
        every(milliseconds: 50) { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return false }
                guard !self.areas.isEmpty else {
                    self.running = false
                    return false
                }
                let now = monotonicSeconds()
                defer { self.lastTick = now }
                guard animationsEnabled() else {
                    if self.time != 0 {
                        self.time = 0
                        self.areas.forEach { gtk_widget_queue_draw($0) }
                    }
                    return true
                }
                let seen = self.areas.filter(Self.canBeSeen)
                guard !seen.isEmpty else { return true }
                // A pause, however long, is not movement that was missed.
                self.time += min(now - (self.lastTick ?? now), 0.15)
                seen.forEach { gtk_widget_queue_draw($0) }
                return true
            }
        }
    }

    private static func canBeSeen(_ area: Widget) -> Bool {
        guard gtk_widget_get_mapped(area) != 0, let root = gtk_widget_get_root(area) else { return false }
        guard gtk_window_is_active(root.cast()) != 0 else { return false }
        // A dialog lies over the window's own screens; a picture inside the dialog is not under it.
        if g_type_check_instance_is_a(root.cast(), adw_application_window_get_type()) != 0,
           let dialog = adw_application_window_get_visible_dialog(root.cast()),
           gtk_widget_is_ancestor(area, dialog.widget) == 0 {
            return false
        }
        // Scrolled out of view.
        if let scroller = gtk_widget_get_ancestor(area, gtk_scrolled_window_get_type()) {
            var bounds = graphene_rect_t()
            guard gtk_widget_compute_bounds(area, scroller, &bounds) != 0 else { return false }
            let height = Float(gtk_widget_get_height(scroller))
            return bounds.origin.y < height && bounds.origin.y + bounds.size.height > 0
        }
        return true
    }
}

// MARK: - Colour samples

/// A round colour sample, and a strip that runs from one colour to the next.
@MainActor
enum Samples {
    static let offSwatch = RGB(hex: 0x23273A)

    /// What a step's colour looks like as a sample: dimmer colours are darker.
    static func swatch(_ colour: StepColor) -> RGB {
        colour.isOff ? offSwatch : offSwatch.mixed(with: colour.rgb, amount: 0.15 + 0.85 * colour.brightness)
    }

    /// A drawing area that shows what `draw` paints; call `gtk_widget_queue_draw` on it when that changes.
    static func area(width: Int32, height: Int32, _ draw: @escaping (OpaquePointer, Double, Double) -> Void) -> Widget {
        let area = gtk_drawing_area_new()!
        gtk_drawing_area_set_content_width(area.cast(), width)
        gtk_drawing_area_set_content_height(area.cast(), height)
        setDrawFunc(area, draw)
        return area
    }

    static func circle(_ cr: OpaquePointer, _ width: Double, _ height: Double, _ rgb: RGB, ring: RGB? = nil) {
        let radius = min(width, height) / 2
        cairo_arc(cr, width / 2, height / 2, radius - (ring == nil ? 1 : 4), 0, 2 * Double.pi)
        setSource(cr, rgb)
        cairo_fill_preserve(cr)
        cairo_set_source_rgba(cr, 0.5, 0.5, 0.6, 0.45)
        cairo_set_line_width(cr, 1)
        cairo_stroke(cr)
        if let ring {
            cairo_arc(cr, width / 2, height / 2, radius - 1.5, 0, 2 * Double.pi)
            setSource(cr, ring)
            cairo_set_line_width(cr, 2.5)
            cairo_stroke(cr)
        }
    }

    static func strip(_ cr: OpaquePointer, _ width: Double, _ height: Double, _ colours: [RGB]) {
        guard colours.count > 1 else { return }
        let gradient = cairo_pattern_create_linear(0, 0, width, 0)
        for (index, colour) in colours.enumerated() {
            cairo_pattern_add_color_stop_rgb(gradient, Double(index) / Double(colours.count - 1), colour.r, colour.g, colour.b)
        }
        roundedRectangle(cr, x: 0, y: 0, width: width, height: height, radius: height / 2)
        cairo_set_source(cr, gradient)
        cairo_fill(cr)
        cairo_pattern_destroy(gradient)
    }
}
