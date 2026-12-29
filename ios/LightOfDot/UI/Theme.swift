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
    #if os(visionOS)
    /// Quieter text keeps close to the text in the dark look: glass is often as bright as a grey would be.
    /// Titles stand out by their size and weight.
    static let secondaryText = Color(
        light: ThemePalette.light.text, dark: ThemePalette.dark.text,
        lightOpacity: ThemePalette.light.secondaryOpacity, darkOpacity: 0.9
    )
    #else
    static let secondaryText = Color(\.text, opacity: \.secondaryOpacity)
    #endif
    static let accent = Color(\.accent)
    static let onAccent = Color(\.onAccent)
    #if os(visionOS)
    // Glass takes its brightness from the room, and words in the tint or in a strong red are lost on it. There
    // words and signs are in the colour of the text, a warning is only a breath of red, and what can be
    // pressed is told by the shape behind it. The tint is for what is filled: Play, Stop, a switch.
    static let tintedWords = text
    static let warning = Color(light: RGB(hex: 0x8F2A08), dark: RGB(hex: 0xFFD0C4))
    static let buttonOnCard = Color(light: ThemePalette.light.surfaceRaised, dark: RGB(hex: 0x000000), darkOpacity: 0.3)
    static let buttonOnPanel = buttonOnCard
    #else
    /// Words and signs in the tint, such as "Stop all" or the check mark of the chosen place.
    static let tintedWords = accent
    static let warning = Color(\.warning)
    /// Behind such words where they are a button: on a card, and on the bar that says what plays.
    static let buttonOnCard = surfaceRaised
    static let buttonOnPanel = accent.opacity(0.14)
    #endif
    /// The panel behind a warning: a breath of its colour, and on the glass of a Vision Pro a dark one.
    static func warningPanel(_ strength: Double) -> Color {
        #if os(visionOS)
        Color(light: ThemePalette.light.warning, dark: RGB(hex: 0x000000), lightOpacity: strength, darkOpacity: 0.45)
        #else
        warning.opacity(strength)
        #endif
    }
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
            .tintedControl(tint.opacity(configuration.isPressed ? 0.75 : 1), in: Capsule())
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

#if os(visionOS)
/// A button that is only words, on the glass of a Vision Pro's window.
private struct WordsOnGlassStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(configuration.role == .destructive ? Theme.warning : Theme.text)
            .padding(.horizontal, 16)
            .frame(minHeight: 44)
            .background(Theme.buttonOnCard, in: Capsule())
            .opacity(isEnabled ? (configuration.isPressed ? 0.75 : 1) : 0.5)
            .contentShape(Capsule())
            .lookHighlight(in: Capsule())
    }
}
#endif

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
    /// the system writes on glass. From iOS 26, macOS 26 and tvOS 26 it is Liquid Glass, and the page shows
    /// through it as it moves.
    @ViewBuilder
    func floatingPanel(cornerRadius: CGFloat) -> some View {
        #if os(visionOS)
        // The veil keeps the white words readable over the bright page of the light look.
        background(Color.black.opacity(0.5), in: RoundedRectangle(cornerRadius: cornerRadius))
            .environment(\.colorScheme, .dark)
            .glassBackgroundEffect(in: RoundedRectangle(cornerRadius: cornerRadius))
        #else
        if #available(iOS 26.0, macOS 26.0, tvOS 26.0, *) {
            // A breath of the panel's own colour in the glass: what is written on it is in the app's
            // colours, and has to be readable over whichever picture passes under it.
            glassEffect(.regular.tint(Theme.surfaceRaised.opacity(0.55)), in: RoundedRectangle(cornerRadius: cornerRadius))
        } else {
            background(Theme.surfaceRaised, in: RoundedRectangle(cornerRadius: cornerRadius))
                .overlay(RoundedRectangle(cornerRadius: cornerRadius).stroke(Theme.hairline, lineWidth: 1))
        }
        #endif
    }

    /// For a button that is only words on the page, such as "Try again" under a message. A Vision Pro
    /// would make it a capsule filled with the tint, and a red word on that cannot be read; there it is
    /// drawn as words on a quiet capsule. On iOS and macOS the button is as it was.
    func wordsOnly() -> some View {
        #if os(visionOS)
        buttonStyle(WordsOnGlassStyle())
        #else
        self
        #endif
    }

    /// For a button whose label is the whole button, drawn by the app. A Vision Pro would put it on a
    /// platter of glass of its own; this leaves it as it is drawn, with the light it gets when it is
    /// looked at in its own shape. A Mac would draw a push button of its own behind the label, and is
    /// kept from it. On iOS the button is as it was.
    func drawnByTheApp(in shape: ButtonBorderShape) -> some View {
        #if os(visionOS)
        buttonStyle(.plain)
            .buttonBorderShape(shape)
        #elseif os(macOS)
        // With the keyboard's focus, as the other buttons of the Mac app have it (UI/Keyboard.swift).
        pressStyle(.plain)
        #else
        self
        #endif
    }
}

/// Liquid Glass is what iOS 26, macOS 26 and tvOS 26 make their bars and controls of. The app has it where
/// the system has it: the bars and their buttons, which the system draws, and what the app draws to lie
/// over the page or to be pressed: the bar that says what plays, the play button, the way to another
/// place, the buttons of a show's sound, a sheet that leaves part of the screen free, and the tiles of
/// the home screen (UI/Tiles.swift). The cards of the other screens and the stage are what their page is
/// about, and stay as they were. Earlier systems draw everything as before, and a Vision Pro has a glass
/// of its own. With Reduce Transparency the system makes its glass solid.
enum LiquidGlass {
    static var isAvailable: Bool {
        #if os(visionOS)
        false
        #else
        if #available(iOS 26.0, macOS 26.0, tvOS 26.0, *) { true } else { false }
        #endif
    }
}

extension View {
    /// What a main button is filled with: the colour itself, and from iOS 26 glass of that colour that
    /// answers a touch.
    @ViewBuilder
    func tintedControl(_ tint: Color, in shape: some Shape) -> some View {
        #if os(visionOS)
        background(tint, in: shape)
        #else
        if #available(iOS 26.0, macOS 26.0, tvOS 26.0, *) {
            glassEffect(.regular.tint(tint).interactive(), in: shape)
        } else {
            background(tint, in: shape)
        }
        #endif
    }

    /// What is behind a small control the app draws itself, such as the button for the place: a fill, with
    /// a thin outline where it had one, and from iOS 26 glass that answers a touch.
    @ViewBuilder
    func floatingControl(in shape: some Shape, fill: Color = Theme.surface, outlined: Bool = false) -> some View {
        #if os(visionOS)
        flatControl(in: shape, fill: fill, outlined: outlined)
        #else
        if #available(iOS 26.0, macOS 26.0, tvOS 26.0, *) {
            glassEffect(.regular.interactive(), in: shape)
        } else {
            flatControl(in: shape, fill: fill, outlined: outlined)
        }
        #endif
    }

    private func flatControl(in shape: some Shape, fill: Color, outlined: Bool) -> some View {
        background(fill, in: shape)
            .overlay {
                if outlined {
                    shape.stroke(Theme.hairline, lineWidth: 1)
                }
            }
    }

    /// What stays at the bottom of a screen while the page moves under it: the play button on a phone.
    func bottomBar(@ViewBuilder _ bar: () -> some View) -> some View {
        modifier(BottomBar(bar: bar()))
    }

    /// Behind a sheet. From iOS 26 a sheet that leaves part of the screen free is a pane of glass, and the
    /// app leaves it one; before that, and on a Mac, it is the page's colour.
    @ViewBuilder
    func sheetBackground() -> some View {
        #if os(iOS)
        if #available(iOS 26.0, *) {
            self
        } else {
            background(Theme.background)
        }
        #elseif os(visionOS)
        // Below the title, which is white on the glass in either look.
        pageBackground()
        #else
        background(Theme.background)
        #endif
    }
}

/// Before iOS 26 the bar stands on a strip in the page's colour. From iOS 26 its buttons are glass and
/// float: the page fades out where it passes under them, and the buttons are drawn together so that they
/// lie on the same glass. The system has an effect of its own for the edge of a page (`safeAreaBar` with
/// `scrollEdgeEffectStyle`), but it leaves a switch or a slider readable between and below the buttons.
/// With Reduce Transparency the strip is there as before. On a Vision Pro the page ends above the bar.
private struct BottomBar<Bar: View>: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    let bar: Bar

    func body(content: Content) -> some View {
        #if os(visionOS)
        // The window is glass and the page has no colour of its own to fade into. The page ends above the
        // bar instead, and fades out over its last points, which are its margin when it is at its end.
        VStack(spacing: 0) {
            content.mask {
                VStack(spacing: 0) {
                    Rectangle()
                    LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom)
                        .frame(height: 20)
                }
                .ignoresSafeArea(edges: [.top, .horizontal])
            }
            bar
        }
        #else
        if #available(iOS 26.0, macOS 26.0, tvOS 26.0, *), !reduceTransparency {
            content.safeAreaInset(edge: .bottom, spacing: BarFade.clearance) {
                GlassEffectContainer(spacing: 12) { bar }
                    .background { BarFade() }
            }
        } else {
            content.safeAreaInset(edge: .bottom) { bar.background(Theme.bar) }
        }
        #endif
    }
}

/// What the page fades into under a bar of glass buttons: its own colour, from a little above the bar to the
/// edge of the screen, so that nothing of the page can be read beside, between or below the buttons.
private struct BarFade: View {
    /// How far above the bar the page begins to fade.
    private static let reach = 28.0
    /// From the top of the bar to about the middle of its first button.
    private static let depth = 38.0
    /// Kept free between the end of the page and the bar, so that a page scrolled to its end, which has a
    /// margin of its own there, ends above the fade.
    static let clearance = 8.0

    var body: some View {
        VStack(spacing: 0) {
            LinearGradient(
                stops: [
                    .init(color: Theme.background.opacity(0), location: 0),
                    .init(color: Theme.background.opacity(0.55), location: 0.25),
                    .init(color: Theme.background.opacity(0.97), location: 0.5),
                    .init(color: Theme.background, location: 1),
                ],
                startPoint: .top, endPoint: .bottom
            )
            .frame(height: Self.reach + Self.depth)
            Theme.background
        }
        .padding(.top, -Self.reach)
        .ignoresSafeArea(edges: .bottom)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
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
