import SwiftUI

/// The tiles of the home screen: a show, or a way to get one.
///
/// From iOS 26 and macOS 26 a tile is a piece of Liquid Glass: the page shows through it and is bent at
/// its edge, the picture stands in from the edge, and the name is written on the glass. So that the glass
/// has something to bend, the page behind the tiles has soft fields of colour (`TileBackdrop`). Earlier
/// systems draw the card they always drew, and a Vision Pro, which has a glass of its own, keeps its veil.
///
/// Under a pointer a tile answers as spec/tiles.md says: a Mac's tile rises and lights up, an iPad's has
/// the system's pointer effect, a Vision Pro's the light of being looked at.
enum Tile {
    /// How far the picture stands in from the edge of the glass.
    static let inset: CGFloat = 6
    /// Tiles closer than this would run into one another as drops of glass do. The grid keeps them
    /// further apart than that, also while one of them is larger under a pointer.
    static let blendDistance: CGFloat = 4
    /// How much of the tile's own colour is in its glass: enough for its name to be read over whatever
    /// field of colour is behind it, in either look.
    static let tint = 0.38
    /// How strongly the edge of a tile is drawn in the text's colour while a pointer is over it or the
    /// keyboard's focus is on it.
    static let litEdge = 0.55

    /// How large a tile is under a pointer and while it is pressed, and how long the change takes.
    static let hoverScale = 1.03
    static let pressedScale = 0.98
    static let hoverSeconds = 0.15

    static var isGlass: Bool { LiquidGlass.isAvailable }

    #if DEBUG
    /// The show whose tile is drawn as if a pointer were over it, for the app's pictures: the start
    /// argument `-hover <show>` of a Debug build in demo mode. No picture can be taken of a real pointer.
    static let picturedUnderPointer: String? = {
        let defaults = UserDefaults.standard
        return defaults.bool(forKey: "demo") ? defaults.string(forKey: "hover") : nil
    }()
    #endif
}

extension View {
    /// The picture of a tile. On glass it stands in from the edge with corners that follow the glass's;
    /// on a card it runs to the card's edge, which cuts it.
    @ViewBuilder
    func tilePicture() -> some View {
        if Tile.isGlass {
            clipShape(RoundedRectangle(cornerRadius: Theme.cornerRadius - Tile.inset, style: .continuous))
                .padding([.top, .horizontal], Tile.inset)
        } else {
            self
        }
    }

    /// What a tile is made of, and its edge: the app's tint where its show plays, and lighter while a
    /// pointer is over the tile.
    func tileSurface(isPlaying: Bool = false, outlined: Bool = true) -> some View {
        modifier(TileSurface(isPlaying: isPlaying, outlined: outlined))
    }

    /// Around a grid of tiles: their glass is drawn together, which costs the system less than a pane
    /// for each.
    @ViewBuilder
    func tileGrid() -> some View {
        #if os(visionOS)
        self
        #else
        if #available(iOS 26.0, macOS 26.0, *) {
            GlassEffectContainer(spacing: Tile.blendDistance) { self }
        } else {
            self
        }
        #endif
    }

    /// For the button a tile is: drawn by the app, and answering a pointer (spec/tiles.md). A Mac's tile
    /// rises and lights up, and sinks while it is pressed. On an iPad the system's own pointer effect
    /// lifts it, and on a Vision Pro it lights up when it is looked at, in the tile's shape. A touch is
    /// answered as it always was.
    func tileButton() -> some View {
        #if os(macOS)
        buttonStyle(TileButtonStyle())
        #elseif os(visionOS)
        buttonStyle(.plain)
            .buttonBorderShape(.roundedRectangle(radius: Theme.cornerRadius))
            .contentShape(.hoverEffect, RoundedRectangle(cornerRadius: Theme.cornerRadius))
        #else
        buttonStyle(.plain)
            .contentShape(.hoverEffect, RoundedRectangle(cornerRadius: Theme.cornerRadius))
            .hoverEffect(.lift)
        #endif
    }

    /// A tile with a keyboard (spec/keyboard.md): the focus can be on it, the arrow keys lead from it to
    /// the tile beside, above or below, and Return or Space presses it. A button takes the keyboard's
    /// focus only with the system's setting for it on (Keyboard navigation on a Mac, Full Keyboard
    /// Access on an iPad), so the tile takes it in its own right.
    ///
    /// `isMarked` is for an iPad and an iPhone, which have no focus for a keyboard to move: the home screen
    /// keeps a mark of its own there (`MarkKeys`), and the tile that has it is drawn as the one that has the focus.
    func tileKeys(
        _ id: String, focus: FocusState<String?>.Binding, isMarked: Bool = false,
        to neighbour: @escaping (GridKeys.Direction) -> String?, press: @escaping () -> Void
    ) -> some View {
        #if os(visionOS)
        self
        #else
        modifier(TileKeys(id: id, focus: focus, isMarked: isMarked, neighbour: neighbour, press: press))
        #endif
    }

    /// What is behind a row of a list that is pressed. On a Mac the row is quietly marked while the
    /// pointer is over it, as the rows of a menu are. Elsewhere the system answers a pointer itself, or
    /// there is none.
    ///
    /// `isMarked` is for a row that a keyboard is on where the system has no focus to show (`MarkKeys`).
    func pressableRow(isMarked: Bool = false) -> some View {
        #if os(macOS)
        modifier(RowHover())
        #else
        listRowBackground(
            Theme.surface.overlay {
                RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous)
                    .strokeBorder(Theme.text.opacity(0.75), lineWidth: 2)
                    .padding(3)
                    .opacity(isMarked ? 1 : 0)
            }
        )
        #endif
    }
}

#if os(macOS)
/// A tile under a Mac's pointer: it grows a little, its edge gets lighter and its shadow deeper; pressed,
/// it sinks. With Reduce Motion only the edge changes. The keyboard's focus shows the same edge, so the
/// system's ring is left out. Hovering starts nothing.
struct TileButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        Raised(configuration: configuration)
    }

    private struct Raised: View {
        let configuration: Configuration
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @Environment(\.isFocused) private var isFocused
        @State private var isHovered = false

        @Environment(\.tileIsPictured) private var isPictured
        /// Set from outside for the tile that has the keyboard's focus.
        @Environment(\.tileIsLit) private var hasTheFocus

        private var isUnderPointer: Bool { isHovered || isPictured }

        private var scale: Double {
            if reduceMotion { return 1 }
            if configuration.isPressed { return Tile.pressedScale }
            return isUnderPointer ? Tile.hoverScale : 1
        }

        var body: some View {
            let isRaised = isUnderPointer && !reduceMotion && !configuration.isPressed
            configuration.label
                // The tile grows and draws its lighter edge itself: its glass and what is on the glass
                // have to change together, and the system draws the glass apart from what is laid on a
                // tile or done to it from outside.
                .environment(\.tileIsLit, isUnderPointer || isFocused || hasTheFocus)
                .environment(\.tileScale, scale)
                .shadow(color: .black.opacity(isRaised ? 0.38 : 0.12), radius: isRaised ? 18 : 6, y: isRaised ? 10 : 3)
                .animation(.easeOut(duration: Tile.hoverSeconds), value: isRaised)
                .onHover { isHovered = $0 }
                .focusEffectDisabled()
        }
    }
}

private struct RowHover: ViewModifier {
    @State private var isHovered = false

    func body(content: Content) -> some View {
        content
            .background(isHovered ? Theme.surfaceRaised : .clear)
            .onHover { isHovered = $0 }
    }
}
#endif

#if !os(visionOS)
private struct TileKeys: ViewModifier {
    let id: String
    let focus: FocusState<String?>.Binding
    let isMarked: Bool
    let neighbour: (GridKeys.Direction) -> String?
    let press: () -> Void

    func body(content: Content) -> some View {
        focusable(content)
            .focused(focus, equals: id)
            .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow]) { key in
                let direction: GridKeys.Direction =
                    switch key.key {
                    case .leftArrow: .left
                    case .rightArrow: .right
                    case .upArrow: .up
                    default: .down
                    }
                // At the edge of the grid the key is left to the system, which scrolls the page with it.
                guard let next = neighbour(direction) else { return .ignored }
                focus.wrappedValue = next
                return .handled
            }
            .onKeyPress(keys: [.return, .space]) { _ in
                press()
                return .handled
            }
            .accessibilityAddTraits(isMarked ? .isSelected : [])
    }

    @ViewBuilder
    private func focusable(_ content: Content) -> some View {
        // The tile that has the focus shows the lighter edge a Mac's tile has under a pointer, in
        // place of the system's mark, which does not follow the tile's shape. The button inside gives
        // up the focus it would take with the system's setting on: Tab stops once at a tile.
        content
            .environment(\.tileIsLit, focus.wrappedValue == id || isMarked)
            #if os(macOS)
            .focusable(false)
            .focusable()
            .focusEffectDisabled()
            #endif
    }
}
#endif

extension EnvironmentValues {
    /// Whether the tile this is read in has a pointer over it or the keyboard's focus on it.
    @Entry var tileIsLit = false
    /// How large the tile is drawn: larger under a pointer, smaller while it is pressed.
    @Entry var tileScale = 1.0
    /// Whether the tile is drawn as if a pointer were over it, for the app's pictures.
    @Entry var tileIsPictured = false
}

/// The outline of a tile at a size: the tile's own at 1, grown or shrunk about its middle otherwise.
private struct TileShape: Shape {
    var scale = 1.0

    var animatableData: Double {
        get { scale }
        set { scale = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let grown = rect.insetBy(dx: -rect.width * (scale - 1) / 2, dy: -rect.height * (scale - 1) / 2)
        return RoundedRectangle(cornerRadius: Theme.cornerRadius * scale, style: .continuous).path(in: grown)
    }
}

/// The body of a tile. What marks it (the edge of a show that plays, the lighter edge under a pointer) is
/// drawn on the glass with the picture and the name: the system draws a tile's glass over whatever is
/// laid on the tile from outside.
private struct TileSurface: ViewModifier {
    let isPlaying: Bool
    let outlined: Bool
    @Environment(\.tileIsLit) private var isLit
    @Environment(\.tileScale) private var scale

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous)
    }

    private var change: Animation { .easeOut(duration: Tile.hoverSeconds) }

    func body(content: Content) -> some View {
        #if os(visionOS)
        card(content)
        #else
        if #available(iOS 26.0, macOS 26.0, *) {
            content
                .overlay { edges(resting: false) }
                .scaleEffect(scale)
                .glassEffect(glass, in: TileShape(scale: scale))
                .contentShape(shape)
                .animation(change, value: scale)
        } else {
            card(content)
        }
        #endif
    }

    #if !os(visionOS)
    /// A touch is answered by the glass itself, as the system's own glass answers one. A Mac's pointer
    /// is answered by the tile (`TileButtonStyle`), and the glass adds nothing to that.
    @available(iOS 26.0, macOS 26.0, *)
    private var glass: Glass {
        let tinted = Glass.regular.tint(Theme.surface.opacity(Tile.tint))
        #if os(macOS)
        return tinted
        #else
        return tinted.interactive()
        #endif
    }
    #endif

    /// The card of the systems before Liquid Glass, and of a Vision Pro.
    private func card(_ content: Content) -> some View {
        content
            .background(outlined ? Theme.surface : Color.clear)
            .clipShape(shape)
            .overlay { edges(resting: outlined) }
            .contentShape(shape)
            .scaleEffect(scale)
            .animation(change, value: scale)
    }

    /// The edge of a show that plays, the lighter edge under a pointer, and, on a card, the thin edge
    /// it always has. Glass has an edge of its own.
    @ViewBuilder
    private func edges(resting: Bool) -> some View {
        if isPlaying {
            shape.strokeBorder(Theme.accent, lineWidth: 2)
        } else if resting {
            shape.strokeBorder(Theme.hairline, lineWidth: 1)
        }
        shape.strokeBorder(Theme.text.opacity(isLit ? Tile.litEdge : 0), lineWidth: 1.5)
            .animation(.easeOut(duration: Tile.hoverSeconds), value: isLit)
    }
}

/// What is behind the tiles from iOS 26 and macOS 26: the page, with soft fields of colour that stay in
/// place while the tiles pass over them, so that the glass has something to bend. The colours are those of
/// the show that plays, or the app's own while nothing does. The fields are plain gradients that are drawn
/// once: nothing moves in them and nothing is blurred, so they cost nothing while the page stands still.
struct TileBackdrop: View {
    /// The colours of the show that plays; empty while nothing plays.
    var palette: [RGB] = []
    @Environment(\.colorScheme) private var colorScheme

    /// The app's own colours: its tint, and the two beside it in the aurora of its first show.
    static let resting = [RGB(hex: 0x8C9EFF), RGB(hex: 0x00B8D9), RGB(hex: 0x7C4DFF)]

    /// How strongly a field is drawn at its middle. On a dark page a colour glows; on a light page it is
    /// a breath of colour, so that dark text stays easy to read on it.
    static func strength(dark: Bool) -> Double {
        dark ? 0.3 : 0.18
    }

    /// Where the fields lie, as shares of the page: middle and radius.
    static let fields: [(x: Double, y: Double, radius: Double)] = [
        (0.12, 0.1, 0.7), (0.95, 0.42, 0.75), (0.25, 0.95, 0.8),
    ]

    /// The colours of the three fields: the palette spread over them, or the app's own.
    static func colours(for palette: [RGB]) -> [RGB] {
        guard !palette.isEmpty else { return resting }
        return fields.indices.map { palette[($0 * max(palette.count / fields.count, 1)) % palette.count] }
    }

    var body: some View {
        let colours = Self.colours(for: palette)
        let strength = Self.strength(dark: colorScheme == .dark)
        GeometryReader { proxy in
            let side = max(proxy.size.width, proxy.size.height)
            ZStack {
                Theme.background
                ForEach(Array(Self.fields.enumerated()), id: \.offset) { index, field in
                    RadialGradient(
                        colors: [Color(colours[index]).opacity(strength), Color(colours[index]).opacity(0)],
                        center: UnitPoint(x: field.x, y: field.y),
                        startRadius: 0,
                        endRadius: side * field.radius
                    )
                }
            }
        }
        .ignoresSafeArea()
        .animation(.easeInOut(duration: 0.8), value: colours)
        .accessibilityHidden(true)
    }
}

extension View {
    /// The page of the home screen: with the fields of colour where the tiles are glass, and the plain
    /// page elsewhere.
    @ViewBuilder
    func tilePage(palette: [RGB]) -> some View {
        if Tile.isGlass {
            background(TileBackdrop(palette: palette))
        } else {
            pageBackground()
        }
    }
}
