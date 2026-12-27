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
        Platform.playsInBackground ? L10n.settingsBackgroundNoteMac : L10n.settingsBackgroundNoteIos
    }

    var body: some View {
        container
            .scrollContentBackground(.hidden)
            .measuringScreenSpace($space)
            .background(Theme.background.ignoresSafeArea())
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
        #if os(iOS)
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
                Picker(L10n.settingsAppearance, selection: Binding(
                    get: { model.appearance },
                    set: { model.setAppearance($0) }
                )) {
                    ForEach(Appearance.allCases) { appearance in
                        Text(appearance.title).tag(appearance)
                    }
                }
                #if os(iOS)
                // Three short words fit side by side; the heading above says what they choose.
                .pickerStyle(.segmented)
                .labelsHidden()
                #endif
            } header: {
                Text(L10n.settingsAppearance)
            }
            .listRowBackground(Theme.surface)

            Section {
                Toggle(L10n.settingsRestoreLights, isOn: Binding(
                    get: { model.restoreOnStop },
                    set: { model.setRestoreOnStop($0) }
                ))
                Toggle(keepAwakeTitle, isOn: Binding(
                    get: { model.keepAwake },
                    set: { model.setKeepAwake($0) }
                ))
            } header: {
                Text(L10n.settingsShowsSection)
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
            } header: {
                Text(L10n.syncTitle)
            } footer: {
                Text(L10n.syncNote)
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
                #if os(iOS)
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
