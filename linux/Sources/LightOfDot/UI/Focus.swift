import CAdwaita
import Foundation

// The keyboard's focus on screens that build parts of themselves again as things change (spec/keyboard.md:
// the focus is never lost). A widget that can have it is given a key, a word for what it stands for; when its
// part of the screen is built again, the focus goes to the widget with that key, or to the one that stands
// where it stood.

private let focusKeyName = "huedot-focus"

/// Says what a widget stands for, for `keepingFocus`.
func setFocusKey(_ widget: Widget, _ key: String) {
    g_object_set_data_full(widget.cast(), focusKeyName, strdup(key), { free($0) })
}

func focusKey(of widget: Widget) -> String? {
    g_object_get_data(widget.cast(), focusKeyName).map { String(cString: $0.assumingMemoryBound(to: CChar.self)) }
}

/// The widgets with a key under `root`, in the order they are read.
func widgetsWithFocusKey(in root: Widget) -> [Widget] {
    var found: [Widget] = []
    func look(_ widget: Widget) {
        if focusKey(of: widget) != nil { found.append(widget) }
        var child = gtk_widget_get_first_child(widget)
        while let next = child {
            look(next)
            child = gtk_widget_get_next_sibling(next)
        }
    }
    look(root)
    return found
}

/// The widget of the window that has the focus.
func focusedWidget(near widget: Widget) -> Widget? {
    gtk_widget_get_root(widget).flatMap { gtk_root_get_focus($0) }
}

func holdsFocus(_ container: Widget) -> Bool {
    guard let focus = focusedWidget(near: container) else { return false }
    return focus == container || gtk_widget_is_ancestor(focus, container) != 0
}

/// Runs `rebuild`, which replaces what is in `container`, and gives the focus back if it was in there:
/// to the widget with the same key, else to the one at the same place in the row, else to `otherwise`.
@MainActor
func keepingFocus(in container: Widget, otherwise: Widget? = nil, _ rebuild: () -> Void) {
    guard holdsFocus(container) else {
        rebuild()
        return
    }
    var keyed: Widget? = focusedWidget(near: container)
    while let widget = keyed, focusKey(of: widget) == nil {
        keyed = widget == container ? nil : gtk_widget_get_parent(widget)
    }
    let key = keyed.flatMap(focusKey(of:))
    let index = keyed.flatMap { widgetsWithFocusKey(in: container).firstIndex(of: $0) } ?? 0
    rebuild()
    // A place on the screen that was built before may have been given the focus back already.
    let now = widgetsWithFocusKey(in: container)
    let next = now.first { focusKey(of: $0) == key } ?? (now.isEmpty ? otherwise : now[min(index, now.count - 1)])
    if let next {
        gtk_widget_grab_focus(next)
    }
}
