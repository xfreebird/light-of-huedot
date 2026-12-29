import CAdwaita
import Foundation

/// The app's colours, light and dark: the same ones as in the other apps (`ios/LightOfDot/UI/Theme.swift`).
/// libadwaita draws the widgets; it is handed these colours in place of its own.
@MainActor
enum Theme {
    struct Colours {
        let background: UInt32
        let surface: UInt32
        let surfaceRaised: UInt32
        let text: UInt32
        /// How strong the second kind of text is, as a part of `text`.
        let secondary: Double
        let accent: UInt32
        let onAccent: UInt32
        let warning: UInt32
        let hairline: Double
        /// Behind the dots. Dark in both looks: light shows on dark.
        let stage: UInt32
    }

    static let dark = Colours(
        background: 0x0B0D17, surface: 0x151826, surfaceRaised: 0x1E2233, text: 0xFFFFFF, secondary: 0.7,
        accent: 0x8C9EFF, onAccent: 0x0B0D2B, warning: 0xFF8A65, hairline: 0.1, stage: 0x05060B
    )

    static let light = Colours(
        background: 0xF3F4FA, surface: 0xFFFFFF, surfaceRaised: 0xE9EBF5, text: 0x12142A, secondary: 0.66,
        accent: 0x3D4ED8, onAccent: 0xFFFFFF, warning: 0xA8340E, hairline: 0.12, stage: 0x0B0D17
    )

    static let cornerRadius = 20
    static let stageCornerRadius = 28

    static var isDark: Bool {
        adw_style_manager_get_dark(adw_style_manager_get_default()) != 0
    }

    static var colours: Colours {
        isDark ? dark : light
    }

    private static var provider: UnsafeMutablePointer<GtkCssProvider>?

    /// Hands the colours to GTK now and whenever the look changes between light and dark, or things stop or
    /// begin to move.
    static func install() {
        guard provider == nil, let display = gdk_display_get_default() else { return }
        let provider = gtk_css_provider_new()!
        self.provider = provider
        gtk_style_context_add_provider_for_display(display, provider.cast(), guint(GTK_STYLE_PROVIDER_PRIORITY_APPLICATION))
        load()
        onSignal(adw_style_manager_get_default()!, "notify::dark") { (_: UnsafeMutableRawPointer?) in
            load()
        }
        if let settings = gtk_settings_get_default() {
            onSignal(settings, "notify::gtk-enable-animations") { (_: UnsafeMutableRawPointer?) in
                load()
            }
        }
    }

    /// Light, dark, or as the desktop has it.
    static func apply(_ appearance: Appearance) {
        let scheme = switch appearance {
        case .system: ADW_COLOR_SCHEME_DEFAULT
        case .light: ADW_COLOR_SCHEME_FORCE_LIGHT
        case .dark: ADW_COLOR_SCHEME_FORCE_DARK
        }
        adw_style_manager_set_color_scheme(adw_style_manager_get_default(), scheme)
    }

    private static func load() {
        guard let provider else { return }
        gtk_css_provider_load_from_string(provider, css(colours, moves: animationsEnabled()))
    }

    static func hex(_ value: UInt32) -> String {
        String(format: "#%06X", value)
    }

    static func rgba(_ value: UInt32, _ alpha: Double) -> String {
        "rgba(\((value >> 16) & 0xFF), \((value >> 8) & 0xFF), \(value & 0xFF), \(alpha))"
    }

    /// How a tile answers the pointer (spec/tiles.md). With `moves` off nothing grows, sinks or casts a deeper
    /// shadow; the lighter edge is there at once.
    static let tileOver = 1.03
    static let tilePressed = 0.98
    static let tileMilliseconds = 150

    private static func tileMotion(_ c: Colours) -> String {
        """
        .huedot-grid .huedot-card {
          transition: transform \(tileMilliseconds)ms ease-out, box-shadow \(tileMilliseconds)ms ease-out, border-color \(tileMilliseconds)ms ease-out;
          box-shadow: 0 1px 2px rgba(0, 0, 0, 0.12);
        }
        .huedot-grid > flowboxchild:hover .huedot-card { transform: scale(\(tileOver)); box-shadow: 0 8px 20px rgba(0, 0, 0, 0.32); }
        .huedot-grid > flowboxchild:active .huedot-card { transform: scale(\(tilePressed)); box-shadow: 0 1px 2px rgba(0, 0, 0, 0.12); }
        """
    }

    static func css(_ c: Colours, moves: Bool = true) -> String {
        // libadwaita's own names for its colours: as CSS variables since 1.6, as named colours before.
        let named: [(String, String)] = [
            ("window_bg_color", hex(c.background)), ("window_fg_color", hex(c.text)),
            ("view_bg_color", hex(c.background)), ("view_fg_color", hex(c.text)),
            ("headerbar_bg_color", hex(c.background)), ("headerbar_fg_color", hex(c.text)),
            ("headerbar_backdrop_color", hex(c.background)), ("headerbar_shade_color", "rgba(0, 0, 0, 0)"),
            ("headerbar_border_color", hex(c.text)),
            ("card_bg_color", hex(c.surface)), ("card_fg_color", hex(c.text)),
            ("dialog_bg_color", hex(c.surface)), ("dialog_fg_color", hex(c.text)),
            ("popover_bg_color", hex(c.surfaceRaised)), ("popover_fg_color", hex(c.text)),
            ("sidebar_bg_color", hex(c.surface)), ("sidebar_fg_color", hex(c.text)),
            ("accent_bg_color", hex(c.accent)), ("accent_fg_color", hex(c.onAccent)), ("accent_color", hex(c.accent)),
            ("warning_color", hex(c.warning)),
        ]
        let defined = named.map { "@define-color \($0.0) \($0.1);" }.joined(separator: "\n")
        // An older GTK does not know variables and would complain about every one of them.
        var variables = ""
        if adw_get_major_version() > 1 || adw_get_minor_version() >= 6 {
            variables = ":root {\n" + named.map { "  --\($0.0.replacingOccurrences(of: "_", with: "-")): \($0.1);" }.joined(separator: "\n") + "\n}"
        }
        let secondary = rgba(c.text, c.secondary)
        let hairline = rgba(c.text, c.hairline)
        // The edge of a tile under the pointer, and of the one that has the keyboard's focus.
        let edge = rgba(c.text, 0.45)
        return """
        \(defined)
        \(variables)

        .huedot-secondary { color: \(secondary); }
        .huedot-hero-title { font-size: 2em; font-weight: 800; }
        .huedot-brand { font-size: 1.7em; font-weight: 800; }

        .huedot-grid > flowboxchild { padding: 0; border-radius: \(cornerRadius)px; outline-offset: 2px; outline-color: \(hex(c.accent)); }
        .huedot-card {
          background-color: \(hex(c.surface));
          border: 1px solid \(hairline);
          border-radius: \(cornerRadius)px;
          padding: 9px;
        }
        .huedot-card.huedot-action {
          background-color: transparent;
          border: 1.5px dashed \(rgba(c.accent, 0.7));
        }
        .huedot-grid > flowboxchild:hover .huedot-card:not(.huedot-playing), .huedot-grid > flowboxchild:focus-visible .huedot-card:not(.huedot-playing) { border-color: \(edge); }
        .huedot-card.huedot-playing { border: 2px solid \(hex(c.accent)); padding: 8px; }
        \(moves ? tileMotion(c) : "")
        .huedot-action-icon { color: \(hex(c.accent)); }
        .huedot-card-name { font-weight: 700; font-size: 1.05em; }
        .huedot-picture { border-radius: 13px; }

        .huedot-badge {
          background-color: \(hex(c.accent));
          color: \(hex(c.onAccent));
          border-radius: 999px;
          padding: 3px 10px;
          font-size: 0.8em;
          font-weight: 800;
        }
        .huedot-chip {
          background-color: \(hex(c.surfaceRaised));
          color: \(hex(c.text));
          border-radius: 999px;
          padding: 4px 16px;
          min-height: 30px;
          font-weight: 700;
        }
        .huedot-panel {
          background-color: \(hex(c.surface));
          border-radius: \(cornerRadius)px;
          padding: 18px;
        }
        .huedot-warning {
          background-color: \(rgba(c.warning, 0.14));
          color: \(hex(c.warning));
          border-radius: 16px;
          padding: 14px;
        }
        .huedot-banner {
          background-color: \(hex(c.surface));
          border: 1px solid \(rgba(c.warning, 0.55));
          border-radius: \(cornerRadius)px;
          padding: 14px;
        }
        .huedot-bar {
          background-color: \(hex(c.surfaceRaised));
          border: 1px solid \(hairline);
          border-radius: 28px;
          padding: 10px 14px;
        }
        .huedot-now-playing { padding: 4px 8px; }
        .huedot-rows { background: none; }
        .huedot-rows > row { border-radius: 12px; padding: 8px 10px; }
        .huedot-accent { color: \(hex(c.accent)); }
        .huedot-small { padding: 4px 16px; }
        .huedot-warning-text, .huedot-trouble .subtitle { color: \(hex(c.warning)); }
        .huedot-note { background-color: \(hex(c.surfaceRaised)); border-radius: 16px; padding: 14px; }
        .huedot-stage {
          background-color: \(hex(c.stage));
          border: 1px solid rgba(255, 255, 255, 0.1);
          border-radius: \(stageCornerRadius)px;
        }
        .huedot-stage-caption { color: rgba(255, 255, 255, 0.7); font-size: 0.9em; }
        .huedot-stage-chip {
          background-color: rgba(255, 255, 255, 0.12);
          color: #FFFFFF;
          border-radius: 999px;
          padding: 4px 12px;
          font-weight: 700;
          font-size: 0.9em;
        }
        .huedot-stage button { background-color: rgba(255, 255, 255, 0.14); color: #FFFFFF; }
        .huedot-stage button:hover { background-color: rgba(255, 255, 255, 0.22); }
        .huedot-play { min-height: 52px; border-radius: 26px; font-weight: 800; font-size: 1.1em; }
        .huedot-stop { background-color: \(hex(c.text)); color: \(hex(c.background)); }
        .huedot-step { border-radius: 12px; padding: 0; min-height: 0; min-width: 0; background: none; }
        .huedot-step-length { font-size: 0.85em; }
        .huedot-swatch { border-radius: 999px; padding: 0; min-height: 0; min-width: 0; background: none; box-shadow: none; }
        /* The ring in the text's colour: the chosen one already has a frame in the accent. */
        .huedot-step:focus-visible, .huedot-swatch:focus-visible { outline: 2px solid \(hex(c.text)); outline-offset: 2px; }
        .huedot-value { color: \(secondary); font-feature-settings: "tnum"; }
        .huedot-intro-hint { color: rgba(255, 255, 255, 0.7); }
        """
    }
}
