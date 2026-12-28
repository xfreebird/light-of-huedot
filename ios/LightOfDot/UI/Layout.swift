import SwiftUI

/// Where a folding iPhone's display folds, as far as a screen's layout cares.
struct Fold: Equatable, Sendable {
    /// The strip to keep clear, in the screen's own coordinates. It includes the room the system wants
    /// left free around the fold itself.
    var frame: CGRect
    /// True while the system asks for content to be divided here, as when the device stands half open.
    /// False when the display lies flat and dividing it is merely possible.
    var isActive: Bool
}

/// The room a screen has, and the fold that crosses it, if there is one.
struct ScreenSpace: Equatable, Sendable {
    /// A phone's size until the screen has been measured.
    var size = CGSize(width: 390, height: 760)
    var fold: Fold?
}

/// How a screen with two groups of content places them.
enum PaneArrangement: Equatable {
    /// Everything in one scrolling column.
    case single
    /// Side by side. The first pane ends `leading` points from the leading edge; the second starts `gap` further on.
    case sideBySide(leading: CGFloat, gap: CGFloat)
    /// One above the other. The first pane ends `top` points from the top; the second starts `gap` further down.
    case stacked(top: CGFloat, gap: CGFloat)
}

/// How the screens use the room they get. The rules go by the size of the app's window and by the fold in
/// it, never by the kind of device, so an iPad in Split View, a resized window, an iPhone on its side and
/// both displays of an iPhone Duo all get a fitting layout.
enum Layout {
    /// From this width a screen puts its content in two panes side by side.
    static let twoPaneWidth: CGFloat = 760
    /// A single column of content is never wider than this; it is centred in what is left.
    static let columnWidth: CGFloat = 620
    /// The space between two panes and around them.
    static let paneSpacing: CGFloat = 24
    /// A fold divides a screen only if the panes on both sides of it come out at least this large.
    static let minimumPaneWidth: CGFloat = 300
    static let minimumPaneHeight: CGFloat = 260

    static func isWide(_ width: CGFloat) -> Bool {
        width >= twoPaneWidth
    }

    /// The width of the narrower pane, the one with the controls: 400 where there is room, less in a tight window.
    static func sidePaneWidth(for width: CGFloat) -> CGFloat {
        min(400, max(320, (width * 0.42).rounded()))
    }

    /// The narrowest a show card may be. Wider windows get wider cards as well as more of them.
    static func cardMinimum(for width: CGFloat) -> CGFloat {
        isWide(width) ? 180 : 156
    }

    /// How much larger the dots are drawn in a roomy pane.
    static func dotScale(forPaneWidth width: CGFloat) -> CGFloat {
        width >= 520 ? 1.5 : 1
    }

    /// Where the two panes of a screen go.
    ///
    /// A fold that runs from top to bottom, as on an iPhone Duo opened like a book, gets a pane on each side,
    /// whether the display lies flat or not, so that nothing sits on the fold. A fold that runs from side to
    /// side divides the screen only while the system asks for it, which is when the device stands half open
    /// like a small laptop: the first pane is then on the upright half. Without a usable fold the width
    /// decides.
    static func arrangement(for space: ScreenSpace) -> PaneArrangement {
        let size = space.size
        if let fold = space.fold {
            if fold.frame.height > fold.frame.width {
                let gap = max(fold.frame.width, paneSpacing)
                let leading = fold.frame.midX - gap / 2
                if leading >= minimumPaneWidth, size.width - leading - gap >= minimumPaneWidth {
                    return .sideBySide(leading: leading, gap: gap)
                }
            } else if fold.isActive {
                let gap = max(fold.frame.height, paneSpacing)
                let top = fold.frame.midY - gap / 2
                if top >= minimumPaneHeight, size.height - top - gap >= minimumPaneHeight {
                    return .stacked(top: top, gap: gap)
                }
            }
        }
        guard isWide(size.width) else { return .single }
        return .sideBySide(leading: size.width - sidePaneWidth(for: size.width) - 2 * paneSpacing, gap: paneSpacing)
    }
}

#if os(iOS)
extension Fold {
    /// The fold the system reports for a view: the place where content should be divided in two. Nil on
    /// devices that do not fold, and on the outer display of one that does.
    @available(iOS 27.1, *)
    init?(in proxy: GeometryProxy) {
        let regions = proxy.reservedRegions(kind: .division, options: .includeInactive)
        guard let region = regions.first(where: \.isActive) ?? regions.first else { return nil }
        self.init(frame: region.frame, isActive: region.isActive)
    }
}
#endif

/// Two groups of content, side by side or one above the other.
struct TwoPanes<Primary: View, Secondary: View>: View {
    let arrangement: PaneArrangement
    @ViewBuilder let primary: () -> Primary
    @ViewBuilder let secondary: () -> Secondary

    var body: some View {
        switch arrangement {
        case .sideBySide(let leading, let gap):
            HStack(alignment: .top, spacing: gap) {
                primary()
                    .padding(.leading, Layout.paneSpacing)
                    .frame(width: leading)
                secondary()
                    .padding(.trailing, Layout.paneSpacing)
                    .frame(maxWidth: .infinity)
            }
            .padding(.top, 12)
        case .stacked(let top, let gap):
            VStack(spacing: gap) {
                primary()
                    .frame(maxWidth: Layout.columnWidth)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 8)
                    .frame(height: top)
                secondary()
                    .frame(maxWidth: Layout.columnWidth)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .padding(.horizontal, 20)
        case .single:
            EmptyView()
        }
    }
}

/// Measures a screen and finds the fold in it, again whenever the window changes or the device is folded.
private struct ScreenSpaceReader: ViewModifier {
    @Binding var space: ScreenSpace
    /// Changes as the device is opened and closed, so that the fold is looked up again.
    @State private var hingeStep = 0

    func body(content: Content) -> some View {
        content
            .background {
                Color.clear
                    .onGeometryChange(for: ScreenSpace.self) { proxy in
                        var fold: Fold?
                        #if os(iOS)
                        if #available(iOS 27.1, *) {
                            fold = Fold(in: proxy)
                        }
                        #endif
                        return ScreenSpace(size: proxy.size, fold: fold)
                    } action: { measured in
                        space = measured
                    }
                    .id(hingeStep)
            }
            .modifier(HingeWatcher(step: $hingeStep))
    }
}

/// Reports how far a folding device is open, in steps of ten degrees. Does nothing on other devices.
private struct HingeWatcher: ViewModifier {
    @Binding var step: Int

    func body(content: Content) -> some View {
        #if os(iOS)
        if #available(iOS 27.1, *) {
            content.onHingeChange { _, context in
                let next = context.hinge.map { Int(($0.angle.degrees / 10).rounded()) } ?? -1
                if next != step {
                    step = next
                }
            }
        } else {
            content
        }
        #else
        content
        #endif
    }
}

extension View {
    /// Keeps `space` equal to the room this view has and the fold in it.
    func measuringScreenSpace(_ space: Binding<ScreenSpace>) -> some View {
        modifier(ScreenSpaceReader(space: space))
    }

    /// The lift a card gets under a trackpad or mouse pointer on iPad. On a Vision Pro a card lights up
    /// when it is looked at, as every button there does; this gives that light the card's round corners.
    /// A Mac shows no such effect.
    func cardHover() -> some View {
        #if os(iOS)
        contentShape(.hoverEffect, RoundedRectangle(cornerRadius: Theme.cornerRadius))
            .hoverEffect(.lift)
        #elseif os(visionOS)
        buttonBorderShape(.roundedRectangle(radius: Theme.cornerRadius))
            .contentShape(.hoverEffect, RoundedRectangle(cornerRadius: Theme.cornerRadius))
        #else
        self
        #endif
    }
}

extension ToolbarContent {
    /// Lets a toolbar button move into the bar that iPhone Duo puts along the side of its open display.
    /// The system leaves out of that bar every button it has not been told can stand there, so a screen's
    /// Save or Cancel would be gone. The button needs a symbol; a bar on the side shows no text.
    @ToolbarContentBuilder
    func worksInSideBar() -> some ToolbarContent {
        #if os(iOS)
        if #available(iOS 27.1, *) {
            axisBehavior(.verticalPreferred)
        } else {
            self
        }
        #else
        self
        #endif
    }
}
