import SwiftUI

/// The shows, as a grid for the remote: the built-in ones, then the ones the person made on another device.
struct TVHomeView: View {
    @Environment(AppModel.self) private var model
    @FocusState private var focusedShow: String?

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 48), count: 4)

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 48) {
                header
                // One for each bridge something is wrong with; the others are used as usual.
                ForEach(model.troubles) { trouble in
                    TVConnectionBanner(trouble: trouble)
                }
                LazyVGrid(columns: columns, spacing: 56) {
                    ForEach(TVShows.builtIn) { config in
                        card(for: config)
                    }
                }
                ownShows
            }
            .padding(.bottom, 60)
        }
        // A focused card grows past the edge of the scrolling area.
        .scrollClipDisabled()
        .background(Theme.background.ignoresSafeArea())
        .defaultFocus($focusedShow, TVShows.builtIn.first?.id)
        .onPlayPauseCommand(perform: playOrStop)
    }

    private var header: some View {
        HStack(spacing: 24) {
            BrandDot(size: 22)
            Text(L10n.appName)
                .font(.title3.bold())
                .foregroundStyle(Theme.text)
            Spacer()
            nowPlaying
            TVPlaceControl()
            NavigationLink(value: Route.settings) {
                Image(systemName: "gearshape.fill")
            }
            .accessibilityLabel(L10n.settingsTitle)
            .accessibilityIdentifier("settings-button")
        }
        .glassButtons()
        // From any card, up leads to the buttons here.
        .focusSection()
    }

    /// What plays. One place: a button that leads to its show, as it always was. Several: a menu that
    /// lists them in the order they were started, with a way to stop each and one that stops them all.
    @ViewBuilder
    private var nowPlaying: some View {
        let sessions = model.sessions
        if sessions.count == 1, let session = sessions.first {
            Button {
                open(session)
            } label: {
                HStack(spacing: 16) {
                    PaletteDots(config: session.show, size: 14)
                    Text(L10n.commonTwoParts(first: session.show.name, second: session.stateWord))
                }
            }
            .accessibilityIdentifier("now-playing")
        } else if sessions.count > 1 {
            Menu {
                ForEach(sessions) { session in
                    Button(L10n.commonTwoParts(first: session.show.name, second: TVLaunch.name(of: session.place, in: model))) {
                        open(session)
                    }
                }
                ForEach(sessions) { session in
                    Button(L10n.playingStopIn(name: session.show.name, place: TVLaunch.name(of: session.place, in: model)), systemImage: "stop.fill") {
                        model.stop(placeID: session.place.id)
                    }
                }
                Button(L10n.playingStopAll, systemImage: "stop.fill", role: .destructive) {
                    model.stopAll()
                }
            } label: {
                Label(L10n.playingInPlaces(sessions.count), systemImage: "play.fill")
            }
            .accessibilityIdentifier("now-playing")
        }
    }

    /// Opens the screen of a show that plays, with its place as the current one, so that the screen shows
    /// what plays there.
    private func open(_ session: PlaySession) {
        model.select(groupID: session.place.id)
        model.path.append(.show(session.show.id))
    }

    private func card(for config: ShowConfig) -> some View {
        NavigationLink(value: Route.show(config.id)) {
            TVShowCard(config: config, state: model.playingWord(showID: config.id))
        }
        .buttonStyle(.card)
        .focused($focusedShow, equals: config.id)
        .accessibilityIdentifier("show-\(config.id)")
    }

    private var ownShows: some View {
        VStack(alignment: .leading, spacing: 28) {
            Text(L10n.homeYourShows)
                .font(.title3.bold())
                .foregroundStyle(Theme.text)
                .accessibilityAddTraits(.isHeader)
            if model.customShows.isEmpty {
                // The store's pictures are taken on a simulator, which has no iCloud account.
                Text(TVCloud.emptyHint(signedIn: model.cloudAccountAvailable || TVLaunch.isForStorePictures))
                    .font(.callout)
                    .foregroundStyle(Theme.secondaryText)
                    .accessibilityIdentifier("own-shows-hint")
            } else {
                LazyVGrid(columns: columns, spacing: 56) {
                    ForEach(model.customShows.map(\.config)) { config in
                        card(for: config)
                    }
                }
            }
        }
    }

    /// Play/Pause on the remote: stops what plays in the current place, or starts the show the focus is on there.
    private func playOrStop() {
        if let place = model.currentSession?.place {
            model.stop(placeID: place.id)
        } else if let id = focusedShow, let config = model.show(id: id) {
            Task { await model.start(config) }
        }
    }
}

/// Where shows play: the current place. With more than one room or zone it is a menu, in which a place
/// that plays says what it plays; otherwise it only says where. Choosing a place stops nothing.
struct TVPlaceControl: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if model.groups.count > 1 {
            Menu {
                if model.placeList.several {
                    // Bridge by bridge, each under its name.
                    ForEach(model.placeList.sections) { section in
                        Section(section.name) {
                            choices(section.places)
                        }
                    }
                } else {
                    choices(model.groups)
                }
            } label: {
                Label(current, systemImage: "lightbulb.fill")
            }
            .accessibilityHint(L10n.homeChoosePlaceHint)
            .accessibilityIdentifier("place-menu")
        } else {
            Label(current, systemImage: "lightbulb.fill")
                .font(.callout)
                .foregroundStyle(Theme.secondaryText)
                .accessibilityIdentifier("place-label")
        }
    }

    private func choices(_ places: [HueGroup]) -> some View {
        ForEach(places) { group in
            Button {
                model.select(groupID: group.id)
            } label: {
                if group.id == model.selectedGroup?.id {
                    Label(title(group), systemImage: "checkmark")
                } else {
                    Text(title(group))
                }
            }
        }
    }

    private var current: String {
        guard let group = model.selectedGroup else {
            return model.isRefreshing ? L10n.homeLoadingLights : L10n.homeNoLightsFound
        }
        return title(group)
    }

    private func title(_ group: HueGroup) -> String {
        if let session = model.session(in: group.id), model.sessions.count > 1 || group.id != model.selectedGroup?.id {
            return L10n.commonTwoParts(first: TVLaunch.name(of: group, in: model), second: session.show.name)
        }
        return L10n.commonTwoParts(
            first: TVLaunch.name(of: group, in: model),
            second: lightCount(group.lightIDs.count, demo: model.isDemo && !TVLaunch.isForStorePictures)
        )
    }
}

/// One show in the grid. Its picture moves while the focus is on it and stands still otherwise.
private struct TVShowCard: View {
    let config: ShowConfig
    /// "Playing", or "On the bridge" while the Hue Bridge carries the show on; nil when it plays nowhere.
    let state: String?
    private var isPlaying: Bool { state != nil }
    @Environment(\.isFocused) private var isFocused

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ShowIllustration(config: config, animated: isFocused)
                .overlay(alignment: .topTrailing) {
                    if let state {
                        Text(state)
                            .font(.caption.weight(.bold))
                            .foregroundStyle(Theme.onAccent)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 6)
                            .background(Theme.accent, in: Capsule())
                            .padding(14)
                    }
                }
            VStack(alignment: .leading, spacing: 6) {
                Text(config.name)
                    .font(.headline)
                    .foregroundStyle(Theme.text)
                    .lineLimit(1)
                Text(config.tagline)
                    .font(.caption)
                    .foregroundStyle(Theme.secondaryText)
                    .lineLimit(2, reservesSpace: true)
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Theme.surface)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(isPlaying ? L10n.homeCardLabelPlaying(name: config.name, tagline: config.tagline) : L10n.homeCardLabel(name: config.name, tagline: config.tagline))
    }
}

/// Shown when the bridge cannot be reached or no longer accepts the app.
private struct TVConnectionBanner: View {
    @Environment(AppModel.self) private var model
    let trouble: BridgeTrouble

    var body: some View {
        HStack(spacing: 28) {
            Label(trouble.message, systemImage: "wifi.exclamationmark")
                .font(.callout)
                .foregroundStyle(Theme.text)
            Spacer()
            if trouble.needsPairing {
                Button(L10n.homePairAgain) {
                    model.beginPairingAgain(with: trouble.id)
                }
            } else {
                Button(trouble.isRefreshing ? L10n.homeTrying : L10n.commonTryAgain) {
                    Task { await model.refresh(bridgeID: trouble.id) }
                }
                .disabled(trouble.isRefreshing)
            }
        }
        .padding(28)
        .background(Theme.warning.opacity(0.16), in: RoundedRectangle(cornerRadius: Theme.cornerRadius))
        .overlay(RoundedRectangle(cornerRadius: Theme.cornerRadius).stroke(Theme.warning.opacity(0.5), lineWidth: 2))
    }
}
