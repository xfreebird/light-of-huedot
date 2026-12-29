import CAdwaita
import Foundation

/// Whether the intro is shown when the window opens.
enum IntroChoice: Equatable {
    case none
    case plays
    /// Held still at this many seconds, to look at one moment of it.
    case held(Double)
}

/// The app's one window. Which screens are open is the app's state (`model.phase`, `model.path`); the window
/// shows what that says and writes it back when the person goes back.
@MainActor
final class AppWindow {
    let window: Widget
    let model: AppModel
    /// Asked when the window is about to close. True keeps it from closing now.
    var onCloseRequest: () -> Bool = { false }

    private let overlay: Widget
    private let toasts: Widget
    private let navigation: Widget
    private var phaseShown: AppModel.Phase?
    /// What is open on top of the home screen, and the page of each.
    private var shown: [Route] = []
    private var pages: [Widget] = []
    private var home: Widget?
    private var syncing = false
    private var watchers: [Watcher] = []
    private var intro: IntroView?
    private var linkDialog: LinkDialog?

    init(application: UnsafeMutablePointer<AdwApplication>, model: AppModel, intro choice: IntroChoice) {
        self.model = model
        window = adw_application_window_new(application.cast())
        gtk_window_set_title(window.cast(), "Light of Huedot")
        gtk_window_set_default_size(window.cast(), 1_120, 780)
        gtk_widget_set_size_request(window, 360, 420)

        navigation = adw_navigation_view_new()
        toasts = adw_toast_overlay_new()
        adw_toast_overlay_set_child(toasts.cast(), navigation)
        overlay = gtk_overlay_new()
        gtk_overlay_set_child(overlay.cast(), toasts)
        adw_application_window_set_content(window.cast(), overlay)

        if choice != .none {
            var held: Double?
            if case .held(let seconds) = choice {
                held = seconds
            }
            let intro = IntroView(heldAt: held) { [weak self] in
                self?.removeIntro()
            }
            self.intro = intro
            gtk_overlay_add_overlay(overlay.cast(), intro.area)
            gtk_widget_grab_focus(intro.area)
        }

        onSignal(navigation, "popped") { [weak self] (page: UnsafeMutableRawPointer?) in
            MainActor.assumeIsolated {
                self?.popped(page)
            }
        }
        onSignalBool(window, "close-request") { [weak self] in
            MainActor.assumeIsolated {
                self?.onCloseRequest() ?? false
            }
        }

        watchers.append(Watcher { [weak self] in self?.syncNavigation() })
        watchers.append(Watcher { [weak self] in self?.syncLinkDialog() })
        watchers.append(Watcher { [weak self] in self?.showNotice() })
        watchers.append(Watcher { [weak self] in self?.showTitle() })
        Shortcut.install(on: window) { [weak self] in self?.press($0) ?? false }
    }

    // MARK: - The keyboard

    /// A shortcut was pressed. False hands the keys on to whatever has the focus.
    private func press(_ shortcut: Shortcut) -> Bool {
        guard phaseShown == .ready, intro == nil else { return false }
        if shortcut == .stopAll {
            model.stopAll()
            return true
        }
        // A question or the sheet for a link is answered first, and a show that is being made is saved or
        // left with its own buttons.
        guard linkDialog == nil, adw_application_window_get_visible_dialog(window.cast()) == nil else { return false }
        if case .editor = shown.last { return false }
        switch shortcut {
        case .settings:
            // Over the settings there can be the screens that add a bridge: back to them, not a second time.
            if let open = model.path.lastIndex(of: .settings) {
                model.path = Array(model.path.prefix(through: open))
            } else {
                model.path.append(.settings)
            }
        case .newShow:
            model.path.append(.editor(nil))
        case .playOrStop:
            guard let page = pages.last, let show = owner(of: page) as? ShowPage else { return false }
            show.playOrStop()
        case .stopAll:
            break
        }
        return true
    }

    /// The window's title says what plays, for the lists of windows of the desktop: the show started last
    /// and its place, with the number of the others (spec/rooms.md, section 4).
    private func showTitle() {
        guard let last = model.sessions.last else {
            gtk_window_set_title(window.cast(), "Light of Huedot")
            return
        }
        let others = model.sessions.count - 1
        let place = others > 0 ? L10n.playingPlaceAndOthers(place: last.place.name, count: others) : last.place.name
        gtk_window_set_title(window.cast(), L10n.commonTwoParts(first: last.show.name, second: place) + " – Light of Huedot")
    }

    // MARK: - The intro

    /// The first screen is loaded; the intro may give way to it when it is through.
    func firstScreenIsReady() {
        intro?.becameReady()
    }

    /// Something came in that is not to be kept waiting.
    func endIntro() {
        intro?.skip()
    }

    private func removeIntro() {
        guard let intro else { return }
        self.intro = nil
        gtk_overlay_remove_overlay(overlay.cast(), intro.area)
    }

    // MARK: - Screens

    private func rootPage(for phase: AppModel.Phase) -> Widget {
        switch phase {
        case .launching:
            return adw_navigation_page_new(vbox(), "Light of Huedot").widget
        case .onboarding:
            return ConnectPage(host: self).page
        case .ready:
            return HomePage(host: self).page
        }
    }

    private func page(for route: Route) -> Widget {
        switch route {
        case .show(let id):
            return ShowPage(host: self, showID: id).page
        case .settings:
            return SettingsPage(host: self).page
        case .editor(let id):
            return EditorPage(host: self, showID: id).page
        case .addBridge:
            return ConnectPage(host: self, isAdding: true).page
        case .pair(let bridge):
            return PairPage(host: self, bridge: bridge).page
        case .assistant:
            // The Linux app has no assistant; nothing in it opens this.
            return adw_navigation_page_new(vbox(), "").widget
        }
    }

    private func replace(_ stack: [Widget]) {
        var list: [UnsafeMutablePointer<AdwNavigationPage>?] = stack.map { $0.cast() }
        adw_navigation_view_replace(navigation.cast(), &list, Int32(list.count))
    }

    /// Opens a screen that is not part of the app's state: the one that waits for the bridge's button.
    func push(_ page: Widget) {
        adw_navigation_view_push(navigation.cast(), page.cast())
    }

    func pop() {
        adw_navigation_view_pop(navigation.cast())
    }

    private func syncNavigation() {
        let phase = model.phase
        // A show that is gone has no screen.
        let path = model.path.filter { route in
            if case .show(let id) = route {
                return model.show(id: id) != nil
            }
            return route != .assistant
        }
        syncing = true
        defer { syncing = false }

        if phase != phaseShown {
            phaseShown = phase
            let root = rootPage(for: phase)
            home = phase == .ready ? root : nil
            shown = phase == .ready ? path : []
            pages = shown.map(page(for:))
            replace([root] + pages)
            return
        }
        guard phase == .ready, path != shown, let home else { return }

        if path.count < shown.count, Array(shown.prefix(path.count)) == path {
            let target = path.isEmpty ? home : pages[path.count - 1]
            adw_navigation_view_pop_to_page(navigation.cast(), target.cast())
            pages = Array(pages.prefix(path.count))
        } else if path.count > shown.count, Array(path.prefix(shown.count)) == shown {
            for route in path[shown.count...] {
                let next = page(for: route)
                pages.append(next)
                adw_navigation_view_push(navigation.cast(), next.cast())
            }
        } else {
            pages = path.map(page(for:))
            replace([home] + pages)
        }
        shown = path
    }

    /// The person went back, with the button, a key or a swipe.
    private func popped(_ page: UnsafeMutableRawPointer?) {
        guard !syncing, phaseShown == .ready, let page, let index = pages.firstIndex(where: { $0.raw == page }) else { return }
        pages = Array(pages.prefix(index))
        shown = Array(shown.prefix(index))
        if model.path != shown {
            model.path = shown
        }
    }

    // MARK: - Messages and questions

    func toast(_ text: String) {
        let toast = adw_toast_new(text)
        adw_toast_set_timeout(toast, 4)
        adw_toast_overlay_add_toast(toasts.cast(), toast)
    }

    /// Asks before something that cannot be taken back.
    func confirm(title: String, message: String?, confirm: String, cancel: String = L10n.commonCancel, destructive: Bool = true, action: @escaping () -> Void) {
        let dialog = adw_alert_dialog_new(title, message)!
        adw_alert_dialog_add_response(dialog.cast(), "cancel", cancel)
        adw_alert_dialog_add_response(dialog.cast(), "confirm", confirm)
        adw_alert_dialog_set_response_appearance(dialog.cast(), "confirm", destructive ? ADW_RESPONSE_DESTRUCTIVE : ADW_RESPONSE_SUGGESTED)
        adw_alert_dialog_set_default_response(dialog.cast(), "cancel")
        adw_alert_dialog_set_close_response(dialog.cast(), "cancel")
        onSignal(dialog, "response") { (response: UnsafeMutableRawPointer?) in
            guard let response, String(cString: response.assumingMemoryBound(to: CChar.self)) == "confirm" else { return }
            action()
        }
        adw_dialog_present(dialog.cast(), window)
    }

    /// Copies a show's link, with a line that says what it is, and says so.
    func share(_ show: CustomShow) {
        guard let text = ShowLink.shareText(for: show) else { return }
        copyToClipboard(text)
        toast(L10n.shareCopied)
    }

    private func showNotice() {
        guard let notice = model.linkNotice else { return }
        toast(notice)
        model.linkNotice = nil
    }

    private func syncLinkDialog() {
        let entry = model.linkEntry
        if let entry {
            if let linkDialog {
                linkDialog.show(entry)
            } else {
                let dialog = LinkDialog(host: self, entry: entry) { [weak self] in
                    guard let self else { return }
                    self.linkDialog = nil
                    if self.model.linkEntry != nil {
                        self.model.linkEntry = nil
                    }
                    self.model.linkSheetClosed()
                }
                linkDialog = dialog
                dialog.present()
            }
        } else if let linkDialog {
            linkDialog.close()
        }
    }
}

/// A count of lights, or of dots in demo mode, where there are no lights.
func lightCount(_ count: Int, demo: Bool) -> String {
    demo ? L10n.countDots(count) : L10n.countLights(count)
}

/// Two panes: side by side in a wide window, one above the other in a narrow one.
///
/// - Parameters:
///   - inside: what goes between the panes and the page, such as something that scrolls them as one.
///   - narrow: called with true when they stack and with false when they are side by side again.
/// - Returns: the widget to put on the page, and the box that holds the two panes.
@MainActor
func twoPanes(
    _ first: Widget, _ second: Widget, spacing: Int32 = 24, stackBelow width: Int = 820,
    inside: (Widget) -> Widget = { $0 }, narrow: @escaping (Bool) -> Void = { _ in }
) -> (bin: Widget, box: Widget) {
    let box = hbox(spacing: spacing)
    append(box, first, second)
    let bin = adw_breakpoint_bin_new()!
    // The bin has to be told how small it may get; its child is then free to be laid out for any width.
    gtk_widget_set_size_request(bin, 340, 300)
    adw_breakpoint_bin_set_child(bin.cast(), inside(box))
    let breakpoint = adw_breakpoint_new(adw_breakpoint_condition_parse("max-width: \(width)sp"))!
    var vertical = GValue()
    g_value_init(&vertical, gtk_orientation_get_type())
    g_value_set_enum(&vertical, gint(GTK_ORIENTATION_VERTICAL.rawValue))
    adw_breakpoint_add_setter(breakpoint, box.cast(), "orientation", &vertical)
    g_value_unset(&vertical)
    onSignal(breakpoint, "apply") { narrow(true) }
    onSignal(breakpoint, "unapply") { narrow(false) }
    adw_breakpoint_bin_add_breakpoint(bin.cast(), breakpoint)
    return (bin, box)
}

/// A slider with its name and its value in words above it, and optionally a strip of colour under it that
/// shows what the ends mean.
@MainActor
final class SliderRow {
    let root: Widget
    private let scale: Widget
    private let valueLabel: Widget
    private var legend: Widget?
    private var legendColours: [RGB] = []
    private var quiet = false

    init(title: String, range: ClosedRange<Double>, step: Double, hasLegend: Bool = false, changed: @escaping (Double) -> Void) {
        root = vbox(spacing: 4)
        let heading = hbox(spacing: 8)
        let name = label(title)
        gtk_widget_set_hexpand(name, 1)
        valueLabel = label("", "huedot-value")
        append(heading, name, valueLabel)
        scale = gtk_scale_new_with_range(GTK_ORIENTATION_HORIZONTAL, range.lowerBound, range.upperBound, step)
        gtk_scale_set_draw_value(scale.cast(), 0)
        gtk_widget_set_hexpand(scale, 1)
        setAccessibleLabel(scale, title)
        append(root, heading, scale)
        if hasLegend {
            let strip = Samples.area(width: 40, height: 8) { [weak self] cr, width, height in
                MainActor.assumeIsolated {
                    Samples.strip(cr, width, height, self?.legendColours ?? [])
                }
            }
            gtk_widget_set_hexpand(strip, 1)
            setMargins(strip, start: 10, end: 10)
            legend = strip
            append(root, strip)
        }
        onSignal(scale, "value-changed") { [weak self] in
            MainActor.assumeIsolated {
                guard let self, !self.quiet else { return }
                changed(gtk_range_get_value(self.scale.cast()))
            }
        }
        keepAlive(self, with: root)
    }

    /// Shows a value without reporting it as a change.
    func set(_ value: Double, text: String, legend colours: [RGB] = []) {
        quiet = true
        if abs(gtk_range_get_value(scale.cast()) - value) > 0.000_001 {
            gtk_range_set_value(scale.cast(), value)
        }
        quiet = false
        setText(valueLabel, text)
        if let legend, colours != legendColours {
            legendColours = colours
            gtk_widget_queue_draw(legend)
        }
    }
}
