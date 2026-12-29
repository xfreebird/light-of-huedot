import CAdwaita
import Foundation

/// The settings: the bridges (or demo mode), light or dark, what happens around a show, and the notes.
@MainActor
final class SettingsPage {
    private(set) var page: Widget!
    private unowned let host: AppWindow
    private var model: AppModel { host.model }
    private var watcher: Watcher?
    private var quiet = false

    private let demo = adw_preferences_group_new()!
    /// The bridges, a section each, and the row that adds one.
    private let bridges = adw_preferences_group_new()!
    private let bridgeList = vbox(spacing: 24)
    private var sections: [BridgeSection] = []
    private let adding = adw_preferences_group_new()!
    private let addBridge = pressableRow(L10n.settingsAddBridge)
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

        // The bridges the app is paired with. A page takes its groups in the order they come and none in
        // between, so the bridges, of which there may be more or fewer later, are in a group of their own.
        adw_preferences_group_add(bridges.cast(), bridgeList)
        adw_preferences_page_add(content.cast(), bridges.cast())
        onSignal(addBridge, "activated") { [weak self] in
            self?.model.path.append(.addBridge)
        }
        adw_action_row_add_suffix(addBridge.cast(), gtk_image_new_from_icon_name("go-next-symbolic"))
        adw_preferences_group_add(adding.cast(), addBridge)
        adw_preferences_page_add(content.cast(), adding.cast())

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

    // MARK: - The bridges

    private func showBridges() {
        let listed = model.listsBridges ? model.bridges : []
        gtk_widget_set_visible(bridges, listed.isEmpty ? 0 : 1)
        gtk_widget_set_visible(adding, model.listsBridges ? 1 : 0)
        if listed.map(\.id) != sections.map(\.id) {
            removeChildren(bridgeList)
            sections = listed.map { bridge in
                BridgeSection(model: model, id: bridge.id) { [weak self] in self?.askToDisconnect(bridge.id) }
            }
            sections.forEach { append(bridgeList, $0.root) }
        }
        for (section, bridge) in zip(sections, listed) {
            section.show(bridge, several: listed.count > 1, isLast: bridge.id == listed.last?.id, isDemo: model.isDemo)
        }
    }

    /// With several bridges the question names the one it is about, and says that the others play on.
    private func askToDisconnect(_ id: String) {
        guard let bridge = model.bridges.first(where: { $0.id == id }) else { return }
        let several = model.bridges.count > 1
        host.confirm(
            title: several ? L10n.settingsDisconnectNamedTitle(bridge.name) : L10n.settingsDisconnectTitle,
            message: several ? L10n.settingsDisconnectNamedMessage : L10n.settingsDisconnectMessage,
            confirm: L10n.settingsDisconnect
        ) { [weak self] in
            self?.model.disconnectBridge(id)
            // The row that was pressed is gone when the question has closed; the focus goes to the next one.
            after(milliseconds: 400) { [weak self] in
                MainActor.assumeIsolated {
                    guard let self, gtk_widget_get_mapped(self.addBridge) != 0, focusedWidget(near: self.addBridge) == nil else { return }
                    gtk_widget_grab_focus(self.addBridge)
                }
            }
        }
    }

    /// A row that says one thing: its name small above, the value under it.
    fileprivate static func valueRow(_ title: String) -> Widget {
        let row = adw_action_row_new()!
        adw_preferences_row_set_title(row.cast(), title)
        adw_preferences_row_set_use_markup(row.cast(), 0)
        addClasses(row, "property")
        adw_action_row_set_subtitle_selectable(row.cast(), 1)
        return row
    }

    /// A row that is pressed like a button.
    fileprivate static func actionRow(_ title: String, destructive: Bool = false, action: @escaping () -> Void) -> Widget {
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
        showBridges()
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

/// One bridge in the settings. A bridge by itself is shown as it always was; of several, each has its name
/// over it and says how it is (spec/bridges.md, section 3).
@MainActor
private final class BridgeSection {
    let id: String
    let root: Widget = adw_preferences_group_new()!.widget
    private let name = SettingsPage.valueRow(L10n.commonName)
    private let state = SettingsPage.valueRow(L10n.hueBridge)
    private let address = SettingsPage.valueRow(L10n.commonIpAddress)
    private let identifier = SettingsPage.valueRow(L10n.settingsBridgeId)
    private let lights = SettingsPage.valueRow(L10n.settingsLights)
    /// Asks the bridge again, or pairs with it again when nothing else helps.
    private let way = pressableRow(L10n.settingsRefresh)
    private let note = label(L10n.settingsDisconnectNote, "huedot-secondary", wraps: true)
    private var needsPairing = false

    init(model: AppModel, id: String, disconnect: @escaping () -> Void) {
        self.id = id
        for row in [name, state, address, identifier, lights, way] {
            adw_preferences_group_add(root.cast(), row)
        }
        onSignal(way, "activated") { [weak self] in
            takeWayOut(model, bridgeID: id, needsPairing: self?.needsPairing ?? false)
        }
        adw_preferences_group_add(root.cast(), SettingsPage.actionRow(L10n.settingsDisconnectBridge, destructive: true, action: disconnect))
        setMargins(note, top: 10)
        adw_preferences_group_add(root.cast(), note)
    }

    func show(_ bridge: BridgeStatus, several: Bool, isLast: Bool, isDemo: Bool) {
        adw_preferences_group_set_title(root.cast(), several ? escaped(bridge.name) : L10n.hueBridge)
        adw_action_row_set_subtitle(name.cast(), bridge.name)
        gtk_widget_set_visible(name, several ? 0 : 1)
        adw_action_row_set_subtitle(state.cast(), bridge.state.title)
        setClass(state, "huedot-trouble", bridge.state.isTrouble)
        gtk_widget_set_visible(state, several ? 1 : 0)
        // A bridge of demo mode is nowhere.
        adw_action_row_set_subtitle(address.cast(), bridge.host ?? "")
        gtk_widget_set_visible(address, bridge.host == nil ? 0 : 1)
        adw_action_row_set_subtitle(identifier.cast(), bridge.id.uppercased())
        gtk_widget_set_visible(identifier, bridge.host == nil ? 0 : 1)
        adw_action_row_set_subtitle(lights.cast(), String(bridge.lightCount))

        needsPairing = bridge.state == .needsPairing
        let title = needsPairing || (several && bridge.state == .unreachable)
            ? wayOutTitle(needsPairing: needsPairing, isRefreshing: bridge.isRefreshing)
            : bridge.isRefreshing ? L10n.settingsRefreshing : L10n.settingsRefresh
        adw_preferences_row_set_title(way.cast(), title)
        gtk_widget_set_visible(way, isDemo ? 0 : 1)
        // About every bridge, so it is said once: over the one there is, or under the last of several.
        adw_preferences_group_set_description(root.cast(), several ? nil : L10n.settingsDisconnectNote)
        gtk_widget_set_visible(note, several && isLast ? 1 : 0)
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
