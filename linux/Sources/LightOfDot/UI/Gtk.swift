import CAdwaita
import Foundation
import Observation

// Thin helpers over the C API of GTK 4 and libadwaita. Nothing here hides GTK: the screens still call the
// real C functions. These only fill what Swift's view of C leaves open: the cast macros, the
// g_signal_connect macro, closures as C callbacks.

typealias Widget = UnsafeMutablePointer<GtkWidget>

// MARK: - Pointers

/// A pointer to any GObject. Types whose struct GTK publishes come to Swift as `UnsafeMutablePointer<T>`,
/// the others as `OpaquePointer`; `cast()` gives whichever the function being called wants.
protocol GPointer {
    var raw: UnsafeMutableRawPointer { get }
}

extension UnsafeMutablePointer: GPointer {
    var raw: UnsafeMutableRawPointer { UnsafeMutableRawPointer(self) }
}

extension OpaquePointer: GPointer {
    var raw: UnsafeMutableRawPointer { UnsafeMutableRawPointer(self) }
}

extension UnsafeMutableRawPointer: GPointer {
    var raw: UnsafeMutableRawPointer { self }
}

extension GPointer {
    /// Like the C macros `GTK_BOX (widget)`: unchecked, the type comes from where it is used.
    func cast<T>(_: T.Type = T.self) -> UnsafeMutablePointer<T> { raw.assumingMemoryBound(to: T.self) }
    func cast() -> OpaquePointer { OpaquePointer(raw) }
    var widget: Widget { cast() }
}

// MARK: - Closures as C callbacks

/// Carries a Swift value through a `gpointer`.
final class Box<T> {
    let value: T
    init(_ value: T) { self.value = value }
}

private func retained<T>(_ value: T) -> gpointer {
    Unmanaged.passRetained(Box(value)).toOpaque()
}

private func unbox<T>(_ data: gpointer?, as _: T.Type = T.self) -> T {
    Unmanaged<Box<T>>.fromOpaque(data!).takeUnretainedValue().value
}

/// Drops the box when the handler or the source it belongs to goes away.
private let releaseClosure: GClosureNotify = { data, _ in
    if let data { Unmanaged<AnyObject>.fromOpaque(data).release() }
}

private let releaseData: GDestroyNotify = { data in
    if let data { Unmanaged<AnyObject>.fromOpaque(data).release() }
}

private func connectRaw(_ instance: GPointer, _ signal: String, _ thunk: GCallback, _ data: gpointer) -> gulong {
    g_signal_connect_data(instance.raw, signal, thunk, data, releaseClosure, GConnectFlags(rawValue: 0))
}

/// Signals with no argument of their own: `clicked`, `activate`, `closed`, `map`…
@discardableResult
func onSignal(_ instance: GPointer, _ signal: String, _ handler: @escaping () -> Void) -> gulong {
    let thunk: @convention(c) (gpointer?, gpointer?) -> Void = { _, data in
        unbox(data, as: (() -> Void).self)()
    }
    return connectRaw(instance, signal, unsafeBitCast(thunk, to: GCallback.self), retained(handler))
}

/// Signals with one pointer argument: `notify::…` (the property), `popped` (the page), `response` (its name).
@discardableResult
func onSignal(_ instance: GPointer, _ signal: String, _ handler: @escaping (UnsafeMutableRawPointer?) -> Void) -> gulong {
    let thunk: @convention(c) (gpointer?, gpointer?, gpointer?) -> Void = { _, argument, data in
        unbox(data, as: ((UnsafeMutableRawPointer?) -> Void).self)(argument)
    }
    return connectRaw(instance, signal, unsafeBitCast(thunk, to: GCallback.self), retained(handler))
}

/// Signals that answer yes or no and have no argument of their own: `close-request`.
@discardableResult
func onSignalBool(_ instance: GPointer, _ signal: String, _ handler: @escaping () -> Bool) -> gulong {
    let thunk: @convention(c) (gpointer?, gpointer?) -> gboolean = { _, data in
        unbox(data, as: (() -> Bool).self)() ? 1 : 0
    }
    return connectRaw(instance, signal, unsafeBitCast(thunk, to: GCallback.self), retained(handler))
}

/// `GtkEventControllerKey::key-pressed`: `gboolean (*)(controller, keyval, keycode, state, data)`.
@discardableResult
func onKeyPressed(_ controller: GPointer, _ handler: @escaping (_ key: UInt32) -> Bool) -> gulong {
    let thunk: @convention(c) (gpointer?, guint, guint, guint, gpointer?) -> gboolean = { _, key, _, _, data in
        unbox(data, as: ((UInt32) -> Bool).self)(key) ? 1 : 0
    }
    return connectRaw(controller, "key-pressed", unsafeBitCast(thunk, to: GCallback.self), retained(handler))
}

/// Adds a key combination, in the words of `gtk_accelerator_parse`, to a `GtkShortcutController`. The handler
/// says whether the keys were for it; if not they go on to whatever has the focus.
func addShortcut(_ controller: OpaquePointer, _ keys: String, _ handler: @escaping () -> Bool) {
    let action = gtk_callback_action_new({ _, _, data in
        unbox(data, as: (() -> Bool).self)() ? 1 : 0
    }, retained(handler), releaseData)
    gtk_shortcut_controller_add_shortcut(controller, gtk_shortcut_new(gtk_shortcut_trigger_parse_string(keys), action))
}

/// `GtkGestureClick::pressed`: `void (*)(gesture, n_press, x, y, data)`.
@discardableResult
func onPressed(_ gesture: GPointer, _ handler: @escaping (_ x: Double, _ y: Double) -> Void) -> gulong {
    let thunk: @convention(c) (gpointer?, gint, Double, Double, gpointer?) -> Void = { _, _, x, y, data in
        unbox(data, as: ((Double, Double) -> Void).self)(x, y)
    }
    return connectRaw(gesture, "pressed", unsafeBitCast(thunk, to: GCallback.self), retained(handler))
}

/// `GtkFlowBox::child-activated`: `void (*)(box, child, data)`; the handler gets the child's place in the box.
@discardableResult
func onChildActivated(_ box: GPointer, _ handler: @escaping (Int) -> Void) -> gulong {
    let thunk: @convention(c) (gpointer?, UnsafeMutablePointer<GtkFlowBoxChild>?, gpointer?) -> Void = { _, child, data in
        guard let child else { return }
        unbox(data, as: ((Int) -> Void).self)(Int(gtk_flow_box_child_get_index(child)))
    }
    return connectRaw(box, "child-activated", unsafeBitCast(thunk, to: GCallback.self), retained(handler))
}

/// `GApplication::open`: `void (*)(application, files, count, hint, data)`; the handler gets what was opened,
/// as it was written.
@discardableResult
func onOpen(_ application: GPointer, _ handler: @escaping ([String]) -> Void) -> gulong {
    let thunk: @convention(c) (gpointer?, UnsafeMutablePointer<OpaquePointer?>?, gint, UnsafePointer<gchar>?, gpointer?) -> Void = { _, files, count, _, data in
        var opened: [String] = []
        for index in 0..<Int(count) {
            guard let file = files?[index], let uri = g_file_get_uri(file) else { continue }
            opened.append(String(cString: uri))
            g_free(uri)
        }
        unbox(data, as: (([String]) -> Void).self)(opened)
    }
    return connectRaw(application, "open", unsafeBitCast(thunk, to: GCallback.self), retained(handler))
}

/// Draws a `GtkDrawingArea` with Cairo; sizes are in the widget's own units.
func setDrawFunc(_ area: Widget, _ draw: @escaping (_ cr: OpaquePointer, _ width: Double, _ height: Double) -> Void) {
    gtk_drawing_area_set_draw_func(area.cast(), { _, cr, width, height, data in
        guard let cr else { return }
        unbox(data, as: ((OpaquePointer, Double, Double) -> Void).self)(cr, Double(width), Double(height))
    }, retained(draw), releaseData)
}

/// Calls `tick` before every frame the widget is drawn in, with the frame's time in seconds, for as long as
/// the widget lives. Returning false ends it.
@discardableResult
func onTick(_ widget: Widget, _ tick: @escaping (_ seconds: Double) -> Bool) -> guint {
    gtk_widget_add_tick_callback(widget, { _, clock, data in
        let seconds = Double(gdk_frame_clock_get_frame_time(clock)) / 1_000_000
        return unbox(data, as: ((Double) -> Bool).self)(seconds) ? 1 : 0
    }, retained(tick), releaseData)
}

/// Runs `body` on the main loop every `milliseconds` until it returns false.
@discardableResult
func every(milliseconds: UInt32, _ body: @escaping () -> Bool) -> guint {
    g_timeout_add_full(G_PRIORITY_DEFAULT, milliseconds, { data in
        unbox(data, as: (() -> Bool).self)() ? 1 : 0
    }, retained(body), releaseData)
}

/// Runs `body` once on the main loop, after `milliseconds`.
func after(milliseconds: UInt32, _ body: @escaping () -> Void) {
    every(milliseconds: milliseconds) {
        body()
        return false
    }
}

/// Runs `body` on the main loop when the program is sent a Unix signal such as SIGTERM, every time.
func onUnixSignal(_ signal: Int32, _ body: @escaping () -> Void) {
    g_unix_signal_add_full(G_PRIORITY_DEFAULT, signal, { data in
        unbox(data, as: (() -> Void).self)()
        return 1
    }, retained(body), releaseData)
}

/// Runs `body` on the main loop as soon as it is idle. May be called from any thread.
func onMainLoop(_ body: @escaping () -> Void) {
    g_idle_add_full(G_PRIORITY_DEFAULT, { data in
        unbox(data, as: (() -> Void).self)()
        return 0
    }, retained(body), releaseData)
}

/// The Swift object `keepAlive` tied to a widget.
func owner(of widget: Widget, as key: String = "huedot-owner") -> AnyObject? {
    g_object_get_data(widget.cast(), key).map { Unmanaged<AnyObject>.fromOpaque($0).takeUnretainedValue() }
}

/// Ties a Swift object to a widget: it lives until the widget is destroyed.
func keepAlive(_ object: AnyObject, with widget: GPointer, as key: String = "huedot-owner") {
    g_object_set_data_full(widget.cast(), key, Unmanaged.passRetained(object).toOpaque(), releaseData)
}

// MARK: - Building blocks

func vbox(spacing: Int32 = 0) -> Widget {
    gtk_box_new(GTK_ORIENTATION_VERTICAL, spacing)
}

func hbox(spacing: Int32 = 0) -> Widget {
    gtk_box_new(GTK_ORIENTATION_HORIZONTAL, spacing)
}

func append(_ box: Widget, _ children: Widget...) {
    for child in children {
        gtk_box_append(box.cast(), child)
    }
}

func addClasses(_ widget: Widget, _ classes: String...) {
    for name in classes {
        gtk_widget_add_css_class(widget, name)
    }
}

func setClass(_ widget: Widget, _ name: String, _ on: Bool) {
    if on {
        gtk_widget_add_css_class(widget, name)
    } else {
        gtk_widget_remove_css_class(widget, name)
    }
}

func setMargins(_ widget: Widget, top: Int32 = 0, bottom: Int32 = 0, start: Int32 = 0, end: Int32 = 0) {
    gtk_widget_set_margin_top(widget, top)
    gtk_widget_set_margin_bottom(widget, bottom)
    gtk_widget_set_margin_start(widget, start)
    gtk_widget_set_margin_end(widget, end)
}

func setMargins(_ widget: Widget, all: Int32) {
    setMargins(widget, top: all, bottom: all, start: all, end: all)
}

/// A label that starts at the leading edge and wraps when `wraps`.
func label(_ text: String, _ classes: String..., wraps: Bool = false, centred: Bool = false) -> Widget {
    let label = gtk_label_new(text)!
    gtk_label_set_xalign(label.cast(), centred ? 0.5 : 0)
    if centred {
        gtk_label_set_justify(label.cast(), GTK_JUSTIFY_CENTER)
    }
    if wraps {
        gtk_label_set_wrap(label.cast(), 1)
        gtk_label_set_wrap_mode(label.cast(), PANGO_WRAP_WORD_CHAR)
        // A wrapping label otherwise asks for the width of its whole text.
        gtk_label_set_width_chars(label.cast(), 12)
        gtk_label_set_max_width_chars(label.cast(), 60)
    } else {
        gtk_label_set_ellipsize(label.cast(), PANGO_ELLIPSIZE_END)
    }
    for name in classes {
        gtk_widget_add_css_class(label, name)
    }
    return label
}

/// Text for the few places where libadwaita reads what it is given as markup, such as a group's title.
func escaped(_ text: String) -> String {
    guard let safe = g_markup_escape_text(text, -1) else { return "" }
    defer { g_free(safe) }
    return String(cString: safe)
}

func setText(_ label: Widget, _ text: String) {
    gtk_label_set_text(label.cast(), text)
}

func button(_ title: String, _ classes: String..., action: @escaping () -> Void) -> Widget {
    let button = gtk_button_new_with_label(title)!
    for name in classes {
        gtk_widget_add_css_class(button, name)
    }
    onSignal(button, "clicked", action)
    return button
}

/// A button that shows an icon; `title` is what a screen reader says and what the pointer is told.
func iconButton(_ icon: String, _ title: String, _ classes: String..., action: @escaping () -> Void) -> Widget {
    let button = gtk_button_new_from_icon_name(icon)!
    gtk_widget_set_tooltip_text(button, title)
    setAccessibleLabel(button, title)
    for name in classes {
        gtk_widget_add_css_class(button, name)
    }
    onSignal(button, "clicked", action)
    return button
}

/// A button with an icon before its words.
func iconTextButton(_ icon: String, _ title: String, _ classes: String..., action: @escaping () -> Void) -> Widget {
    let button = gtk_button_new()!
    let content = adw_button_content_new()!
    adw_button_content_set_icon_name(content.cast(), icon)
    adw_button_content_set_label(content.cast(), title)
    gtk_button_set_child(button.cast(), content)
    for name in classes {
        gtk_widget_add_css_class(button, name)
    }
    onSignal(button, "clicked", action)
    return button
}

/// Changes the icon and the words of a button made by `iconTextButton`.
func setIconText(_ button: Widget, icon: String, title: String) {
    guard let content = gtk_button_get_child(button.cast()) else { return }
    adw_button_content_set_icon_name(content.cast(), icon)
    adw_button_content_set_label(content.cast(), title)
}

/// What a screen reader calls a widget that shows no words. gtk_accessible_update_property() is variadic;
/// the same is said with a list of one.
func setAccessibleLabel(_ widget: Widget, _ text: String) {
    var property = [GTK_ACCESSIBLE_PROPERTY_LABEL]
    var value = GValue()
    g_value_init(&value, GType(16 << 2)) // G_TYPE_STRING
    g_value_set_string(&value, text)
    gtk_accessible_update_property_value(widget.cast(), 1, &property, &value)
    g_value_unset(&value)
}

/// A page that scrolls up and down, with its content kept to a comfortable width in the middle.
func scrolledPage(_ content: Widget, maximumWidth: Int32) -> Widget {
    let clamp = adw_clamp_new()!
    adw_clamp_set_maximum_size(clamp.cast(), maximumWidth)
    adw_clamp_set_tightening_threshold(clamp.cast(), maximumWidth)
    adw_clamp_set_child(clamp.cast(), content)
    return scrolled(clamp)
}

func scrolled(_ content: Widget) -> Widget {
    let scroller = gtk_scrolled_window_new()!
    gtk_scrolled_window_set_policy(scroller.cast(), GTK_POLICY_NEVER, GTK_POLICY_AUTOMATIC)
    gtk_scrolled_window_set_child(scroller.cast(), content)
    gtk_widget_set_vexpand(scroller, 1)
    return scroller
}

/// A navigation page: a bar with the title and the back button at the top, `content` below.
/// Returns the page and its bar, for the screens that put buttons there.
func navigationPage(title: String, content: Widget) -> (page: Widget, bar: Widget) {
    let view = adw_toolbar_view_new()!
    let bar = adw_header_bar_new()!
    adw_toolbar_view_add_top_bar(view.cast(), bar)
    adw_toolbar_view_set_content(view.cast(), content)
    let page = adw_navigation_page_new(view, title)!
    return (page.widget, bar)
}

/// Removes every child of a box or a flow box.
func removeChildren(_ container: Widget) {
    while let child = gtk_widget_get_first_child(container) {
        if g_type_check_instance_is_a(container.cast(), gtk_flow_box_get_type()) != 0 {
            gtk_flow_box_remove(container.cast(), child)
        } else if g_type_check_instance_is_a(container.cast(), gtk_list_box_get_type()) != 0 {
            gtk_list_box_remove(container.cast(), child)
        } else {
            gtk_box_remove(container.cast(), child)
        }
    }
}

/// Whether the desktop wants things to move. Off means: show the end, skip the way there.
func animationsEnabled() -> Bool {
    guard let settings = gtk_settings_get_default() else { return true }
    var value = GValue()
    g_value_init(&value, GType(5 << 2)) // G_TYPE_BOOLEAN
    g_object_get_property(settings.cast(), "gtk-enable-animations", &value)
    let enabled = g_value_get_boolean(&value) != 0
    g_value_unset(&value)
    return enabled
}

/// Sets a property that is yes or no.
func setProperty(_ object: GPointer, _ name: String, _ on: Bool) {
    var value = GValue()
    g_value_init(&value, GType(5 << 2)) // G_TYPE_BOOLEAN
    g_value_set_boolean(&value, on ? 1 : 0)
    g_object_set_property(object.cast(), name, &value)
    g_value_unset(&value)
}

/// Makes this program move things, or not, whatever the desktop says.
func setAnimationsEnabled(_ enabled: Bool) {
    guard let settings = gtk_settings_get_default() else { return }
    setProperty(settings, "gtk-enable-animations", enabled)
}

/// Puts text on the desktop's clipboard.
func copyToClipboard(_ text: String) {
    guard let display = gdk_display_get_default() else { return }
    gdk_clipboard_set_text(gdk_display_get_clipboard(display), text)
}

/// Reads text from the desktop's clipboard; nil when it holds none. The answer comes on the main loop.
func readClipboardText(_ done: @escaping (String?) -> Void) {
    guard let display = gdk_display_get_default() else {
        done(nil)
        return
    }
    gdk_clipboard_read_text_async(gdk_display_get_clipboard(display), nil, { source, result, data in
        let done = Unmanaged<Box<(String?) -> Void>>.fromOpaque(data!).takeRetainedValue().value
        guard let source, let text = gdk_clipboard_read_text_finish(OpaquePointer(source), result, nil) else {
            done(nil)
            return
        }
        done(String(cString: text))
        g_free(text)
    }, retained(done))
}

/// Lets the person pick an audio file with the desktop's own dialog; nil when they changed their mind. In a
/// sandbox this is what gives the app the one file. `kind` names the files that are offered.
func pickAudioFile(title: String, kind: String, over window: Widget, _ done: @escaping (URL?) -> Void) {
    let dialog = gtk_file_dialog_new()!
    gtk_file_dialog_set_title(dialog, title)
    let filter = gtk_file_filter_new()!
    gtk_file_filter_set_name(filter, kind)
    gtk_file_filter_add_mime_type(filter, "audio/*")
    gtk_file_dialog_set_default_filter(dialog, filter)
    g_object_unref(filter.raw)
    gtk_file_dialog_open(dialog, window.cast(), nil, { source, result, data in
        let done = Unmanaged<Box<(URL?) -> Void>>.fromOpaque(data!).takeRetainedValue().value
        guard let source, let file = gtk_file_dialog_open_finish(OpaquePointer(source), result, nil) else {
            done(nil)
            return
        }
        let path = g_file_get_path(file).map { String(cString: $0) }
        g_object_unref(file.raw)
        done(path.map { URL(fileURLWithPath: $0) })
    }, retained(done))
    g_object_unref(dialog.raw)
}

// MARK: - What the app's state looks like to a widget

/// Runs `body` now and again whenever something it read from the app's state has changed. The app's state
/// is observable the way SwiftUI wants it; this is the same for widgets that are set by hand.
@MainActor
final class Watcher {
    private var body: (() -> Void)?
    private var generation = 0

    init(_ body: @escaping () -> Void) {
        self.body = body
        run()
    }

    /// The widgets are gone; nothing is to be set any more.
    func cancel() {
        body = nil
    }

    /// Runs the body again now, for when it depends on something that is not part of the app's state.
    func again() {
        generation += 1
        run()
    }

    private func run() {
        guard let body else { return }
        let current = generation
        withObservationTracking(body) { [weak self] in
            // Called just before the change, on whatever thread makes it; the widgets are set after it, on the main one.
            onMainLoop {
                MainActor.assumeIsolated {
                    // A run that was asked for in the meantime has taken over the watching.
                    guard let self, self.generation == current else { return }
                    self.run()
                }
            }
        }
    }
}
