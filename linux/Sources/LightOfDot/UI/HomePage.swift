import CAdwaita
import Foundation

/// The home screen: every show as a card with its picture, the shows the person made, where shows play,
/// and what is playing now.
@MainActor
final class HomePage {
    private(set) var page: Widget!
    private unowned let host: AppWindow
    private var model: AppModel { host.model }
    private var watchers: [Watcher] = []

    private let chip = gtk_menu_button_new()!
    private let places = vbox(spacing: 2)
    private let banner = hbox(spacing: 12)
    private let bannerText = label("", wraps: true)
    private var bannerButton: Widget!
    private let ownHint = label(L10n.homeYourShowsHint, "huedot-secondary", wraps: true)
    private let builtIn = HomePage.grid()
    private let own = HomePage.grid()
    private var builtInCards: [ShowCard] = []
    private var ownCards: [ShowCard] = []
    private let nowPlaying = gtk_revealer_new()!
    private let nowPlayingName = label("", "huedot-card-name")
    private let nowPlayingPlace = label("", "huedot-secondary")

    init(host: AppWindow) {
        self.host = host
        let content = vbox(spacing: 18)
        setMargins(content, top: 4, bottom: 28, start: 20, end: 20)

        // The name of the app and where shows play.
        let brand = label(L10n.appName, "huedot-brand")
        gtk_widget_set_hexpand(brand, 1)
        addClasses(chip, "huedot-chip-button")
        gtk_widget_set_valign(chip, GTK_ALIGN_CENTER)
        gtk_widget_set_tooltip_text(chip, L10n.homeChoosePlaceHint)
        let popover = gtk_popover_new()!
        let picker = vbox(spacing: 8)
        setMargins(picker, all: 8)
        append(picker, label(L10n.homePlacePickerTitle, "heading"), places)
        gtk_popover_set_child(popover.cast(), picker)
        gtk_menu_button_set_popover(chip.cast(), popover)
        let header = hbox(spacing: 12)
        append(header, brand, chip)

        // What is wrong with the connection, when something is.
        addClasses(banner, "huedot-banner")
        gtk_widget_set_hexpand(bannerText, 1)
        bannerButton = button("", "pill") { [weak self] in
            guard let self else { return }
            if self.model.needsPairing {
                self.model.beginPairingAgain()
            } else {
                Task { await self.model.refresh() }
            }
        }
        gtk_widget_set_valign(bannerButton, GTK_ALIGN_CENTER)
        let warning = gtk_image_new_from_icon_name("dialog-warning-symbolic")!
        addClasses(warning, "warning")
        append(banner, warning, bannerText, bannerButton)

        // The shows that come with the app.
        for config in ShowCatalog.all {
            let card = ShowCard(config: config)
            builtInCards.append(card)
            gtk_flow_box_append(builtIn.cast(), card.root)
        }
        onChildActivated(builtIn) { [weak self] index in
            MainActor.assumeIsolated {
                guard let self, index < self.builtInCards.count else { return }
                self.model.path = [.show(self.builtInCards[index].config.id)]
            }
        }

        // The shows the person made, and the two ways to get another.
        let ownTitle = label(L10n.homeYourShows, "title-2")
        setMargins(ownTitle, top: 10)
        onChildActivated(own) { [weak self] index in
            MainActor.assumeIsolated {
                self?.activateOwn(index)
            }
        }

        append(content, header, banner, builtIn, ownTitle, ownHint, own)

        // What plays now, at the bottom whatever is scrolled.
        let bar = hbox(spacing: 12)
        addClasses(bar, "huedot-bar")
        let words = vbox(spacing: 0)
        gtk_widget_set_hexpand(words, 1)
        gtk_widget_set_valign(words, GTK_ALIGN_CENTER)
        append(words, nowPlayingName, nowPlayingPlace)
        let open = gtk_gesture_click_new()!
        onPressed(open) { [weak self] _, _ in
            MainActor.assumeIsolated {
                guard let self, let id = self.model.activeShowID else { return }
                self.model.path = [.show(id)]
            }
        }
        gtk_widget_add_controller(words, open.cast())
        let stop = iconTextButton("media-playback-stop-symbolic", L10n.commonStop, "pill", "huedot-stop") { [weak self] in
            self?.model.stopShow()
        }
        append(bar, words, stop)
        let barClamp = adw_clamp_new()!
        adw_clamp_set_maximum_size(barClamp.cast(), 620)
        adw_clamp_set_child(barClamp.cast(), bar)
        setMargins(barClamp, top: 6, bottom: 12, start: 16, end: 16)
        gtk_revealer_set_child(nowPlaying.cast(), barClamp)
        gtk_revealer_set_transition_type(nowPlaying.cast(), GTK_REVEALER_TRANSITION_TYPE_SLIDE_UP)

        let view = adw_toolbar_view_new()!
        let top = adw_header_bar_new()!
        adw_header_bar_set_show_title(top.cast(), 0)
        adw_header_bar_pack_end(top.cast(), iconButton("emblem-system-symbolic", L10n.settingsTitle) { [weak self] in
            self?.model.path = [.settings]
        })
        adw_toolbar_view_add_top_bar(view.cast(), top)
        adw_toolbar_view_add_bottom_bar(view.cast(), nowPlaying)
        adw_toolbar_view_set_content(view.cast(), scrolledPage(content, maximumWidth: 1_120))
        page = adw_navigation_page_new(view, L10n.appName).widget

        watchers = [
            Watcher { [weak self] in self?.showPlace() },
            Watcher { [weak self] in self?.showBanner() },
            Watcher { [weak self] in self?.showOwn() },
            Watcher { [weak self] in self?.showPlaying() },
        ]
        keepAlive(self, with: page)
    }

    private static func grid() -> Widget {
        let grid = gtk_flow_box_new()!
        gtk_flow_box_set_homogeneous(grid.cast(), 1)
        gtk_flow_box_set_min_children_per_line(grid.cast(), 1)
        gtk_flow_box_set_max_children_per_line(grid.cast(), 4)
        gtk_flow_box_set_column_spacing(grid.cast(), 14)
        gtk_flow_box_set_row_spacing(grid.cast(), 14)
        gtk_flow_box_set_selection_mode(grid.cast(), GTK_SELECTION_NONE)
        gtk_flow_box_set_activate_on_single_click(grid.cast(), 1)
        gtk_widget_set_valign(grid, GTK_ALIGN_START)
        addClasses(grid, "huedot-grid")
        return grid
    }

    // MARK: - Where shows play

    private func showPlace() {
        let title: String
        if let group = model.selectedGroup {
            title = L10n.commonTwoParts(first: group.name, second: lightCount(group.lightIDs.count, demo: model.isDemo))
        } else {
            title = model.isRefreshing ? L10n.homeLoadingLights : L10n.homeNoLightsFound
        }
        gtk_menu_button_set_label(chip.cast(), title)

        removeChildren(places)
        let selected = model.selectedGroup?.id
        for group in model.groups {
            let kind = switch group.kind {
            case .home: L10n.placeWholeHome
            case .room: L10n.placeRoom
            case .zone: L10n.placeZone
            }
            let row = hbox(spacing: 12)
            let words = vbox(spacing: 0)
            gtk_widget_set_hexpand(words, 1)
            append(words, label(group.name), label(L10n.commonTwoParts(first: kind, second: lightCount(group.lightIDs.count, demo: model.isDemo)), "huedot-secondary", "caption"))
            append(row, words)
            if group.id == selected {
                let tick = gtk_image_new_from_icon_name("object-select-symbolic")!
                setAccessibleLabel(tick, L10n.commonSelected)
                append(row, tick)
            }
            let choice = gtk_button_new()!
            addClasses(choice, "flat")
            gtk_button_set_child(choice.cast(), row)
            gtk_widget_set_size_request(choice, 260, -1)
            let id = group.id
            onSignal(choice, "clicked") { [weak self] in
                guard let self else { return }
                gtk_menu_button_popdown(self.chip.cast())
                self.model.select(groupID: id)
            }
            append(places, choice)
        }
        gtk_widget_set_sensitive(chip, model.groups.isEmpty ? 0 : 1)
    }

    private func showBanner() {
        guard let problem = model.connectionError else {
            gtk_widget_set_visible(banner, 0)
            return
        }
        setText(bannerText, problem)
        if model.needsPairing {
            gtk_button_set_label(bannerButton.cast(), L10n.homePairAgain)
            gtk_widget_set_sensitive(bannerButton, 1)
        } else {
            gtk_button_set_label(bannerButton.cast(), model.isRefreshing ? L10n.homeTrying : L10n.commonTryAgain)
            gtk_widget_set_sensitive(bannerButton, model.isRefreshing ? 0 : 1)
        }
        gtk_widget_set_visible(banner, 1)
    }

    // MARK: - Shows

    private func showOwn() {
        let shows = model.customShows
        gtk_widget_set_visible(ownHint, shows.isEmpty ? 1 : 0)
        removeChildren(own)
        ownCards = shows.map { ShowCard(config: $0.config) }
        for card in ownCards {
            gtk_flow_box_append(own.cast(), card.root)
        }
        gtk_flow_box_append(own.cast(), ShowCard.action(icon: "list-add-symbolic", title: L10n.homeNewShow, hint: L10n.homeNewShowHint))
        // A show someone shared comes in here.
        gtk_flow_box_append(own.cast(), ShowCard.action(icon: "edit-paste-symbolic", title: L10n.importAction, hint: L10n.importPrompt))
        markPlaying()
    }

    private func activateOwn(_ index: Int) {
        if index < ownCards.count {
            model.path = [.show(ownCards[index].config.id)]
        } else if index == ownCards.count {
            model.path = [.editor(nil)]
        } else {
            model.linkEntry = .paste
        }
    }

    private func showPlaying() {
        markPlaying()
        if let show = model.activeShow {
            setText(nowPlayingName, show.name)
            let place = model.selectedGroup?.name ?? L10n.homeYourLights
            setText(nowPlayingPlace, L10n.homePlayingIn(place))
            gtk_revealer_set_reveal_child(nowPlaying.cast(), 1)
        } else {
            gtk_revealer_set_reveal_child(nowPlaying.cast(), 0)
        }
    }

    private func markPlaying() {
        let playing = model.activeShowID
        for card in builtInCards + ownCards {
            card.setPlaying(card.config.id == playing)
        }
    }
}

/// One show on the home screen: its picture, its name and a line about it.
@MainActor
final class ShowCard {
    let root: Widget
    let config: ShowConfig
    private let badge = label(L10n.commonPlaying, "huedot-badge")

    init(config: ShowConfig) {
        self.config = config
        root = vbox(spacing: 8)
        addClasses(root, "huedot-card")
        let picture = IllustrationView(config: config, minimumWidth: 150, naturalWidth: 236)
        let name = label(config.name, "huedot-card-name")
        gtk_widget_set_hexpand(name, 1)
        gtk_widget_set_valign(badge, GTK_ALIGN_CENTER)
        gtk_widget_set_visible(badge, 0)
        let heading = hbox(spacing: 8)
        setMargins(heading, start: 4, end: 4)
        append(heading, name, badge)
        let tagline = label(config.tagline, "huedot-secondary", wraps: true)
        gtk_label_set_lines(tagline.cast(), 2)
        gtk_label_set_ellipsize(tagline.cast(), PANGO_ELLIPSIZE_END)
        gtk_label_set_yalign(tagline.cast(), 0)
        gtk_widget_set_vexpand(tagline, 1)
        setMargins(tagline, bottom: 4, start: 4, end: 4)
        append(root, picture.root, heading, tagline)
        setAccessibleLabel(root, L10n.homeCardLabel(name: config.name, tagline: config.tagline))
        keepAlive(self, with: root)
    }

    func setPlaying(_ playing: Bool) {
        gtk_widget_set_visible(badge, playing ? 1 : 0)
        setClass(root, "huedot-playing", playing)
        setAccessibleLabel(root, playing
            ? L10n.homeCardLabelPlaying(name: config.name, tagline: config.tagline)
            : L10n.homeCardLabel(name: config.name, tagline: config.tagline))
    }

    /// A card that does something instead of opening a show: a new show, a show from a link.
    static func action(icon: String, title: String, hint: String) -> Widget {
        let card = vbox(spacing: 8)
        addClasses(card, "huedot-card", "huedot-action")
        let image = gtk_image_new_from_icon_name(icon)!
        gtk_image_set_pixel_size(image.cast(), 40)
        addClasses(image, "huedot-action-icon")
        gtk_widget_set_vexpand(image, 1)
        gtk_widget_set_valign(image, GTK_ALIGN_CENTER)
        setMargins(image, top: 24, bottom: 12)
        let name = label(title, "huedot-card-name", centred: true)
        let words = label(hint, "huedot-secondary", wraps: true, centred: true)
        setMargins(words, bottom: 8)
        append(card, image, name, words)
        return card
    }
}
