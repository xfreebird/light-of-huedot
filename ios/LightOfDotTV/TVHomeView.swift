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
                if let message = model.connectionError {
                    TVConnectionBanner(message: message)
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
            if let show = model.activeShow {
                NavigationLink(value: Route.show(show.id)) {
                    HStack(spacing: 16) {
                        PaletteDots(config: show, size: 14)
                        Text(L10n.commonTwoParts(first: show.name, second: L10n.commonPlaying))
                    }
                }
                .accessibilityIdentifier("now-playing")
            }
            TVPlaceControl()
            NavigationLink(value: Route.settings) {
                Image(systemName: "gearshape.fill")
            }
            .accessibilityLabel(L10n.settingsTitle)
            .accessibilityIdentifier("settings-button")
        }
        // From any card, up leads to the buttons here.
        .focusSection()
    }

    private func card(for config: ShowConfig) -> some View {
        NavigationLink(value: Route.show(config.id)) {
            TVShowCard(config: config, isPlaying: model.activeShowID == config.id)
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

    /// Play/Pause on the remote: stops what plays, or starts the show the focus is on.
    private func playOrStop() {
        if model.activeShowID != nil {
            model.stopShow()
        } else if let id = focusedShow, let config = model.show(id: id) {
            Task { await model.start(config) }
        }
    }
}

/// Where shows play. With more than one room or zone it is a menu; otherwise it only says where.
struct TVPlaceControl: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if model.groups.count > 1 {
            Menu {
                ForEach(model.groups) { group in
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

    private var current: String {
        guard let group = model.selectedGroup else {
            return model.isRefreshing ? L10n.homeLoadingLights : L10n.homeNoLightsFound
        }
        return title(group)
    }

    private func title(_ group: HueGroup) -> String {
        L10n.commonTwoParts(
            first: TVLaunch.name(of: group),
            second: lightCount(group.lightIDs.count, demo: model.isDemo && !TVLaunch.isForStorePictures)
        )
    }
}

/// One show in the grid. Its picture moves while the focus is on it and stands still otherwise.
private struct TVShowCard: View {
    let config: ShowConfig
    let isPlaying: Bool
    @Environment(\.isFocused) private var isFocused

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ShowIllustration(config: config, animated: isFocused)
                .overlay(alignment: .topTrailing) {
                    if isPlaying {
                        Text(L10n.commonPlaying)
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
    let message: String

    var body: some View {
        HStack(spacing: 28) {
            Label(message, systemImage: "wifi.exclamationmark")
                .font(.callout)
                .foregroundStyle(Theme.text)
            Spacer()
            if model.needsPairing {
                Button(L10n.homePairAgain) {
                    model.beginPairingAgain()
                }
            } else {
                Button(model.isRefreshing ? L10n.homeTrying : L10n.commonTryAgain) {
                    Task { await model.refresh() }
                }
                .disabled(model.isRefreshing)
            }
        }
        .padding(28)
        .background(Theme.warning.opacity(0.16), in: RoundedRectangle(cornerRadius: Theme.cornerRadius))
        .overlay(RoundedRectangle(cornerRadius: Theme.cornerRadius).stroke(Theme.warning.opacity(0.5), lineWidth: 2))
    }
}
