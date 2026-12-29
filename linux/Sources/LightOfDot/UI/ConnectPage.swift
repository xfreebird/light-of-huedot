import CAdwaita
import Foundation

/// The first screen of a fresh install: find a bridge, type its address, or try the app without one. The same
/// search opens from the settings, to add a bridge to the ones that are paired (spec/bridges.md, section 1).
@MainActor
final class ConnectPage {
    private(set) var page: Widget!
    private unowned let host: AppWindow
    private var model: AppModel { host.model }
    private let discovery = HueDiscovery()
    private var watcher: Watcher?

    private let heading = label("", "heading")
    private let spinner = gtk_spinner_new()!
    private let list = gtk_list_box_new()!
    private let noneFound = label(L10n.connectNoneFoundHelpLinux, "huedot-secondary", wraps: true)
    private let addressRow = adw_entry_row_new()!
    private let addressProblem = label("", "error", wraps: true)
    private var checking = false
    private var listed: [Found] = []
    /// Opened from the settings: the paired bridges stay, and one is added.
    private let isAdding: Bool

    /// A bridge as it is listed. One this device is paired with already cannot be chosen.
    private struct Found: Equatable {
        var bridge: DiscoveredBridge
        var isPaired: Bool
    }

    init(host: AppWindow, isAdding: Bool = false) {
        self.host = host
        self.isAdding = isAdding
        let content = vbox(spacing: 18)
        setMargins(content, top: 12, bottom: 32, start: 20, end: 20)

        // What the app is, in a line.
        let icon = gtk_image_new_from_icon_name(App.identifier)!
        gtk_image_set_pixel_size(icon.cast(), 96)
        let title = label(L10n.appName, "huedot-hero-title", centred: true)
        let intro = label(L10n.connectIntro, "huedot-secondary", wraps: true, centred: true)
        let hero = vbox(spacing: 8)
        append(hero, icon, title, intro)
        setMargins(hero, bottom: 8)

        // Bridges found on the network.
        let searchAgain = button(L10n.connectSearchAgain, "flat") { [weak self] in
            self?.search()
        }
        let found = hbox(spacing: 10)
        gtk_widget_set_hexpand(heading, 1)
        append(found, heading, spinner, searchAgain)
        gtk_list_box_set_selection_mode(list.cast(), GTK_SELECTION_NONE)
        addClasses(list, "boxed-list")

        // A bridge that does not show up can be named by its address.
        let address = adw_preferences_group_new()!
        adw_preferences_group_set_title(address.cast(), L10n.connectEnterAddress)
        adw_preferences_group_set_description(address.cast(), L10n.connectAddressHint)
        adw_preferences_row_set_title(addressRow.cast(), L10n.connectBridgeAddress)
        adw_entry_row_set_show_apply_button(addressRow.cast(), 1)
        adw_entry_row_set_input_purpose(addressRow.cast(), GTK_INPUT_PURPOSE_URL)
        onSignal(addressRow, "apply") { [weak self] in
            self?.checkAddress()
        }
        adw_preferences_group_add(address.cast(), addressRow)
        gtk_widget_set_visible(addressProblem, 0)

        // Or no bridge at all.
        let demo = button(L10n.connectTryDemo, "pill") { [weak self] in
            self?.model.enterDemo()
        }
        gtk_widget_set_halign(demo, GTK_ALIGN_CENTER)
        let demoHint = label(L10n.connectDemoHint, "huedot-secondary", wraps: true, centred: true)
        let demoBox = vbox(spacing: 8)
        setMargins(demoBox, top: 8)
        append(demoBox, demo, demoHint)

        if !isAdding { append(content, hero) }
        append(content, found, list, noneFound, address, addressProblem)
        if !isAdding { append(content, demoBox) }

        // Pairing again was asked for while a bridge is still remembered: there is a way back to it.
        if !isAdding, !model.isDemo, let bridge = model.bridges.first {
            let back = button(L10n.connectBackTo(bridge.name), "flat") { [weak self] in
                self?.model.cancelPairingAgain()
            }
            gtk_widget_set_halign(back, GTK_ALIGN_CENTER)
            append(content, back)
        }

        let built = navigationPage(title: isAdding ? L10n.settingsAddBridge : L10n.appName, content: scrolledPage(content, maximumWidth: 560))
        page = built.page
        if !isAdding { adw_header_bar_set_show_title(built.bar.cast(), 0) }

        // The search runs while this screen is the one on top.
        onSignal(page, "showing") { [weak self] in
            self?.search()
        }
        onSignal(page, "hidden") { [weak self] in
            self?.discovery.stop()
        }
        watcher = Watcher { [weak self] in self?.refresh() }
        keepAlive(self, with: page)
    }

    /// In demo mode nothing on the network is asked.
    private func search() {
        discovery.start(demo: model.isDemo)
    }

    private func refresh() {
        let bridges = discovery.bridges.map { Found(bridge: $0, isPaired: model.isPaired($0.id)) }
        let searching = discovery.isSearching
        setText(heading, searching && bridges.isEmpty ? L10n.connectSearching : (bridges.isEmpty ? L10n.connectNoneFoundTitle : L10n.connectFoundTitle))
        gtk_widget_set_visible(spinner, searching ? 1 : 0)
        if searching {
            gtk_spinner_start(spinner.cast())
        } else {
            gtk_spinner_stop(spinner.cast())
        }
        gtk_widget_set_visible(noneFound, !searching && bridges.isEmpty ? 1 : 0)
        gtk_widget_set_visible(list, bridges.isEmpty ? 0 : 1)
        guard bridges != listed else { return }
        listed = bridges
        keepingFocus(in: list) {
            removeChildren(list)
            bridges.forEach(addRow)
        }
    }

    private func addRow(_ found: Found) {
        let bridge = found.bridge
        let row = adw_action_row_new()!
        adw_preferences_row_set_title(row.cast(), bridge.name)
        adw_preferences_row_set_use_markup(row.cast(), 0)
        adw_action_row_set_subtitle(row.cast(), L10n.commonTwoParts(first: bridge.host, second: String(bridge.id.suffix(6)).uppercased()))
        if found.isPaired {
            let paired = hbox(spacing: 6)
            append(paired, gtk_image_new_from_icon_name("object-select-symbolic"), label(L10n.connectPaired))
            addClasses(paired, "huedot-secondary")
            adw_action_row_add_suffix(row.cast(), paired)
            gtk_list_box_row_set_activatable(row.cast(), 0)
        } else {
            adw_action_row_add_suffix(row.cast(), gtk_image_new_from_icon_name("go-next-symbolic"))
            gtk_list_box_row_set_activatable(row.cast(), 1)
            onSignal(row, "activated") { [weak self] in
                self?.choose(bridge)
            }
        }
        setFocusKey(row, bridge.id)
        gtk_list_box_append(list.cast(), row)
    }

    /// Goes on to pairing with a bridge. Before the first one is paired that screen is not part of the app's
    /// state; later it is, so that the app can close it when the bridge is there.
    private func choose(_ bridge: DiscoveredBridge) {
        if !isAdding {
            host.push(PairPage(host: host, bridge: bridge).page)
        } else if model.isDemo {
            model.addDemoBridge(bridge.id)
        } else {
            model.path.append(.pair(bridge))
        }
    }

    private func checkAddress() {
        guard !checking else { return }
        let typed = String(cString: gtk_editable_get_text(addressRow.cast()))
        guard !typed.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        checking = true
        gtk_widget_set_sensitive(addressRow, 0)
        setText(addressProblem, L10n.connectChecking)
        gtk_widget_remove_css_class(addressProblem, "error")
        gtk_widget_set_visible(addressProblem, 1)
        let isDemo = model.isDemo
        Task { [weak self] in
            var found: DiscoveredBridge?
            var problem: String?
            do {
                // In demo mode nothing on the network is asked.
                guard !isDemo else { throw HueError.unreachable(L10n.hueErrorNoAnswer) }
                found = try await HueDiscovery.probe(typed)
            } catch {
                problem = L10n.connectNoBridgeAtAddressReason(error.localizedDescription)
            }
            guard let self else { return }
            if let paired = found, self.model.isPaired(paired.id) {
                problem = L10n.commonTwoParts(first: paired.name, second: L10n.connectPaired)
                found = nil
            }
            self.checking = false
            gtk_widget_set_sensitive(self.addressRow, 1)
            gtk_widget_add_css_class(self.addressProblem, "error")
            setText(self.addressProblem, problem ?? "")
            gtk_widget_set_visible(self.addressProblem, problem == nil ? 0 : 1)
            if let found {
                self.choose(found)
            } else {
                gtk_widget_grab_focus(self.addressRow)
            }
        }
    }
}

/// Waits for the round button on the bridge to be pressed, then takes the key the bridge hands out.
@MainActor
final class PairPage {
    static let window: TimeInterval = 30
    static let pollInterval: Duration = .seconds(2)

    private(set) var page: Widget!
    private unowned let host: AppWindow
    private let bridge: DiscoveredBridge
    private var task: Task<Void, Never>?
    private var deadline = Date()

    private let title = label("", "title-2", wraps: true, centred: true)
    private let detail = label("", "huedot-secondary", wraps: true, centred: true)
    private let problem = label("", "error", wraps: true, centred: true)
    private let progress = gtk_progress_bar_new()!
    private var tryAgain: Widget!

    init(host: AppWindow, bridge: DiscoveredBridge) {
        self.host = host
        self.bridge = bridge
        let content = vbox(spacing: 18)
        gtk_widget_set_valign(content, GTK_ALIGN_CENTER)
        setMargins(content, top: 24, bottom: 32, start: 24, end: 24)

        let icon = gtk_image_new_from_icon_name("network-wireless-symbolic")!
        gtk_image_set_pixel_size(icon.cast(), 72)
        addClasses(icon, "accent")
        setMargins(icon, bottom: 12)
        gtk_widget_set_size_request(progress, 240, -1)
        gtk_widget_set_halign(progress, GTK_ALIGN_CENTER)
        gtk_widget_set_visible(problem, 0)
        append(content, icon, title, detail, progress, problem)
        tryAgain = button(L10n.commonTryAgain, "pill", "suggested-action") { [weak self] in
            self?.start()
        }
        gtk_widget_set_halign(tryAgain, GTK_ALIGN_CENTER)
        append(content, tryAgain)

        let built = navigationPage(title: bridge.name, content: scrolledPage(content, maximumWidth: 560))
        page = built.page
        // Asking the bridge goes on only while this screen is the one on top.
        onSignal(page, "showing") { [weak self] in
            self?.start()
        }
        onSignal(page, "hidden") { [weak self] in
            self?.task?.cancel()
            self?.task = nil
        }
        // The seconds left, counted down while the page lives.
        every(milliseconds: 250) { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return false }
                self.countDown()
                return true
            }
        }
        keepAlive(self, with: page)
    }

    private enum Step {
        case waiting, timedOut, finishing
    }

    private var step = Step.finishing {
        didSet { show() }
    }

    private func show() {
        switch step {
        case .waiting:
            setText(title, L10n.pairPressButton)
            countDown()
        case .timedOut:
            setText(title, L10n.pairTimedOut)
            setText(detail, L10n.pairTimedOutHelp)
        case .finishing:
            setText(title, L10n.pairConnecting)
            setText(detail, "")
        }
        gtk_widget_set_visible(progress, step == .waiting ? 1 : 0)
        gtk_widget_set_visible(tryAgain, step == .timedOut ? 1 : 0)
    }

    private func countDown() {
        guard step == .waiting else { return }
        let left = max(0, deadline.timeIntervalSinceNow)
        setText(detail, L10n.pairWaitingFor(name: bridge.name, seconds: Int(left.rounded(.up))))
        gtk_progress_bar_set_fraction(progress.cast(), left / Self.window)
    }

    private func say(_ text: String?) {
        setText(problem, text ?? "")
        gtk_widget_set_visible(problem, text == nil ? 0 : 1)
    }

    private func start() {
        task?.cancel()
        task = Task { [weak self] in
            await self?.pair()
        }
    }

    private func pair() async {
        deadline = Date().addingTimeInterval(Self.window)
        step = .waiting
        say(nil)
        guard !host.model.isDemo else {
            // There is no bridge whose button could be pressed, and nothing on the network is asked.
            try? await Task.sleep(for: .seconds(Self.window))
            if !Task.isCancelled {
                step = .timedOut
            }
            return
        }
        let transport = HueTransport(host: bridge.host, pinnedFingerprint: nil)
        let api = HueAPI(http: transport, appKey: nil)

        while Date() < deadline {
            if Task.isCancelled { return }
            do {
                let key = try await api.createAppKey()
                // The bridge is remembered by the certificate it showed while it handed out the key.
                guard let fingerprint = transport.observedFingerprint else {
                    throw HueError.unreachable(L10n.pairNoIdentity)
                }
                step = .finishing
                // The bridge itself says which one it is and what it is called.
                let config = try? await api.config()
                let found = DiscoveredBridge(
                    id: config?.id ?? bridge.id, host: bridge.host, name: config.flatMap { $0.name.isEmpty ? nil : $0.name } ?? bridge.name,
                    modelID: bridge.modelID
                )
                // What follows is the app's work, not this screen's: taking the bridge in closes this screen,
                // which stops this task.
                let model = host.model
                Task { await model.completePairing(with: found, appKey: key, fingerprint: fingerprint) }
                return
            } catch HueError.linkButtonNotPressed {
                // Not pressed yet: that is what is being waited for.
                say(nil)
            } catch {
                say(error.localizedDescription)
            }
            try? await Task.sleep(for: Self.pollInterval)
        }
        if !Task.isCancelled {
            step = .timedOut
        }
    }
}
