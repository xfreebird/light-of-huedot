import CAdwaita
import Foundation

/// Where shows play: a button that says the current place, and the list of places it opens, from which
/// another one is chosen (spec/rooms.md). Choosing one never stops anything. A place that plays says what it
/// plays, and has a button that stops it.
@MainActor
final class PlacePicker {
    let button = gtk_menu_button_new()!
    private let model: AppModel
    private let popover = gtk_popover_new()!
    private let list = vbox(spacing: 6)
    private var rows: [Widget: String] = [:]
    private var watchers: [Watcher] = []

    /// The places as the list shows them. With one bridge there is one part without a heading; several
    /// bridges have a part each, under the bridge's name (spec/bridges.md, section 2).
    struct Part {
        var heading: String?
        /// Nil with one bridge.
        var bridge: BridgeStatus?
        var places: [HueGroup]
    }

    private var parts: [Part] {
        let list = model.placeList
        guard list.several else { return [Part(places: list.all)] }
        let bridges = model.bridges
        return list.sections.map { section in
            Part(heading: section.name, bridge: bridges.first { $0.id == section.id }, places: section.places)
        }
    }

    /// - Parameter opensFor: whether `model.showsPlaces` is meant for this one: the screen it is on is the
    ///   one that is seen.
    init(model: AppModel, opensFor: @escaping () -> Bool) {
        self.model = model
        addClasses(button, "huedot-chip-button")
        gtk_widget_set_valign(button, GTK_ALIGN_CENTER)
        gtk_widget_set_tooltip_text(button, L10n.homeChoosePlaceHint)
        // A place with its bridge's name can be long: in a narrow window it is cut, and the window stays narrow.
        gtk_menu_button_set_can_shrink(button.cast(), 1)

        let content = vbox(spacing: 8)
        setMargins(content, all: 8)
        append(content, label(L10n.homePlacePickerTitle, "heading"), list)
        // A home with many rooms scrolls.
        let scroller = gtk_scrolled_window_new()!
        gtk_scrolled_window_set_policy(scroller.cast(), GTK_POLICY_NEVER, GTK_POLICY_AUTOMATIC)
        gtk_scrolled_window_set_max_content_height(scroller.cast(), 460)
        gtk_scrolled_window_set_propagate_natural_height(scroller.cast(), 1)
        gtk_scrolled_window_set_propagate_natural_width(scroller.cast(), 1)
        gtk_scrolled_window_set_child(scroller.cast(), content)
        gtk_popover_set_child(popover.cast(), scroller)
        gtk_menu_button_set_popover(button.cast(), popover)

        // The list opens with the focus on the current place.
        onSignal(popover, "map") { [weak self] in
            onMainLoop {
                MainActor.assumeIsolated { self?.focusCurrent() }
            }
        }
        onSignal(popover, "closed") { [weak self] in
            self?.model.showsPlaces = false
        }
        watchers = [
            Watcher { [weak self] in self?.showCurrent() },
            Watcher { [weak self] in self?.showPlaces() },
            Watcher { [weak self] in
                guard let self, self.model.showsPlaces, opensFor() else { return }
                after(milliseconds: 100) { [weak self] in
                    guard let self, gtk_widget_get_mapped(self.button) != 0 else { return }
                    gtk_menu_button_popup(self.button.cast())
                }
            },
        ]
        keepAlive(self, with: button)
    }

    private func showCurrent() {
        let title: String
        if let group = model.selectedGroup {
            title = L10n.commonTwoParts(first: model.name(of: group), second: lightCount(group.lightIDs.count, demo: model.isDemo))
        } else {
            title = model.isRefreshing ? L10n.homeLoadingLights : L10n.homeNoLightsFound
        }
        gtk_menu_button_set_label(button.cast(), title)
        // With several bridges the list also says what is wrong with one that has no places now.
        gtk_widget_set_sensitive(button, model.groups.isEmpty && !model.placeList.several ? 0 : 1)
    }

    private func showPlaces() {
        let parts = parts
        let selected = model.selectedGroup?.id
        let sessions = Dictionary(model.sessions.map { ($0.place.id, $0) }, uniquingKeysWith: { first, _ in first })
        keepingFocus(in: list) {
            removeChildren(list)
            rows = [:]
            for part in parts {
                if let heading = part.heading {
                    let title = label(heading, "huedot-secondary", "heading")
                    setMargins(title, top: 6, start: 10, end: 10)
                    append(list, title)
                }
                if part.places.isEmpty {
                    if let bridge = part.bridge { append(list, withoutPlaces(bridge)) }
                    continue
                }
                let box = gtk_list_box_new()!
                gtk_list_box_set_selection_mode(box.cast(), GTK_SELECTION_NONE)
                addClasses(box, "huedot-rows")
                for group in part.places {
                    let row = row(for: group, session: sessions[group.id], isSelected: group.id == selected, several: parts.count > 1)
                    rows[row] = group.id
                    gtk_list_box_append(box.cast(), row)
                }
                onSignal(box, "row-activated") { [weak self] (row: UnsafeMutableRawPointer?) in
                    MainActor.assumeIsolated {
                        guard let self, let row, let id = self.rows[row.widget] else { return }
                        gtk_menu_button_popdown(self.button.cast())
                        self.model.select(groupID: id)
                    }
                }
                append(list, box)
            }
        }
    }

    /// What stands under a bridge that has no places at this moment: what is wrong with it, and the way out.
    private func withoutPlaces(_ bridge: BridgeStatus) -> Widget {
        let state = label(bridge.state == .reachable ? L10n.homeNoDimmableLights : bridge.state.title, wraps: true)
        gtk_widget_set_hexpand(state, 1)
        setClass(state, bridge.state.isTrouble ? "huedot-warning-text" : "huedot-secondary", true)
        let line = hbox(spacing: 12)
        setMargins(line, top: 4, bottom: 8, start: 10, end: 10)
        append(line, state)
        if bridge.state.isTrouble {
            append(line, wayOutButton(model, bridgeID: bridge.id, needsPairing: bridge.state == .needsPairing, isRefreshing: bridge.isRefreshing) { [weak self] in
                guard let self else { return }
                gtk_menu_button_popdown(self.button.cast())
            })
        }
        return line
    }

    private func row(for group: HueGroup, session: PlaySession?, isSelected: Bool, several: Bool) -> Widget {
        let kind = switch group.kind {
        // All the lights of one bridge of several, which are not the whole home.
        case .home: several ? L10n.hueBridge : L10n.placeWholeHome
        case .room: L10n.placeRoom
        case .zone: L10n.placeZone
        }
        let content = hbox(spacing: 12)
        let words = vbox(spacing: 0)
        gtk_widget_set_hexpand(words, 1)
        gtk_widget_set_valign(words, GTK_ALIGN_CENTER)
        let detail = L10n.commonTwoParts(first: kind, second: lightCount(group.lightIDs.count, demo: model.isDemo))
        var said = L10n.commonTwoParts(first: group.name, second: detail)
        append(words, label(group.name, "huedot-card-name"), label(detail, "huedot-secondary", "caption"))
        if let session {
            let state = L10n.commonTwoParts(first: session.show.name, second: session.stateWord)
            append(words, label(state, "huedot-accent", "caption"))
            said = L10n.commonTwoParts(first: said, second: state)
        }
        append(content, words)
        if isSelected {
            let tick = gtk_image_new_from_icon_name("object-select-symbolic")!
            addClasses(tick, "huedot-accent")
            append(content, tick)
            said = L10n.commonTwoParts(first: said, second: L10n.commonSelected)
        }
        if let session {
            append(content, stopButton(model, session))
        }
        let row = gtk_list_box_row_new()!
        gtk_list_box_row_set_child(row.cast(), content)
        gtk_widget_set_size_request(row, 280, -1)
        setAccessibleLabel(row, said)
        setFocusKey(row, "place " + group.id)
        return row
    }

    private func focusCurrent() {
        guard let row = rows.first(where: { $0.value == model.selectedGroup?.id })?.key else { return }
        gtk_widget_grab_focus(row)
    }
}

/// The round button that stops the show of one place.
@MainActor
func stopButton(_ model: AppModel, _ session: PlaySession) -> Widget {
    let id = session.place.id
    let stop = iconButton(
        "media-playback-stop-symbolic", L10n.playingStopIn(name: session.show.name, place: session.place.name), "circular", "huedot-stop"
    ) {
        model.stop(placeID: id)
    }
    gtk_widget_set_valign(stop, GTK_ALIGN_CENTER)
    setFocusKey(stop, "stop " + id)
    return stop
}
