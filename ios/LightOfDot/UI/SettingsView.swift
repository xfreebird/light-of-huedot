import AppIntents
import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    /// The bridge the question is about, by its id.
    @State private var disconnecting: String?
    @State private var space = ScreenSpace()

    /// A Mac has no screen to keep from locking; there the setting keeps the Mac itself awake.
    private var keepAwakeTitle: String {
        Platform.playsInBackground ? L10n.settingsKeepAwakeMac : L10n.settingsKeepAwake
    }

    private var backgroundNote: String {
        #if os(visionOS)
        // No Lock Screen there, and no Live Activity.
        L10n.settingsBackgroundNoteVision
        #else
        Platform.playsInBackground ? L10n.settingsBackgroundNoteMac : L10n.settingsBackgroundNoteIos
        #endif
    }

    var body: some View {
        container
            .scrollContentBackground(.hidden)
            .measuringScreenSpace($space)
            .pageBackground()
            .navigationTitle(L10n.settingsTitle)
            .inlineTitle()
            .confirmationDialog(
                disconnectTitle,
                isPresented: Binding(get: { disconnecting != nil }, set: { if !$0 { disconnecting = nil } }),
                titleVisibility: .visible,
                presenting: disconnecting
            ) { bridgeID in
                Button(L10n.settingsDisconnect, role: .destructive) {
                    model.disconnectBridge(bridgeID)
                }
                .pressedByCommandDelete()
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

    /// A name and what it is. A Vision Pro would write the second in white whatever the look, and white cannot
    /// be read on the cards of the light one.
    private func fact(_ title: String, _ value: String) -> some View {
        #if os(visionOS)
        LabeledContent {
            Text(value).foregroundStyle(Theme.secondaryText)
        } label: {
            Text(title)
        }
        #else
        LabeledContent(title, value: value)
        #endif
    }

    /// What stands under a section. The system's grey for it is lost on a Vision Pro's glass.
    private func note(_ text: String) -> some View {
        #if os(visionOS)
        Text(text).foregroundStyle(Theme.secondaryText)
        #else
        Text(text)
        #endif
    }

    /// The bridges, and the button that adds one. A bridge by itself is shown as it always was; of several,
    /// each has its name over it and says how it is (spec/bridges.md, section 3).
    @ViewBuilder
    private var bridgeSections: some View {
        let bridges = model.bridges
        let several = bridges.count > 1
        ForEach(bridges) { bridge in
            Section {
                if several {
                    LabeledContent {
                        Text(bridge.state.title)
                            .foregroundStyle(bridge.state == .unreachable || bridge.state == .needsPairing ? Theme.warning : Theme.secondaryText)
                    } label: {
                        Text(L10n.hueBridge)
                    }
                    .accessibilityIdentifier("bridge-state-\(bridge.id)")
                } else {
                    fact(L10n.commonName, bridge.name)
                }
                if let host = bridge.host {
                    fact(L10n.commonIpAddress, host)
                    fact(L10n.settingsBridgeId, bridge.id.uppercased())
                }
                fact(L10n.settingsLights, "\(bridge.lightCount)")
                if bridge.state == .needsPairing || (several && bridge.state == .unreachable) {
                    BridgeWayOut(bridgeID: bridge.id, needsPairing: bridge.state == .needsPairing, isRefreshing: bridge.isRefreshing)
                } else if !model.isDemo {
                    Button(bridge.isRefreshing ? L10n.settingsRefreshing : L10n.settingsRefresh) {
                        Task { await model.refresh(bridgeID: bridge.id) }
                    }
                    .disabled(bridge.isRefreshing)
                }
                Button(L10n.settingsDisconnectBridge, role: .destructive) {
                    disconnecting = bridge.id
                }
                #if os(visionOS)
                .foregroundStyle(Theme.warning)
                #endif
                .accessibilityIdentifier("disconnect-\(bridge.id)")
            } header: {
                Text(several ? bridge.name : L10n.hueBridge)
            } footer: {
                if bridge.id == bridges.last?.id {
                    note(L10n.settingsDisconnectNote)
                }
            }
            .listRowBackground(Theme.surface)
        }
        Section {
            Button(L10n.settingsAddBridge) {
                model.path.append(.addBridge)
            }
            .accessibilityIdentifier("add-bridge")
        }
        .listRowBackground(Theme.surface)
    }

    /// The same sections on both platforms, in the kind of list each one uses for settings.
    @ViewBuilder
    private var container: some View {
        #if os(iOS) || os(visionOS)
        List {
            sections
        }
        // The list scrolls from anywhere in the window, but its rows keep to a readable column.
        .contentMargins(.horizontal, max(0, (space.size.width - 700) / 2), for: .scrollContent)
        #else
        Form {
            sections
        }
        .formStyle(.grouped)
        .contentMargins(.horizontal, max(0, (space.size.width - 740) / 2), for: .scrollContent)
        #endif
    }

    @ViewBuilder
    private var sections: some View {
            if model.isDemo {
                Section {
                    Text(L10n.settingsDemoNote)
                        .foregroundStyle(Theme.secondaryText)
                    Button(L10n.settingsLeaveDemo) {
                        model.leaveDemo()
                    }
                } header: {
                    Text(L10n.settingsDemoMode)
                }
                .listRowBackground(Theme.surface)
            }
            if model.listsBridges {
                bridgeSections
            }

            Section {
                #if os(visionOS)
                // One row each, drawn here. The system's controls for a choice write their words in white
                // there whatever the look, and white cannot be read in the light one.
                ForEach(Appearance.allCases) { appearance in
                    Button {
                        model.setAppearance(appearance)
                    } label: {
                        HStack {
                            Text(appearance.title)
                                .foregroundStyle(Theme.text)
                            Spacer()
                            if appearance == model.appearance {
                                Image(systemName: "checkmark")
                                    .foregroundStyle(Theme.tintedWords)
                                    .accessibilityLabel(L10n.commonSelected)
                            }
                        }
                    }
                }
                #else
                Picker(L10n.settingsAppearance, selection: Binding(
                    get: { model.appearance },
                    set: { model.setAppearance($0) }
                )) {
                    ForEach(Appearance.allCases) { appearance in
                        Text(appearance.title).tag(appearance)
                    }
                }
                // With the focus on it the arrow keys choose, as they move a slider.
                .arrowsMove { step in
                    let all = Appearance.allCases
                    if let index = all.firstIndex(of: model.appearance), all.indices.contains(index + step) {
                        model.setAppearance(all[index + step])
                    }
                }
                #if os(iOS)
                // Three short words fit side by side; the heading above says what they choose.
                .pickerStyle(.segmented)
                .labelsHidden()
                #endif
                #endif
            } header: {
                Text(L10n.settingsAppearance)
            }
            .listRowBackground(Theme.surface)

            // The Hue Bridge carries a show on when the app cannot keep playing (spec/on-the-bridge.md).
            Section {
                Toggle(L10n.settingsCarryOn, isOn: Binding(
                    get: { model.carriesOn },
                    set: { model.setCarriesOn($0) }
                ))
                .accessibilityIdentifier("carry-on-toggle")
                ForEach(model.carryOnRefusals, id: \.self) { bridge in
                    Label(L10n.settingsCarryOnRefused(bridge), systemImage: "exclamationmark.triangle.fill")
                        .font(.subheadline)
                        .foregroundStyle(Theme.warning)
                        .accessibilityIdentifier("carry-on-refused")
                }
            } header: {
                Text(L10n.settingsShowsSection)
            } footer: {
                note(L10n.settingsCarryOnDetail)
            }
            .listRowBackground(Theme.surface)

            // Off, no show makes a sound (spec/show-sound.md, section 5).
            Section {
                Toggle(L10n.settingsPlaySounds, isOn: Binding(
                    get: { model.playsSounds },
                    set: { model.setPlaysSounds($0) }
                ))
                .accessibilityIdentifier("play-sounds-toggle")
            } footer: {
                note(L10n.settingsPlaySoundsDetail)
            }
            .listRowBackground(Theme.surface)

            Section {
                Toggle(L10n.settingsRestoreLights, isOn: Binding(
                    get: { model.restoreOnStop },
                    set: { model.setRestoreOnStop($0) }
                ))
                #if !os(visionOS)
                // A Vision Pro's displays are on for as long as it is worn; there is nothing to keep awake.
                Toggle(keepAwakeTitle, isOn: Binding(
                    get: { model.keepAwake },
                    set: { model.setKeepAwake($0) }
                ))
                #endif
            } footer: {
                note(backgroundNote)
            }
            .listRowBackground(Theme.surface)

            Section {
                Toggle(L10n.syncToggle, isOn: Binding(
                    get: { model.keepsShowsInCloud },
                    set: { model.setKeepsShowsInCloud($0) }
                ))
                if model.keepsShowsInCloud, !model.cloudAccountAvailable {
                    Text(L10n.syncUnavailable)
                        .font(.subheadline)
                        .foregroundStyle(Theme.secondaryText)
                }
                if model.keepsShowsInCloud, model.cloudIsFull {
                    Label(L10n.syncFull, systemImage: "exclamationmark.triangle.fill")
                        .font(.subheadline)
                        .foregroundStyle(Theme.warning)
                }
                // A sound that iCloud did not take stays on this device, and nothing else changes.
                if model.keepsShowsInCloud, model.cloudSoundsHaveNoRoom {
                    Label(L10n.syncSoundsNoRoom, systemImage: "exclamationmark.triangle.fill")
                        .font(.subheadline)
                        .foregroundStyle(Theme.warning)
                        .accessibilityIdentifier("sync-sounds-no-room")
                }
                if model.keepsShowsInCloud, model.cloudSoundsTooLarge {
                    Label(L10n.syncSoundsTooLarge, systemImage: "exclamationmark.triangle.fill")
                        .font(.subheadline)
                        .foregroundStyle(Theme.warning)
                        .accessibilityIdentifier("sync-sounds-too-large")
                }
            } header: {
                Text(L10n.syncTitle)
            } footer: {
                note(model.syncsSounds ? L10n.syncNoteWithSounds : L10n.syncNote)
            }
            .listRowBackground(Theme.surface)

            Section {
                Text(L10n.settingsFlashingNote)
                    .font(.subheadline)
                    .foregroundStyle(Theme.secondaryText)
            } header: {
                Text(L10n.settingsFlashingSection)
            }
            .listRowBackground(Theme.surface)

            Section {
                Text(L10n.settingsSiriNote)
                    .font(.subheadline)
                    .foregroundStyle(Theme.secondaryText)
                #if os(iOS) || os(visionOS)
                ShortcutsLink()
                    .shortcutsLinkStyle(.automaticOutline)
                    .frame(maxWidth: .infinity)
                #endif
            } header: {
                Text(L10n.settingsSiriSection)
            }
            .listRowBackground(Theme.surface)

            Section {
                fact(L10n.settingsVersion, Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0")
            } header: {
                Text(L10n.settingsAboutSection)
            }
            .listRowBackground(Theme.surface)
    }
}
