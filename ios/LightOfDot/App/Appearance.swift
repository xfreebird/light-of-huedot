#if canImport(SwiftUI)
import SwiftUI
#endif

/// Whether the app looks light, dark, or the way the device does. Chosen in Settings.
enum Appearance: String, CaseIterable, Identifiable, Sendable {
    /// Follows the device.
    case system
    case light
    case dark

    var id: String { rawValue }

    #if canImport(SwiftUI)
    /// Nil leaves the choice to the device.
    var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
    #endif

    var title: String {
        switch self {
        case .system: L10n.settingsAppearanceSystem
        case .light: L10n.settingsAppearanceLight
        case .dark: L10n.settingsAppearanceDark
        }
    }
}
