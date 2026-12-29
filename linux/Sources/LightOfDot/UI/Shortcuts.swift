import CAdwaita
import Foundation

/// The app's keyboard shortcuts (spec/keyboard.md). There is no search field anywhere, so Control and F is not
/// among them. Escape, and Alt with the left arrow, go back; that is libadwaita's own.
enum Shortcut: CaseIterable {
    case settings, newShow, playOrStop, stopAll

    /// As GTK writes key combinations. The first one is shown.
    var keys: [String] {
        switch self {
        case .settings: ["<Control>comma"]
        case .newShow: ["<Control>n"]
        case .playOrStop: ["<Control>Return", "<Control>KP_Enter"]
        case .stopAll: ["<Control>period"]
        }
    }

    /// What a button that does the same says under the pointer: its name and the keys.
    func tooltip(_ title: String) -> String {
        var key: guint = 0
        var modifiers = GdkModifierType(rawValue: 0)
        guard gtk_accelerator_parse(keys[0], &key, &modifiers) != 0, let text = gtk_accelerator_get_label(key, modifiers) else { return title }
        defer { g_free(text) }
        return "\(title) (\(String(cString: text)))"
    }

    /// Listens for the shortcuts in a whole window, before anything in it does: in a field for text too,
    /// where GTK would take Control and the full stop for its emoji.
    @MainActor
    static func install(on window: Widget, _ handler: @escaping @MainActor (Shortcut) -> Bool) {
        let controller = gtk_shortcut_controller_new()!
        gtk_event_controller_set_propagation_phase(controller.cast(), GTK_PHASE_CAPTURE)
        for shortcut in allCases {
            for keys in shortcut.keys {
                addShortcut(controller.cast(), keys) {
                    MainActor.assumeIsolated { handler(shortcut) }
                }
            }
        }
        gtk_widget_add_controller(window, controller.cast())
    }
}
