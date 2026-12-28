import SwiftUI
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

/// The colours of one appearance, as plain numbers so that tests can measure them.
struct ThemePalette: Equatable {
    /// The page.
    let background: RGB
    /// Cards and panels on the page.
    let surface: RGB
    /// Controls that sit on a card.
    let surfaceRaised: RGB
    let text: RGB
    /// How strongly quieter text is drawn, as a share of `text`.
    let secondaryOpacity: Double
    /// The tint: links, symbols, switches, what is selected, and the fill of the main button.
    let accent: RGB
    /// The label on something filled with the tint.
    let onAccent: RGB
    let warning: RGB
    /// How strongly thin outlines are drawn, as a share of `text`.
    let hairlineOpacity: Double

    static let dark = ThemePalette(
        background: RGB(hex: 0x0B0D17),
        surface: RGB(hex: 0x151826),
        surfaceRaised: RGB(hex: 0x1E2233),
        text: RGB(hex: 0xFFFFFF),
        secondaryOpacity: 0.7,
        accent: RGB(hex: 0x8C9EFF),
        onAccent: RGB(hex: 0x0B0D2B),
        warning: RGB(hex: 0xFF8A65),
        hairlineOpacity: 0.1
    )

    static let light = ThemePalette(
        background: RGB(hex: 0xF3F4FA),
        surface: RGB(hex: 0xFFFFFF),
        surfaceRaised: RGB(hex: 0xE9EBF5),
        text: RGB(hex: 0x12142A),
        secondaryOpacity: 0.66,
        accent: RGB(hex: 0x3D4ED8),
        onAccent: RGB(hex: 0xFFFFFF),
        warning: RGB(hex: 0xA8340E),
        hairlineOpacity: 0.12
    )

    /// Quieter text as it comes out on `backdrop`.
    func secondaryText(on backdrop: RGB) -> RGB {
        backdrop.mixed(with: text, amount: secondaryOpacity)
    }
}

extension RGB {
    /// Relative luminance as WCAG 2 defines it.
    var luminance: Double {
        func linear(_ c: Double) -> Double {
            c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(r) + 0.7152 * linear(g) + 0.0722 * linear(b)
    }

    /// The WCAG 2 contrast ratio between two colours, from 1 (the same) to 21 (black on white).
    func contrast(with other: RGB) -> Double {
        let lighter = max(luminance, other.luminance)
        let darker = min(luminance, other.luminance)
        return (lighter + 0.05) / (darker + 0.05)
    }
}

/// The app's colours. Each follows the appearance in use: the device's, or the one chosen in Settings.
enum Theme {
    #if os(visionOS)
    // A window on a Vision Pro is a pane of glass, and the app is drawn on it. In the dark look, which is
    // the device's own, the page lets the glass through, a card is a darker veil on it and a control on a
    // card a lighter one; text is white, as the system's is on glass. In the light look the page is frosted
    // nearly white, so that dark text reads on it whatever room is behind the window.
    static let background = Color(light: ThemePalette.light.background, dark: ThemePalette.dark.background, lightOpacity: 0.88, darkOpacity: 0)
    static let surface = Color(light: ThemePalette.light.surface, dark: RGB(hex: 0x000000), lightOpacity: 0.92, darkOpacity: 0.26)
    static let surfaceRaised = Color(light: ThemePalette.light.surfaceRaised, dark: RGB(hex: 0xFFFFFF), darkOpacity: 0.14)
    /// Behind what stays in place while the page moves under it, such as the play button in a narrow window.
    static let bar = Color(light: ThemePalette.light.background, dark: RGB(hex: 0x000000), lightOpacity: 0.94, darkOpacity: 0.5)
    #else
    static let background = Color(\.background)
    static let surface = Color(\.surface)
    static let surfaceRaised = Color(\.surfaceRaised)
    /// Behind what stays in place while the page moves under it, such as the play button on a phone.
    static let bar = background.opacity(0.94)
    #endif
    /// The label on something filled with the text colour: the page's colour, solid on every platform.
    static let onText = Color(\.background)
    static let text = Color(\.text)
    static let secondaryText = Color(\.text, opacity: \.secondaryOpacity)
    static let accent = Color(\.accent)
    static let onAccent = Color(\.onAccent)
    static let warning = Color(\.warning)
    static let hairline = Color(\.text, opacity: \.hairlineOpacity)

    /// The stage the lights are previewed on. Lights glow on dark, so it is dark in both appearances, and
    /// what is written on it keeps the colours of the dark appearance.
    static let stage = Color(light: RGB(hex: 0x0B0D17), dark: RGB(hex: 0x05060B))
    static let onStage = Color.white
    static let onStageSecondary = Color.white.opacity(ThemePalette.dark.secondaryOpacity)
    static let onStageAccent = Color(ThemePalette.dark.accent)
    static let stageControl = Color.white.opacity(0.12)
    static let stageHairline = Color.white.opacity(0.08)

    static let cornerRadius: CGFloat = 20
}

extension Color {
    init(_ rgb: RGB) {
        self.init(.sRGB, red: rgb.r, green: rgb.g, blue: rgb.b, opacity: 1)
    }

    /// One colour for a light page and one for a dark page.
    init(light: RGB, dark: RGB, lightOpacity: Double = 1, darkOpacity: Double = 1) {
        #if canImport(UIKit)
        self.init(uiColor: UIColor { traits in
            let isDark = traits.userInterfaceStyle == .dark
            let rgb = isDark ? dark : light
            return UIColor(red: rgb.r, green: rgb.g, blue: rgb.b, alpha: isDark ? darkOpacity : lightOpacity)
        })
        #else
        self.init(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            let rgb = isDark ? dark : light
            return NSColor(srgbRed: rgb.r, green: rgb.g, blue: rgb.b, alpha: isDark ? darkOpacity : lightOpacity)
        })
        #endif
    }

    /// A colour of the palette, taken from the light or the dark one as the appearance asks.
    fileprivate init(_ colour: KeyPath<ThemePalette, RGB>, opacity: KeyPath<ThemePalette, Double>? = nil) {
        self.init(
            light: ThemePalette.light[keyPath: colour],
            dark: ThemePalette.dark[keyPath: colour],
            lightOpacity: opacity.map { ThemePalette.light[keyPath: $0] } ?? 1,
            darkOpacity: opacity.map { ThemePalette.dark[keyPath: $0] } ?? 1
        )
    }
}

/// The filled, rounded primary action used across the app.
struct PrimaryButtonStyle: ButtonStyle {
    var tint: Color = Theme.accent
    var foreground: Color = Theme.onAccent

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .foregroundStyle(foreground)
            .frame(maxWidth: .infinity, minHeight: 52)
            .background(tint.opacity(configuration.isPressed ? 0.75 : 1), in: Capsule())
            .contentShape(Capsule())
            .lookHighlight(in: Capsule())
    }
}

/// A quieter outlined action.
struct SecondaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .foregroundStyle(Theme.text)
            .frame(maxWidth: .infinity, minHeight: 52)
            .background(Theme.surface.opacity(configuration.isPressed ? 0.6 : 1), in: Capsule())
            .overlay(Capsule().stroke(Theme.hairline, lineWidth: 1))
            .contentShape(Capsule())
            .lookHighlight(in: Capsule())
    }
}

extension View {
    /// On a Vision Pro every button lights up when it is looked at. The system's own buttons do that by
    /// themselves; a button the app draws itself has to ask for it. Elsewhere there is nothing to add.
    func lookHighlight(in shape: some Shape) -> some View {
        #if os(visionOS)
        contentShape(.hoverEffect, shape)
            .hoverEffect(.highlight)
        #else
        self
        #endif
    }

    /// What is behind something that lies over the page while the page moves under it: the bar that says
    /// what is playing. On a Vision Pro the cards are veils on glass and would show through such a panel,
    /// so there it is a pane of glass of its own, and what is written on it is white in either look, as
    /// the system writes on glass.
    func floatingPanel(cornerRadius: CGFloat) -> some View {
        #if os(visionOS)
        environment(\.colorScheme, .dark)
            .glassBackgroundEffect(in: RoundedRectangle(cornerRadius: cornerRadius))
        #else
        background(Theme.surfaceRaised, in: RoundedRectangle(cornerRadius: cornerRadius))
            .overlay(RoundedRectangle(cornerRadius: cornerRadius).stroke(Theme.hairline, lineWidth: 1))
        #endif
    }

    /// For a button that is only words on the page, such as "Try again" under a message. A Vision Pro
    /// would make it a capsule filled with the tint, and a red word on that cannot be read; this keeps it
    /// to its words, in the tint or in red. On iOS and macOS the button is as it was.
    func wordsOnly() -> some View {
        #if os(visionOS)
        buttonStyle(.borderless)
        #else
        self
        #endif
    }

    /// For a button whose label is the whole button, drawn by the app. A Vision Pro would put it on a
    /// platter of glass of its own; this leaves it as it is drawn, with the light it gets when it is
    /// looked at in its own shape. On iOS and macOS the button is as it was.
    func drawnByTheApp(in shape: ButtonBorderShape) -> some View {
        #if os(visionOS)
        buttonStyle(.plain)
            .buttonBorderShape(shape)
        #else
        self
        #endif
    }
}

/// The glowing dot from the app's name, used as a mark and as a waiting indicator.
struct BrandDot: View {
    var size: CGFloat = 14
    var pulsing = false
    @State private var expanded = false

    var body: some View {
        Circle()
            .fill(Theme.accent)
            .frame(width: size, height: size)
            .shadow(color: Theme.accent.opacity(0.9), radius: size * 0.7)
            .scaleEffect(pulsing && expanded ? 1.18 : 1)
            .opacity(pulsing && !expanded ? 0.75 : 1)
            .onAppear {
                guard pulsing else { return }
                withAnimation(.easeInOut(duration: 1.1).repeatForever(autoreverses: true)) {
                    expanded = true
                }
            }
            .accessibilityHidden(true)
    }
}
