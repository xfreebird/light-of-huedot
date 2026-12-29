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

    private let picker: PlacePicker
    private let banner = hbox(spacing: 12)
    private let bannerText = label("", wraps: true)
    private var bannerButton: Widget!
    private let ownHint = label(L10n.homeYourShowsHint, "huedot-secondary", wraps: true)
    private let builtIn = HomePage.grid()
    private let own = HomePage.grid()
    private var builtInCards: [ShowCard] = []
    private var ownCards: [ShowCard] = []

    init(host: AppWindow) {
        self.host = host
        let model = host.model
        picker = PlacePicker(model: model) { model.path.isEmpty }
        let nowPlaying = NowPlayingBar(model: model, afterwards: picker.button)
        let content = vbox(spacing: 18)
        setMargins(content, top: 4, bottom: 28, start: 20, end: 20)

        // The name of the app and where shows play.
        let brand = label(L10n.appName, "huedot-brand")
        gtk_widget_set_hexpand(brand, 1)
        let header = hbox(spacing: 12)
        append(header, brand, picker.button)

        // What is wrong with the connection, when something is.
        addClasses(banner, "huedot-banner")
        gtk_widget_set_hexpand(bannerText, 1)
        bannerButton = button("", "pill") { [weak self] in
            guard let self else { return }
            if self.model.needsPairing {
                self.model.beginPairingAgain()
            } else if !self.model.isRefreshing {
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

        let view = adw_toolbar_view_new()!
        let top = adw_header_bar_new()!
        adw_header_bar_set_show_title(top.cast(), 0)
        let settings = iconButton("emblem-system-symbolic", L10n.settingsTitle) { [weak self] in
            self?.model.path = [.settings]
        }
        gtk_widget_set_tooltip_text(settings, Shortcut.settings.tooltip(L10n.settingsTitle))
        adw_header_bar_pack_end(top.cast(), settings)
        adw_toolbar_view_add_top_bar(view.cast(), top)
        adw_toolbar_view_add_bottom_bar(view.cast(), nowPlaying.root)
        adw_toolbar_view_set_content(view.cast(), scrolledPage(content, maximumWidth: 1_120))
        page = adw_navigation_page_new(view, L10n.appName).widget

        watchers = [
            Watcher { [weak self] in self?.showBanner() },
            Watcher { [weak self] in self?.showOwn() },
            Watcher { [weak self] in self?.markPlaying() },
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

    // MARK: - The connection

    private func showBanner() {
        guard let problem = model.connectionError else {
            if holdsFocus(banner) { gtk_widget_grab_focus(picker.button) }
            gtk_widget_set_visible(banner, 0)
            return
        }
        setText(bannerText, problem)
        if model.needsPairing {
            gtk_button_set_label(bannerButton.cast(), L10n.homePairAgain)
        } else {
            gtk_button_set_label(bannerButton.cast(), model.isRefreshing ? L10n.homeTrying : L10n.commonTryAgain)
        }
        gtk_widget_set_visible(banner, 1)
    }

    // MARK: - Shows

    private func showOwn() {
        let shows = model.customShows
        gtk_widget_set_visible(ownHint, shows.isEmpty ? 1 : 0)
        // The cell a card sits in has the focus, not the card.
        func add(_ card: Widget, as key: String) {
            gtk_flow_box_append(own.cast(), card)
            if let cell = gtk_widget_get_parent(card) { setFocusKey(cell, key) }
        }
        keepingFocus(in: own) {
            removeChildren(own)
            ownCards = shows.map { ShowCard(config: $0.config) }
            for card in ownCards {
                add(card.root, as: card.config.id)
            }
            let new = ShowCard.action(icon: "list-add-symbolic", title: L10n.homeNewShow, hint: L10n.homeNewShowHint)
            gtk_widget_set_tooltip_text(new, Shortcut.newShow.tooltip(L10n.homeNewShow))
            add(new, as: "new")
            // A show someone shared comes in here.
            add(ShowCard.action(icon: "edit-paste-symbolic", title: L10n.importAction, hint: L10n.importPrompt), as: "link")
        }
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

    private func markPlaying() {
        // A show is marked wherever it plays; the bar at the bottom says in which place.
        for card in builtInCards + ownCards {
            card.setPlaying(model.playingWord(showID: card.config.id))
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

    /// `word` is what the show is doing: "Playing", or "On the bridge"; nil when it plays nowhere.
    func setPlaying(_ word: String?) {
        gtk_widget_set_visible(badge, word == nil ? 0 : 1)
        setClass(root, "huedot-playing", word != nil)
        let said = L10n.homeCardLabel(name: config.name, tagline: config.tagline)
        if let word {
            setText(badge, word)
            setAccessibleLabel(root, L10n.commonTwoParts(first: said, second: word))
        } else {
            setAccessibleLabel(root, said)
        }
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
