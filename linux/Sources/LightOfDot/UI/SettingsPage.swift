import CAdwaita
import Foundation

/// The settings: the bridge (or demo mode), light or dark, what happens around a show, and the notes.
@MainActor
final class SettingsPage {
    private(set) var page: Widget!
    private unowned let host: AppWindow
    private var model: AppModel { host.model }
    private var watcher: Watcher?
    private var quiet = false

    private let demo = adw_preferences_group_new()!
    private let bridge = adw_preferences_group_new()!
    private let bridgeName = SettingsPage.valueRow(L10n.commonName)
    private let bridgeAddress = SettingsPage.valueRow(L10n.commonIpAddress)
    private let bridgeID = SettingsPage.valueRow(L10n.settingsBridgeId)
    private let bridgeLights = SettingsPage.valueRow(L10n.settingsLights)
    private let refresh = pressableRow(L10n.settingsRefresh)
    private let appearance = adw_combo_row_new()!
    private let carriesOn = adw_switch_row_new()!
    private let refused = label("", "huedot-warning-text", wraps: true)
    private let refusedRow = adw_preferences_row_new()!
    private let playsSounds = adw_switch_row_new()!
    private let restore = adw_switch_row_new()!
    private let awake = adw_switch_row_new()!

    init(host: AppWindow) {
        self.host = host
        let content = adw_preferences_page_new()!

        // Demo mode, and the way out of it.
        adw_preferences_group_set_title(demo.cast(), L10n.settingsDemoMode)
        adw_preferences_group_set_description(demo.cast(), L10n.settingsDemoNote)
        adw_preferences_group_add(demo.cast(), SettingsPage.actionRow(L10n.settingsLeaveDemo) { [weak self] in
            self?.model.leaveDemo()
        })
        adw_preferences_page_add(content.cast(), demo.cast())

        // The bridge the app is paired with.
        adw_preferences_group_set_title(bridge.cast(), L10n.hueBridge)
        adw_preferences_group_set_description(bridge.cast(), L10n.settingsDisconnectNote)
        for row in [bridgeName, bridgeAddress, bridgeID, bridgeLights] {
            adw_preferences_group_add(bridge.cast(), row)
        }
        onSignal(refresh, "activated") { [weak self] in
            guard let self, !self.model.isRefreshing else { return }
            Task { await self.model.refresh() }
        }
        adw_preferences_group_add(bridge.cast(), refresh)
        let disconnect = SettingsPage.actionRow(L10n.settingsDisconnectBridge, destructive: true) { [weak self] in
            guard let self else { return }
            self.host.confirm(title: L10n.settingsDisconnectTitle, message: L10n.settingsDisconnectMessage, confirm: L10n.settingsDisconnect) { [weak self] in
                if let id = self?.model.bridges.first?.id { self?.model.disconnectBridge(id) }
            }
        }
        adw_preferences_group_add(bridge.cast(), disconnect)
        adw_preferences_page_add(content.cast(), bridge.cast())

        // Light, dark, or as the desktop has it.
        let look = adw_preferences_group_new()!
        adw_preferences_row_set_title(appearance.cast(), L10n.settingsAppearance)
        let choices = gtk_string_list_new(nil)!
        for choice in Appearance.allCases {
            gtk_string_list_append(choices, choice.title)
        }
        adw_combo_row_set_model(appearance.cast(), choices.cast())
        g_object_unref(choices.raw)
        onSignal(appearance, "notify::selected") { [weak self] (_: UnsafeMutableRawPointer?) in
            MainActor.assumeIsolated {
                guard let self, !self.quiet else { return }
                let index = Int(adw_combo_row_get_selected(self.appearance.cast()))
                guard Appearance.allCases.indices.contains(index) else { return }
                self.model.setAppearance(Appearance.allCases[index])
            }
        }
        adw_preferences_group_add(look.cast(), appearance)
        adw_preferences_page_add(content.cast(), look.cast())

        // Around a show.
        let shows = adw_preferences_group_new()!
        adw_preferences_group_set_title(shows.cast(), L10n.settingsShowsSection)
        adw_preferences_group_set_description(shows.cast(), L10n.settingsBackgroundNoteWindows)
        // The Hue Bridge goes on with the shows when the app cannot (spec/on-the-bridge.md).
        adw_preferences_row_set_title(carriesOn.cast(), L10n.settingsCarryOn)
        adw_action_row_set_subtitle(carriesOn.cast(), L10n.settingsCarryOnDetail)
        onSignal(carriesOn, "notify::active") { [weak self] (_: UnsafeMutableRawPointer?) in
            MainActor.assumeIsolated {
                guard let self, !self.quiet else { return }
                self.model.setCarriesOn(adw_switch_row_get_active(self.carriesOn.cast()) != 0)
            }
        }
        setMargins(refused, all: 12)
        gtk_list_box_row_set_child(refusedRow.cast(), refused)
        gtk_list_box_row_set_activatable(refusedRow.cast(), 0)
        gtk_widget_set_focusable(refusedRow, 0)
        // Off, no show makes a sound (spec/show-sound.md, section 5).
        adw_preferences_row_set_title(playsSounds.cast(), L10n.settingsPlaySounds)
        adw_action_row_set_subtitle(playsSounds.cast(), L10n.settingsPlaySoundsDetail)
        onSignal(playsSounds, "notify::active") { [weak self] (_: UnsafeMutableRawPointer?) in
            MainActor.assumeIsolated {
                guard let self, !self.quiet else { return }
                self.model.setPlaysSounds(adw_switch_row_get_active(self.playsSounds.cast()) != 0)
            }
        }
        adw_preferences_row_set_title(restore.cast(), L10n.settingsRestoreLights)
        adw_action_row_set_subtitle(restore.cast(), L10n.settingsRestoreLightsDetail)
        onSignal(restore, "notify::active") { [weak self] (_: UnsafeMutableRawPointer?) in
            MainActor.assumeIsolated {
                guard let self, !self.quiet else { return }
                self.model.setRestoreOnStop(adw_switch_row_get_active(self.restore.cast()) != 0)
            }
        }
        adw_preferences_row_set_title(awake.cast(), L10n.settingsKeepAwake)
        adw_action_row_set_subtitle(awake.cast(), L10n.settingsKeepAwakeDetail)
        onSignal(awake, "notify::active") { [weak self] (_: UnsafeMutableRawPointer?) in
            MainActor.assumeIsolated {
                guard let self, !self.quiet else { return }
                self.model.setKeepAwake(adw_switch_row_get_active(self.awake.cast()) != 0)
            }
        }
        adw_preferences_group_add(shows.cast(), carriesOn)
        adw_preferences_group_add(shows.cast(), refusedRow)
        adw_preferences_group_add(shows.cast(), playsSounds)
        adw_preferences_group_add(shows.cast(), restore)
        adw_preferences_group_add(shows.cast(), awake)
        adw_preferences_page_add(content.cast(), shows.cast())

        // Flashing lights.
        let flashing = adw_preferences_group_new()!
        adw_preferences_group_set_title(flashing.cast(), L10n.settingsFlashingSection)
        adw_preferences_group_set_description(flashing.cast(), L10n.settingsFlashingNote)
        adw_preferences_page_add(content.cast(), flashing.cast())

        let about = adw_preferences_group_new()!
        adw_preferences_group_set_title(about.cast(), L10n.settingsAboutSection)
        let version = SettingsPage.valueRow(L10n.settingsVersion)
        adw_action_row_set_subtitle(version.cast(), AppVersion.current)
        adw_preferences_group_add(about.cast(), version)
        adw_preferences_page_add(content.cast(), about.cast())

        page = navigationPage(title: L10n.settingsTitle, content: content).page
        watcher = Watcher { [weak self] in self?.show() }
        keepAlive(self, with: page)
    }

    /// A row that says one thing: its name small above, the value under it.
    private static func valueRow(_ title: String) -> Widget {
        let row = adw_action_row_new()!
        adw_preferences_row_set_title(row.cast(), title)
        adw_preferences_row_set_use_markup(row.cast(), 0)
        addClasses(row, "property")
        adw_action_row_set_subtitle_selectable(row.cast(), 1)
        return row
    }

    /// A row that is pressed like a button.
    private static func actionRow(_ title: String, destructive: Bool = false, action: @escaping () -> Void) -> Widget {
        let row = pressableRow(title)
        if destructive {
            addClasses(row, "error")
        }
        onSignal(row, "activated", action)
        return row
    }

    private func show() {
        quiet = true
        defer { quiet = false }
        gtk_widget_set_visible(demo, model.isDemo ? 1 : 0)
        let paired = model.isDemo ? nil : model.bridges.first
        gtk_widget_set_visible(bridge, paired == nil ? 0 : 1)
        if let paired {
            adw_action_row_set_subtitle(bridgeName.cast(), paired.name)
            adw_action_row_set_subtitle(bridgeAddress.cast(), paired.host ?? "")
            adw_action_row_set_subtitle(bridgeID.cast(), paired.id.uppercased())
            adw_action_row_set_subtitle(bridgeLights.cast(), String(model.lights.filter(\.supportsDimming).count))
            adw_preferences_row_set_title(refresh.cast(), model.isRefreshing ? L10n.settingsRefreshing : L10n.settingsRefresh)
        }
        if let index = Appearance.allCases.firstIndex(of: model.appearance) {
            adw_combo_row_set_selected(appearance.cast(), guint(index))
        }
        adw_switch_row_set_active(carriesOn.cast(), model.carriesOn ? 1 : 0)
        // A line for each bridge that could not.
        let refusals = model.carryOnRefusals
        gtk_widget_set_visible(refusedRow, refusals.isEmpty ? 0 : 1)
        setText(refused, refusals.map(L10n.settingsCarryOnRefused).joined(separator: "\n"))
        adw_switch_row_set_active(playsSounds.cast(), model.playsSounds ? 1 : 0)
        adw_switch_row_set_active(restore.cast(), model.restoreOnStop ? 1 : 0)
        adw_switch_row_set_active(awake.cast(), model.keepAwake ? 1 : 0)
    }
}

/// A row of a list that can be pressed.
func pressableRow(_ title: String) -> Widget {
    let row = adw_action_row_new()!
    adw_preferences_row_set_title(row.cast(), title)
    adw_preferences_row_set_use_markup(row.cast(), 0)
    gtk_list_box_row_set_activatable(row.cast(), 1)
    return row
}

/// The version of the app, as its packages name it.
enum AppVersion {
    static let current = "1.0.0"
}
