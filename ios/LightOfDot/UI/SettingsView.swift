import AppIntents
import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var confirmingDisconnect = false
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
                L10n.settingsDisconnectTitle,
                isPresented: $confirmingDisconnect,
                titleVisibility: .visible
            ) {
                Button(L10n.settingsDisconnect, role: .destructive) {
                    model.disconnectBridge()
                }
                Button(L10n.commonCancel, role: .cancel) {}
            } message: {
                Text(L10n.settingsDisconnectMessage)
            }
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
            } else if let bridge = model.bridge {
                Section {
                    LabeledContent(L10n.commonName, value: bridge.name)
                    LabeledContent(L10n.commonIpAddress, value: bridge.host)
                    LabeledContent(L10n.settingsBridgeId, value: bridge.id.uppercased())
                    LabeledContent(L10n.settingsLights, value: "\(model.lights.filter(\.supportsDimming).count)")
                    Button(model.isRefreshing ? L10n.settingsRefreshing : L10n.settingsRefresh) {
                        Task { await model.refresh() }
                    }
                    .disabled(model.isRefreshing)
                    Button(L10n.settingsDisconnectBridge, role: .destructive) {
                        confirmingDisconnect = true
                    }
                } header: {
                    Text(L10n.hueBridge)
                } footer: {
                    Text(L10n.settingsDisconnectNote)
                }
                .listRowBackground(Theme.surface)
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
                                    .foregroundStyle(Theme.accent)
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
                if let bridge = model.carryOnRefusal {
                    Label(L10n.settingsCarryOnRefused(bridge), systemImage: "exclamationmark.triangle.fill")
                        .font(.subheadline)
                        .foregroundStyle(Theme.warning)
                        .accessibilityIdentifier("carry-on-refused")
                }
            } header: {
                Text(L10n.settingsShowsSection)
            } footer: {
                Text(L10n.settingsCarryOnDetail)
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
                Text(L10n.settingsPlaySoundsDetail)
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
                Text(backgroundNote)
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
                Text(model.syncsSounds ? L10n.syncNoteWithSounds : L10n.syncNote)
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
                LabeledContent(L10n.settingsVersion, value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0")
            } header: {
                Text(L10n.settingsAboutSection)
            }
            .listRowBackground(Theme.surface)
    }
}
