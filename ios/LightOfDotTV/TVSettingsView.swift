import SwiftUI

/// Settings on the television: the bridge, how the app looks, and what happens when a show stops.
/// What there is to read stands on the left; everything the remote can change is in the list on the right.
struct TVSettingsView: View {
    @Environment(AppModel.self) private var model
    /// The bridge the question is about, by its id.
    @State private var disconnecting: String?

    var body: some View {
        HStack(alignment: .top, spacing: 80) {
            notes
                .frame(maxWidth: .infinity, alignment: .leading)
            List {
                bridgeSection
                Section(L10n.settingsAppearance) {
                    Picker(L10n.settingsAppearance, selection: Binding(
                        get: { model.appearance },
                        set: { model.setAppearance($0) }
                    )) {
                        ForEach(Appearance.allCases) { appearance in
                            Text(appearance.title).tag(appearance)
                        }
                    }
                    .accessibilityIdentifier("appearance-picker")
                }
                Section {
                    // The Hue Bridge carries a show on when the app leaves the screen (spec/on-the-bridge.md).
                    Toggle(L10n.settingsCarryOn, isOn: Binding(
                        get: { model.carriesOn },
                        set: { model.setCarriesOn($0) }
                    ))
                    .accessibilityIdentifier("carry-on-toggle")
                    ForEach(model.carryOnRefusals, id: \.self) { bridge in
                        Label(L10n.settingsCarryOnRefused(bridge), systemImage: "exclamationmark.triangle.fill")
                            .font(.caption)
                            .foregroundStyle(Theme.warning)
                            .accessibilityIdentifier("carry-on-refused")
                    }
                    Toggle(L10n.settingsRestoreLights, isOn: Binding(
                        get: { model.restoreOnStop },
                        set: { model.setRestoreOnStop($0) }
                    ))
                    .accessibilityIdentifier("restore-toggle")
                } header: {
                    Text(L10n.settingsShowsSection)
                } footer: {
                    Text(L10n.settingsCarryOnDetail)
                }
                Section {
                    // Off, no show makes a sound (spec/show-sound.md, section 5).
                    Toggle(L10n.settingsPlaySounds, isOn: Binding(
                        get: { model.playsSounds },
                        set: { model.setPlaysSounds($0) }
                    ))
                    .accessibilityIdentifier("play-sounds-toggle")
                } footer: {
                    Text(L10n.settingsPlaySoundsDetail)
                }
            }
            // The row the focus is on grows past the list's own edges: it has room there, and is not cut off.
            .contentMargins(.horizontal, 40, for: .scrollContent)
            .scrollClipDisabled()
            .frame(width: 940)
        }
        .padding(.top, 12)
        .background(Theme.background.ignoresSafeArea())
        .navigationTitle(L10n.settingsTitle)
        .confirmationDialog(
            disconnectTitle,
            isPresented: Binding(get: { disconnecting != nil }, set: { if !$0 { disconnecting = nil } }),
            titleVisibility: .visible,
            presenting: disconnecting
        ) { bridgeID in
            Button(L10n.settingsDisconnect, role: .destructive) {
                model.disconnectBridge(bridgeID)
            }
            Button(L10n.commonCancel, role: .cancel) {}
        } message: { _ in
            Text(model.bridges.count > 1 ? L10n.settingsDisconnectNamedMessage : L10n.settingsDisconnectMessage)
        }
    }

    /// With several bridges the question names the one it is about.
    private var disconnectTitle: String {
        guard model.bridges.count > 1, let bridge = model.bridges.first(where: { $0.id == disconnecting }) else {
            return L10n.settingsDisconnectTitle
        }
        return L10n.settingsDisconnectNamedTitle(bridge.name)
    }

    private var notes: some View {
        VStack(alignment: .leading, spacing: 26) {
            HStack(spacing: 18) {
                BrandDot(size: 20)
                Text(L10n.appName)
                    .font(.headline)
                    .foregroundStyle(Theme.text)
                Text(L10n.commonTwoParts(first: L10n.settingsVersion, second: version))
                    .font(.caption)
                    .foregroundStyle(Theme.secondaryText)
            }
            note(L10n.tvSettingsReadOnlyTitle, L10n.tvSettingsShowsAndSoundsNote)
            note(L10n.settingsShowsSection, L10n.tvSettingsAwakeNote)
            note(L10n.settingsFlashingSection, L10n.tvSettingsFlashingNote)
        }
    }

    private func note(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.callout.weight(.semibold))
                .foregroundStyle(Theme.text)
            Text(text)
                .font(.caption)
                .foregroundStyle(Theme.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder
    private var bridgeSection: some View {
        if model.isDemo, TVLaunch.isForStorePictures {
            // The store's pictures show the screen as it is with a bridge. The buttons do nothing there.
            Section {
                LabeledContent(L10n.commonName, value: L10n.hueBridge)
                LabeledContent(L10n.settingsLights, value: "\(model.lights.count)")
                Button(L10n.settingsRefresh) {}
                Button(L10n.settingsDisconnectBridge, role: .destructive) {}
            } header: {
                Text(L10n.hueBridge)
            } footer: {
                Text(L10n.tvSettingsDisconnectNote)
            }
        } else if model.isDemo {
            Section {
                Button(L10n.settingsLeaveDemo) {
                    model.leaveDemo()
                }
                .accessibilityIdentifier("leave-demo")
            } header: {
                Text(L10n.settingsDemoMode)
            } footer: {
                Text(L10n.settingsDemoNote)
            }
        }
        if model.listsBridges, !TVLaunch.isForStorePictures {
            pairedBridges
        }
    }

    /// The paired bridges, and the button that adds one. Of several, each has its name over it and says how
    /// it is (spec/bridges.md, section 3).
    @ViewBuilder
    private var pairedBridges: some View {
        let bridges = model.bridges
        let several = bridges.count > 1
        ForEach(bridges) { bridge in
            Section {
                if several {
                    LabeledContent(L10n.hueBridge, value: Self.word(for: bridge.state))
                } else {
                    LabeledContent(L10n.commonName, value: bridge.name)
                }
                if let host = bridge.host {
                    LabeledContent(L10n.commonIpAddress, value: host)
                }
                LabeledContent(L10n.settingsLights, value: "\(bridge.lightCount)")
                if bridge.state == .needsPairing {
                    Button(L10n.homePairAgain) {
                        model.beginPairingAgain(with: bridge.id)
                    }
                } else if !model.isDemo {
                    Button(bridge.isRefreshing ? L10n.settingsRefreshing : L10n.settingsRefresh) {
                        Task { await model.refresh(bridgeID: bridge.id) }
                    }
                    .disabled(bridge.isRefreshing)
                }
                Button(L10n.settingsDisconnectBridge, role: .destructive) {
                    disconnecting = bridge.id
                }
                .accessibilityIdentifier("disconnect-\(bridge.id)")
            } header: {
                Text(several ? bridge.name : L10n.hueBridge)
            } footer: {
                if bridge.id == bridges.last?.id {
                    Text(L10n.tvSettingsDisconnectNote)
                }
            }
        }
        Section {
            Button(L10n.settingsAddBridge) {
                model.path.append(.addBridge)
            }
            .accessibilityIdentifier("add-bridge")
        }
    }

    private static func word(for state: BridgeLink.State) -> String {
        switch state {
        case .asking: L10n.homeLoadingLights
        case .reachable: L10n.bridgeStateReachable
        case .unreachable: L10n.bridgeStateUnreachable
        case .needsPairing: L10n.bridgeStateNeedsPairing
        }
    }

    private var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
    }
}
