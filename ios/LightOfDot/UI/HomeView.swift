import SwiftUI

/// The built-in shows, the user's own shows, the room they play in, and what is playing now.
struct HomeView: View {
    @Environment(AppModel.self) private var model
    @State private var showingGroups = false
    @State private var space = ScreenSpace()

    private var width: CGFloat { space.size.width }

    /// As many columns as fit: two on a phone, up to six on a large iPad.
    private var columns: [GridItem] {
        [GridItem(.adaptive(minimum: Layout.cardMinimum(for: width)), spacing: 14)]
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                #if os(iOS)
                header
                #endif
                targetChip
                if let message = model.connectionError {
                    ConnectionBanner(message: message)
                        .frame(maxWidth: Layout.columnWidth, alignment: .leading)
                }
                LazyVGrid(columns: columns, spacing: 14) {
                    ForEach(ShowCatalog.all) { config in
                        card(for: config)
                    }
                }
                ownShows
            }
            .padding(.horizontal, Layout.isWide(width) ? Layout.paneSpacing : 20)
            #if os(macOS)
            // Room under the window's bar, where iOS has the heading.
            .padding(.top, 16)
            #endif
            .padding(.bottom, 24)
        }
        .pageBackground()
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
            if let show = model.activeShow {
                NowPlayingBar(config: show)
                    .frame(maxWidth: Layout.columnWidth)
                    .frame(maxWidth: .infinity)
            }
        }
        .refreshable {
            await model.refresh()
        }
        .sheet(isPresented: $showingGroups) {
            GroupPicker()
                .presentationDetents([.medium, .large])
        }
    }

    private func card(for config: ShowConfig) -> some View {
        NavigationLink(value: Route.show(config.id)) {
            ShowCard(config: config, isPlaying: model.activeShowID == config.id)
        }
        .buttonStyle(.plain)
        .cardHover()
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
                .buttonStyle(.plain)
                .cardHover()
                // A show someone shared comes in here.
                Button {
                    model.linkEntry = .paste
                } label: {
                    ActionCard(systemImage: "link", title: L10n.importAction, hint: L10n.importPrompt)
                }
                .buttonStyle(.plain)
                .cardHover()
            }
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
                        .background(Theme.surface, in: Circle())
                }
                .accessibilityLabel(L10n.assistantTitle)
            }
            NavigationLink(value: Route.settings) {
                Image(systemName: "gearshape.fill")
                    .font(.title3)
                    .foregroundStyle(Theme.text)
                    .frame(width: 44, height: 44)
                    .background(Theme.surface, in: Circle())
            }
            .accessibilityLabel(L10n.settingsTitle)
        }
        .padding(.top, 12)
    }
    #endif

    private var targetChip: some View {
        Button {
            showingGroups = true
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
            .background(Theme.surface, in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityHint(L10n.homeChoosePlaceHint)
    }

    private var targetTitle: String {
        guard let group = model.selectedGroup else {
            return model.isRefreshing ? L10n.homeLoadingLights : L10n.homeNoLightsFound
        }
        return L10n.commonTwoParts(first: group.name, second: lightCount(group.lightIDs.count, demo: model.isDemo))
    }
}

func lightCount(_ count: Int, demo: Bool) -> String {
    demo ? L10n.countDots(count) : L10n.countLights(count)
}

private struct ShowCard: View {
    let config: ShowConfig
    let isPlaying: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ShowIllustration(config: config)
                .overlay(alignment: .topTrailing) {
                    if isPlaying {
                        Text(L10n.commonPlaying)
                            .font(.caption.weight(.bold))
                            .foregroundStyle(Theme.onAccent)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(Theme.accent, in: Capsule())
                            .padding(8)
                    }
                }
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
        .background(Theme.surface)
        .clipShape(RoundedRectangle(cornerRadius: Theme.cornerRadius))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.cornerRadius)
                .stroke(isPlaying ? Theme.accent : Theme.hairline, lineWidth: isPlaying ? 2 : 1)
        )
        .contentShape(RoundedRectangle(cornerRadius: Theme.cornerRadius))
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
        .overlay(
            RoundedRectangle(cornerRadius: Theme.cornerRadius)
                .stroke(Theme.accent.opacity(0.7), style: StrokeStyle(lineWidth: 1.5, dash: [7, 6]))
        )
        .contentShape(RoundedRectangle(cornerRadius: Theme.cornerRadius))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L10n.homeCardLabel(name: title, tagline: hint))
        .accessibilityAddTraits(.isButton)
    }
}

private struct NowPlayingBar: View {
    @Environment(AppModel.self) private var model
    let config: ShowConfig

    var body: some View {
        HStack(spacing: 12) {
            NavigationLink(value: Route.show(config.id)) {
                HStack(spacing: 12) {
                    PaletteDots(config: config, size: 10)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(config.name)
                            .font(.headline)
                            .foregroundStyle(Theme.text)
                        Text(L10n.homePlayingIn(model.selectedGroup?.name ?? L10n.homeYourLights))
                            .font(.caption)
                            .foregroundStyle(Theme.secondaryText)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Button {
                model.stopShow()
            } label: {
                Image(systemName: "stop.fill")
                    .font(.headline)
                    .foregroundStyle(Theme.onAccent)
                    .frame(width: 48, height: 48)
                    .background(Theme.accent, in: Circle())
            }
            .drawnByTheApp(in: .circle)
            .accessibilityLabel(L10n.homeStopNamed(config.name))
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .floatingPanel(cornerRadius: 28)
        .padding(.horizontal, 16)
        .padding(.bottom, 8)
    }
}

private struct ConnectionBanner: View {
    @Environment(AppModel.self) private var model
    let message: String

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(message, systemImage: "wifi.exclamationmark")
                .font(.subheadline)
                .foregroundStyle(Theme.text)
            if model.needsPairing {
                Button(L10n.homePairAgain) {
                    model.beginPairingAgain()
                }
                .wordsOnly()
                .font(.subheadline.weight(.semibold))
            } else {
                Button(model.isRefreshing ? L10n.homeTrying : L10n.commonTryAgain) {
                    Task { await model.refresh() }
                }
                .wordsOnly()
                .font(.subheadline.weight(.semibold))
                .disabled(model.isRefreshing)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.warning.opacity(0.16), in: RoundedRectangle(cornerRadius: Theme.cornerRadius))
        .overlay(RoundedRectangle(cornerRadius: Theme.cornerRadius).stroke(Theme.warning.opacity(0.5), lineWidth: 1))
    }
}

/// The sheet that chooses which room, zone or whole home a show plays in.
private struct GroupPicker: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                if model.groups.isEmpty {
                    Text(L10n.homeNoDimmableLights)
                        .foregroundStyle(Theme.secondaryText)
                        .listRowBackground(Theme.surface)
                }
                ForEach(model.groups) { group in
                    Button {
                        model.select(groupID: group.id)
                        dismiss()
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(group.name)
                                    .font(.headline)
                                    .foregroundStyle(Theme.text)
                                Text(L10n.commonTwoParts(first: kindName(group.kind), second: lightCount(group.lightIDs.count, demo: model.isDemo)))
                                    .font(.subheadline)
                                    .foregroundStyle(Theme.secondaryText)
                            }
                            Spacer()
                            if group.id == model.selectedGroup?.id {
                                Image(systemName: "checkmark")
                                    .foregroundStyle(Theme.accent)
                                    .accessibilityLabel(L10n.commonSelected)
                            }
                        }
                    }
                    .listRowBackground(Theme.surface)
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.background)
            .tint(Theme.accent)
            .navigationTitle(L10n.homePlacePickerTitle)
            .inlineTitle()
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(L10n.commonDone, systemImage: "checkmark") {
                        dismiss()
                    }
                }
                .worksInSideBar()
            }
        }
    }

    private func kindName(_ kind: HueGroup.Kind) -> String {
        switch kind {
        case .home: return L10n.placeWholeHome
        case .room: return L10n.placeRoom
        case .zone: return L10n.placeZone
        }
    }
}
