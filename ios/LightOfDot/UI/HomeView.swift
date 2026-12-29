import SwiftUI

/// The built-in shows, the user's own shows, the place they play in, and what is playing now, in one
/// place or in several.
struct HomeView: View {
    @Environment(AppModel.self) private var model
    @State private var space = ScreenSpace()
    /// The tile the keyboard's focus is on, by the id of its show; "new" and "link" for the two tiles
    /// that lead to a show.
    @FocusState private var focusedTile: String?

    private var width: CGFloat { space.size.width }
    private var sidePadding: CGFloat { Layout.isWide(width) ? Layout.paneSpacing : 20 }

    /// The tile that had the focus when another screen was opened over the home screen.
    @State private var tileLeft: String?
    /// The tile an arrow key leads to, and how many there have been: the same one can be wanted twice.
    @State private var wantedTile: (id: String, count: Int) = ("", 0)
    private static let newTile = "new"
    private static let linkTile = "link"

    #if os(iOS)
    /// An iPhone has no focus for a keyboard to move, as an iPad and a Mac have: without Full Keyboard
    /// Access, Tab and the arrow keys go nowhere there. So on an iPhone the home screen keeps a mark of
    /// its own on one tile, which the same keys move and Return or Space opens. It is there from the
    /// first of those keys on, and where it was when one comes back to the home screen.
    @State private var markedTile: String?
    private var keepsItsOwnMark: Bool { UIDevice.current.userInterfaceIdiom == .phone }

    /// The keys act on the home screen only while it is what is seen.
    private var isInFront: Bool {
        model.path.isEmpty && !model.showsPlaces && model.linkEntry == nil
    }

    private func moveMark(_ direction: GridKeys.Direction) {
        guard let from = markedTile else { return markedTile = builtInTiles.first ?? ownTiles.first }
        markedTile = tile(from: from, direction) ?? from
    }

    /// Tab and Shift-Tab: the tile after or before in reading order, as far as there is one.
    private func stepMark(by offset: Int) {
        let all = builtInTiles + ownTiles
        guard let from = markedTile, let index = all.firstIndex(of: from) else { return markedTile = all.first }
        markedTile = all[min(max(index + offset, 0), all.count - 1)]
    }

    private func pressMark() {
        guard let id = markedTile else { return }
        switch id {
        case Self.newTile: model.path.append(.editor(nil))
        case Self.linkTile: model.linkEntry = .paste
        default: model.path.append(.show(id))
        }
    }

    /// The keys of the mark, as shortcuts without a modifier: the home screen has no field to type in.
    private var markKeys: some View {
        Group {
            Button("") { moveMark(.left) }.keyboardShortcut(.leftArrow, modifiers: [])
            Button("") { moveMark(.right) }.keyboardShortcut(.rightArrow, modifiers: [])
            Button("") { moveMark(.up) }.keyboardShortcut(.upArrow, modifiers: [])
            Button("") { moveMark(.down) }.keyboardShortcut(.downArrow, modifiers: [])
            Button("") { stepMark(by: 1) }.keyboardShortcut(.tab, modifiers: [])
            Button("") { stepMark(by: -1) }.keyboardShortcut(.tab, modifiers: .shift)
            Button("") { pressMark() }.keyboardShortcut(.return, modifiers: [])
            Button("") { pressMark() }.keyboardShortcut(.space, modifiers: [])
        }
        .frame(width: 0, height: 0)
        .opacity(0)
        .accessibilityHidden(true)
        .disabled(!isInFront)
    }
    #endif

    private func isMarked(_ id: String) -> Bool {
        #if os(iOS)
        markedTile == id
        #else
        false
        #endif
    }

    /// The tiles of the two grids in the order they are read.
    private var builtInTiles: [String] { ShowCatalog.all.map(\.id) }
    private var ownTiles: [String] { model.customShows.map(\.config.id) + [Self.newTile, Self.linkTile] }

    /// The tile an arrow key leads to from `id`. Below the last row of the built-in shows are the
    /// person's own, and above the first row of those the built-in ones.
    private func tile(from id: String, _ direction: GridKeys.Direction) -> String? {
        let columns = GridKeys.columns(in: width - 2 * sidePadding, minimum: Layout.cardMinimum(for: width), spacing: 14)
        let builtIn = builtInTiles
        let own = ownTiles
        if let index = builtIn.firstIndex(of: id) {
            if let next = GridKeys.index(from: index, direction, count: builtIn.count, columns: columns) {
                return builtIn[next]
            }
            return direction == .down ? own[min(index % columns, own.count - 1)] : nil
        }
        guard let index = own.firstIndex(of: id) else { return nil }
        if let next = GridKeys.index(from: index, direction, count: own.count, columns: columns) {
            return own[next]
        }
        guard direction == .up, !builtIn.isEmpty else { return nil }
        // Straight up: the tile of the same column in the last row that has one.
        let lastRow = (builtIn.count - 1) / columns
        let above = lastRow * columns + index % columns
        return builtIn[above < builtIn.count ? above : above - columns >= 0 ? above - columns : builtIn.count - 1]
    }

    /// The same for the tile that has the focus. The grid makes its tiles only when they come into view,
    /// and one that is not there yet cannot take the focus: it is brought into view as well.
    private func focus(from id: String, _ direction: GridKeys.Direction) -> String? {
        guard let next = tile(from: id, direction) else { return nil }
        wantedTile = (next, wantedTile.count + 1)
        return next
    }

    /// As many columns as fit: two on a phone, up to six on a large iPad.
    private var columns: [GridItem] {
        [GridItem(.adaptive(minimum: Layout.cardMinimum(for: width)), spacing: 14)]
    }

    var body: some View {
        @Bindable var model = model
        ScrollView {
            ScrollViewReader { reader in
            VStack(alignment: .leading, spacing: 20) {
                #if os(iOS)
                header
                #endif
                targetChip
                // One for each bridge something is wrong with; the others are used as usual.
                ForEach(model.troubles) { trouble in
                    ConnectionBanner(trouble: trouble)
                        .frame(maxWidth: Layout.columnWidth, alignment: .leading)
                }
                LazyVGrid(columns: columns, spacing: 14) {
                    ForEach(ShowCatalog.all) { config in
                        card(for: config)
                    }
                }
                .tileGrid()
                ownShows
            }
            .padding(.horizontal, sidePadding)
            #if os(macOS)
            // Room under the window's bar, where iOS has the heading.
            .padding(.top, 16)
            #endif
            .padding(.bottom, 24)
            .onChange(of: wantedTile.count) {
                let wanted = wantedTile
                reader.scrollTo(wanted.id)
                Task {
                    // The tile is there a moment after the page has moved.
                    try? await Task.sleep(for: .milliseconds(60))
                    if wantedTile.count == wanted.count, focusedTile != wanted.id {
                        focusedTile = wanted.id
                    }
                }
            }
            #if os(iOS)
            .background {
                if keepsItsOwnMark {
                    markKeys
                }
            }
            // The tile that is marked is brought onto the screen.
            .onChange(of: markedTile) { _, marked in
                if let marked {
                    withAnimation(.easeOut(duration: 0.2)) {
                        reader.scrollTo(marked, anchor: .center)
                    }
                }
            }
            #endif
            }
        }
        // Where the tiles are glass, the colours of the show that plays lie softly behind them.
        .tilePage(palette: model.leadingSession?.show.palette ?? [])
        .measuringScreenSpace($space)
        .withoutNavigationBar()
        #if os(macOS) || os(visionOS)
        // A Mac window has a bar of its own for the app's name and the two buttons of the iOS heading, and
        // so has a window on a Vision Pro.
        .navigationTitle(L10n.appName)
        .toolbar {
            if ShowAssistantSupport.availability != .unsupported {
                ToolbarItem {
                    NavigationLink(value: Route.assistant) {
                        Label(L10n.assistantTitle, systemImage: "sparkles")
                    }
                }
            }
            ToolbarItem {
                NavigationLink(value: Route.settings) {
                    Label(L10n.settingsTitle, systemImage: "gearshape")
                }
            }
        }
        #endif
        .safeAreaInset(edge: .bottom) {
            if model.isPlaying {
                NowPlayingBar(showPlaces: { model.showsPlaces = true })
                    .frame(maxWidth: Layout.columnWidth)
                    .frame(maxWidth: .infinity)
            }
        }
        .refreshable {
            await model.refresh()
        }
        // The list of places belongs to the screen that is seen: a show's screen opens it over itself.
        .sheet(isPresented: Binding(get: { model.showsPlaces && model.path.isEmpty }, set: { model.showsPlaces = $0 })) {
            PlacePicker()
                .presentationDetents([.medium, .large])
        }
        // The focus is back on its tile when one comes back to the home screen.
        .onChange(of: model.path.isEmpty) { _, isHome in
            if isHome {
                if let tile = tileLeft {
                    focusedTile = tile
                }
            } else {
                tileLeft = focusedTile
            }
        }
    }

    private func card(for config: ShowConfig) -> some View {
        NavigationLink(value: Route.show(config.id)) {
            // A show is marked wherever it plays; the bar at the bottom says in which place.
            ShowCard(config: config, state: model.playingWord(showID: config.id))
        }
        .tileButton()
        #if DEBUG
        .environment(\.tileIsPictured, Tile.picturedUnderPointer == config.id)
        #endif
        .tileKeys(config.id, focus: $focusedTile, isMarked: isMarked(config.id), to: { focus(from: config.id, $0) }) {
            model.path.append(.show(config.id))
        }
        .accessibilityIdentifier("show-\(config.id)")
    }

    private var ownShows: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(L10n.homeYourShows)
                .font(.title2.bold())
                .foregroundStyle(Theme.text)
                .accessibilityAddTraits(.isHeader)
            if model.customShows.isEmpty {
                Text(L10n.homeYourShowsHint)
                    .font(.subheadline)
                    .foregroundStyle(Theme.secondaryText)
            }
            LazyVGrid(columns: columns, spacing: 14) {
                ForEach(model.customShows.map(\.config)) { config in
                    card(for: config)
                }
                NavigationLink(value: Route.editor(nil)) {
                    ActionCard(systemImage: "plus", title: L10n.homeNewShow, hint: L10n.homeNewShowHint)
                }
                .tileButton()
                .tileKeys(Self.newTile, focus: $focusedTile, isMarked: isMarked(Self.newTile), to: { focus(from: Self.newTile, $0) }) {
                    model.path.append(.editor(nil))
                }
                .id(Self.newTile)
                .accessibilityIdentifier("new-show")
                // A show someone shared comes in here.
                Button {
                    model.linkEntry = .paste
                } label: {
                    ActionCard(systemImage: "link", title: L10n.importAction, hint: L10n.importPrompt)
                }
                .tileButton()
                .tileKeys(Self.linkTile, focus: $focusedTile, isMarked: isMarked(Self.linkTile), to: { focus(from: Self.linkTile, $0) }) {
                    model.linkEntry = .paste
                }
                .id(Self.linkTile)
            }
            .tileGrid()
        }
        .padding(.top, 8)
    }

    #if os(iOS)
    private var header: some View {
        HStack(spacing: 10) {
            BrandDot(size: 14)
            Text(L10n.appName)
                .font(.title.bold())
                .foregroundStyle(Theme.text)
            Spacer()
            // Only where the device could answer; older devices are not shown a button that cannot work.
            if ShowAssistantSupport.availability != .unsupported {
                NavigationLink(value: Route.assistant) {
                    Image(systemName: "sparkles")
                        .font(.title3)
                        .foregroundStyle(Theme.accent)
                        .frame(width: 44, height: 44)
                        .floatingControl(in: Circle())
                }
                .accessibilityLabel(L10n.assistantTitle)
            }
            NavigationLink(value: Route.settings) {
                Image(systemName: "gearshape.fill")
                    .font(.title3)
                    .foregroundStyle(Theme.text)
                    .frame(width: 44, height: 44)
                    .floatingControl(in: Circle())
            }
            .accessibilityLabel(L10n.settingsTitle)
        }
        .padding(.top, 12)
    }
    #endif

    private var targetChip: some View {
        Button {
            model.showsPlaces = true
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "lightbulb.fill")
                    .foregroundStyle(Theme.accent)
                Text(targetTitle)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.text)
                Image(systemName: "chevron.down")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(Theme.secondaryText)
            }
            .padding(.horizontal, 16)
            .frame(minHeight: 44)
            .floatingControl(in: Capsule())
        }
        .pressStyle(.plain)
        .accessibilityHint(L10n.homeChoosePlaceHint)
    }

    private var targetTitle: String {
        guard let group = model.selectedGroup else {
            return model.isRefreshing ? L10n.homeLoadingLights : L10n.homeNoLightsFound
        }
        return L10n.commonTwoParts(first: model.name(of: group), second: lightCount(group.lightIDs.count, demo: model.isDemo))
    }
}

func lightCount(_ count: Int, demo: Bool) -> String {
    demo ? L10n.countDots(count) : L10n.countLights(count)
}

private struct ShowCard: View {
    let config: ShowConfig
    /// "Playing", or "On the bridge" while the Hue Bridge carries the show on; nil when it plays nowhere.
    let state: String?
    private var isPlaying: Bool { state != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ShowIllustration(config: config)
                .overlay(alignment: .topTrailing) {
                    if let state {
                        Text(state)
                            .font(.caption.weight(.bold))
                            .foregroundStyle(Theme.onAccent)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(Theme.accent, in: Capsule())
                            .padding(8)
                    }
                }
                .tilePicture()
            VStack(alignment: .leading, spacing: 4) {
                Text(config.name)
                    .font(.headline)
                    .foregroundStyle(Theme.text)
                    .lineLimit(1)
                Text(config.tagline)
                    .font(.subheadline)
                    .foregroundStyle(Theme.secondaryText)
                    .lineLimit(2, reservesSpace: true)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .tileSurface(isPlaying: isPlaying)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(isPlaying ? L10n.homeCardLabelPlaying(name: config.name, tagline: config.tagline) : L10n.homeCardLabel(name: config.name, tagline: config.tagline))
        .accessibilityAddTraits(.isButton)
    }
}

/// A card that is not a show but a way to get one: the editor for a new show, or a link someone shared.
/// It is as tall as a show card so the grid stays even.
private struct ActionCard: View {
    let systemImage: String
    let title: String
    let hint: String

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Color.clear
                .aspectRatio(ShowIllustration.canvasWidth / ShowIllustration.canvasHeight, contentMode: .fit)
                .overlay {
                    Image(systemName: systemImage)
                        .font(.system(size: 34, weight: .semibold))
                        .foregroundStyle(Theme.accent)
                }
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.headline)
                    .foregroundStyle(Theme.text)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                Text(hint)
                    .font(.subheadline)
                    .foregroundStyle(Theme.secondaryText)
                    .lineLimit(2, reservesSpace: true)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        // A way to a show is a tile like a show's, of glass where they are, and keeps its dashed edge.
        .tileSurface(outlined: false)
        .overlay(
            RoundedRectangle(cornerRadius: Theme.cornerRadius)
                .strokeBorder(Theme.accent.opacity(0.7), style: StrokeStyle(lineWidth: 1.5, dash: [7, 6]))
        )
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L10n.homeCardLabel(name: title, tagline: hint))
        .accessibilityAddTraits(.isButton)
    }
}

/// What plays, over the bottom of the home screen. With one place it is one row, as it always was. With
/// several it lists them in the order they were started, each with its own Stop, under a line that says
/// how many there are and stops them all. More than three are cut to the three started last, and the
/// list of places has the rest.
private struct NowPlayingBar: View {
    @Environment(AppModel.self) private var model
    /// Opens the list of places, where every playing place is.
    let showPlaces: () -> Void

    private static let maxRows = 3

    var body: some View {
        let sessions = model.sessions
        let several = sessions.count > 1
        VStack(spacing: several ? 8 : 0) {
            if several {
                HStack(spacing: 12) {
                    Text(L10n.playingInPlaces(sessions.count))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Theme.text)
                    Spacer(minLength: 0)
                    Button {
                        model.stopAll()
                    } label: {
                        Text(L10n.playingStopAll)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Theme.accent)
                            .padding(.horizontal, 14)
                            .frame(minHeight: 36)
                            .background(Theme.accent.opacity(0.14), in: Capsule())
                            .contentShape(Capsule())
                    }
                    .drawnByTheApp(in: .capsule)
                    .accessibilityIdentifier("stop-all")
                }
            }
            ForEach(sessions.suffix(Self.maxRows)) { session in
                NowPlayingRow(session: session, compact: several)
            }
            if sessions.count > Self.maxRows {
                Button(action: showPlaces) {
                    Text(L10n.playingMore(sessions.count - Self.maxRows))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Theme.accent)
                        .frame(maxWidth: .infinity, minHeight: 28)
                        .contentShape(Rectangle())
                }
                .wordsOnly()
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .floatingPanel(cornerRadius: 28)
        .padding(.horizontal, 16)
        .padding(.bottom, 8)
        .animation(.default, value: sessions.map(\.id))
    }
}

/// One playing place in the bar: its show and where it plays. A tap makes the place the current one and
/// opens the show's screen, which then shows what plays there; the button stops this place only.
private struct NowPlayingRow: View {
    @Environment(AppModel.self) private var model
    let session: PlaySession
    /// With several rows the stop buttons are smaller.
    let compact: Bool

    var body: some View {
        HStack(spacing: 12) {
            Button {
                model.select(groupID: session.place.id)
                model.path.append(.show(session.show.id))
            } label: {
                HStack(spacing: 12) {
                    PaletteDots(config: session.show, size: 10)
                        // Shows have three to five colours; the names beside them start in one line.
                        .frame(width: compact ? 68 : nil, alignment: .leading)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(session.show.name)
                            .font(.headline)
                            .foregroundStyle(Theme.text)
                            .lineLimit(1)
                        Text(
                            session.isPaused || session.isOnBridge
                                ? L10n.commonTwoParts(first: session.place.name, second: session.stateWord)
                                : L10n.homePlayingIn(session.place.name)
                        )
                            .font(.caption)
                            .foregroundStyle(Theme.secondaryText)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .pressStyle(.plain)
            .accessibilityIdentifier("now-playing-\(session.place.id)")

            Button {
                model.stop(placeID: session.place.id)
            } label: {
                Image(systemName: "stop.fill")
                    .font(compact ? .subheadline : .headline)
                    .foregroundStyle(Theme.onAccent)
                    .frame(width: compact ? 40 : 48, height: compact ? 40 : 48)
                    .background(Theme.accent, in: Circle())
            }
            .drawnByTheApp(in: .circle)
            .accessibilityLabel(compact ? L10n.playingStopIn(name: session.show.name, place: session.place.name) : L10n.homeStopNamed(session.show.name))
            .accessibilityIdentifier("stop-\(session.place.id)")
        }
    }
}

private struct ConnectionBanner: View {
    @Environment(AppModel.self) private var model
    let trouble: BridgeTrouble

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(trouble.message, systemImage: "wifi.exclamationmark")
                .font(.subheadline)
                .foregroundStyle(Theme.text)
            BridgeWayOut(bridgeID: trouble.id, needsPairing: trouble.needsPairing, isRefreshing: trouble.isRefreshing)
                .wordsOnly()
                .font(.subheadline.weight(.semibold))
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.warning.opacity(0.16), in: RoundedRectangle(cornerRadius: Theme.cornerRadius))
        .overlay(RoundedRectangle(cornerRadius: Theme.cornerRadius).stroke(Theme.warning.opacity(0.5), lineWidth: 1))
    }
}

/// What helps with a bridge that is out of reach (trying again) or that no longer accepts the app (pairing
/// again). On the home screen, in Settings and in the list of places.
struct BridgeWayOut: View {
    @Environment(AppModel.self) private var model
    let bridgeID: String
    let needsPairing: Bool
    let isRefreshing: Bool
    /// Called when pairing begins, for a sheet that has to go out of the way.
    var onPairing: () -> Void = {}

    var body: some View {
        if needsPairing {
            Button(L10n.homePairAgain) {
                onPairing()
                model.beginPairingAgain(with: bridgeID)
            }
        } else {
            Button(isRefreshing ? L10n.homeTrying : L10n.commonTryAgain) {
                Task { await model.refresh(bridgeID: bridgeID) }
            }
            .disabled(isRefreshing)
        }
    }
}

extension BridgeLink.State {
    /// The state in words, where several bridges are listed.
    var title: String {
        switch self {
        case .asking: L10n.homeLoadingLights
        case .reachable: L10n.bridgeStateReachable
        case .unreachable: L10n.bridgeStateUnreachable
        case .needsPairing: L10n.bridgeStateNeedsPairing
        }
    }
}
