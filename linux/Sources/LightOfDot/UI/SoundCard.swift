import CAdwaita
import Foundation

/// The sound of a show, on the show's screen (spec/show-sound.md): what it is and how loud, a file of one's
/// own in its place, and what is wrong when something is. The widgets stay and are shown or hidden, so that a
/// slider that is being moved is not taken away.
@MainActor
final class SoundCard {
    let root = vbox(spacing: 14)
    private unowned let host: AppWindow
    private var model: AppModel { host.model }
    private let showID: String
    private var watcher: Watcher?
    private var quiet = false
    private var isAdding = false
    /// Why the file that was picked last was refused.
    private var problem: String?

    private let on = gtk_switch_new()!
    private let onRow = hbox(spacing: 12)
    private let fetching = hbox(spacing: 10)
    private let warning = hbox(spacing: 10)
    private let warningText = label("", wraps: true)
    private let offer = hbox(spacing: 10)
    private var fetchAgain: Widget!
    private let nameRow = hbox(spacing: 10)
    private let name = label("")
    private var volume: SliderRow!
    private let buttons = hbox(spacing: 10)
    private var pick: Widget!
    private let adding = spinner()
    private var remove: Widget!
    private let hint = label(L10n.showSoundHint, "huedot-secondary", "caption", wraps: true)
    private let refused = label("", "huedot-warning-text", wraps: true)
    private let allOff = label(L10n.showSoundAllOff, "huedot-secondary", "caption", wraps: true)

    init(host: AppWindow, showID: String) {
        self.host = host
        self.showID = showID
        addClasses(root, "huedot-panel")

        let onTitle = label(L10n.showSoundOn, wraps: true)
        gtk_widget_set_hexpand(onTitle, 1)
        gtk_widget_set_valign(on, GTK_ALIGN_CENTER)
        setAccessibleLabel(on, L10n.showSoundOn)
        append(onRow, onTitle, on)
        onSignal(on, "notify::active") { [weak self] (_: UnsafeMutableRawPointer?) in
            MainActor.assumeIsolated {
                guard let self, !self.quiet else { return }
                self.model.setSoundOn(gtk_switch_get_active(self.on.cast()) != 0, for: self.showID)
            }
        }

        append(fetching, spinner(running: true), label(L10n.showSoundFetching, wraps: true))

        let mark = gtk_image_new_from_icon_name("dialog-warning-symbolic")!
        gtk_widget_set_valign(mark, GTK_ALIGN_START)
        addClasses(warning, "huedot-warning-text")
        append(warning, mark, warningText)
        fetchAgain = button(L10n.showSoundFetchAgain, "pill", "huedot-small") { [weak self] in
            guard let self else { return }
            self.model.fetchOfferedSound(for: self.showID)
            self.focusSomething()
        }
        let leave = button(L10n.showSoundFetchLeave, "pill", "huedot-small") { [weak self] in
            guard let self else { return }
            self.model.leaveOfferedSound(for: self.showID)
            self.focusSomething()
        }
        append(offer, fetchAgain, leave)

        let note = gtk_image_new_from_icon_name("audio-x-generic-symbolic")!
        addClasses(note, "huedot-accent")
        gtk_label_set_ellipsize(name.cast(), PANGO_ELLIPSIZE_MIDDLE)
        append(nameRow, note, name)

        volume = SliderRow(title: L10n.showSoundVolume, range: ShowSound.volumeRange, step: 0.05) { [weak self] value in
            guard let self else { return }
            self.model.setSoundVolume(value, for: self.showID)
        }

        pick = button("", "pill", "huedot-small") { [weak self] in self?.pickFile() }
        remove = iconButton("user-trash-symbolic", L10n.showSoundRemove, "circular") { [weak self] in
            guard let self else { return }
            self.problem = nil
            self.model.removeSound(for: self.showID)
            // This button is gone with the file.
            gtk_widget_grab_focus(self.pick)
        }
        gtk_widget_set_valign(adding, GTK_ALIGN_CENTER)
        append(buttons, pick, adding, remove)

        append(root, label(L10n.showSoundTitle, "heading"), onRow, fetching, warning, offer, nameRow, volume.root, buttons, refused, hint, allOff)
        watcher = Watcher { [weak self] in self?.show() }
        keepAlive(self, with: root)
    }

    private func visible(_ widget: Widget, _ visible: Bool) {
        gtk_widget_set_visible(widget, visible ? 1 : 0)
    }

    private func show() {
        guard let config = model.show(id: showID), model.canHaveSound(config) else {
            visible(root, false)
            return
        }
        visible(root, true)
        let setting = model.soundSetting(for: showID)
        let cameWithApp = setting.cameWithApp != nil
        let isShown = setting.hasSound && !setting.isOff
        let missing = isShown && model.soundIsMissing(for: showID)
        let offered = setting.hasSound ? nil : model.soundOffer(for: showID)

        visible(onRow, cameWithApp)
        quiet = true
        gtk_switch_set_active(on.cast(), setting.isOff ? 0 : 1)
        quiet = false

        visible(fetching, offered == .fetching)
        visible(offer, offered == .failed)
        visible(warning, missing || offered == .failed)
        setText(warningText, offered == .failed ? L10n.showSoundFetchFailed : cameWithApp ? L10n.showSoundMissingOwn : L10n.showSoundMissing)

        visible(nameRow, isShown)
        setText(name, setting.own?.name ?? L10n.showSoundCameWithApp)
        gtk_widget_set_tooltip_text(name, setting.own?.name)
        visible(volume.root, isShown)
        volume.set(setting.volume, text: L10n.commonPercent(Int((setting.volume * 100).rounded())))

        // A built-in show that is switched off has its switch and nothing else.
        visible(buttons, !setting.isOff)
        let title = setting.own != nil ? L10n.showSoundReplace : cameWithApp ? L10n.showSoundUseOwn : L10n.showSoundAdd
        gtk_button_set_label(pick.cast(), title)
        gtk_widget_set_sensitive(pick, isAdding ? 0 : 1)
        visible(adding, isAdding)
        gtk_spinner_set_spinning(adding.cast(), isAdding ? 1 : 0)
        visible(remove, setting.own != nil)
        let removes = cameWithApp ? L10n.showSoundBackToOwn : L10n.showSoundRemove
        gtk_button_set_icon_name(remove.cast(), cameWithApp ? "edit-undo-symbolic" : "user-trash-symbolic")
        gtk_widget_set_tooltip_text(remove, removes)
        setAccessibleLabel(remove, removes)

        visible(refused, problem != nil && !setting.isOff)
        setText(refused, problem ?? "")
        visible(hint, !setting.hasSound)
        visible(allOff, isShown && !model.playsSounds)
    }

    /// The buttons of a sound that could not be fetched go away when they are pressed.
    private func focusSomething() {
        watcher?.again()
        gtk_widget_grab_focus(pick)
    }

    // MARK: - A file of one's own

    private func pickFile() {
        pickAudioFile(title: L10n.showSoundAdd, kind: L10n.showSoundTitle, over: host.window) { [weak self] file in
            MainActor.assumeIsolated {
                guard let file else { return }
                self?.add(file)
            }
        }
    }

    /// The app copies the file, so the one that was picked is only read, and only now.
    private func add(_ file: URL) {
        isAdding = true
        problem = nil
        watcher?.again()
        Task { [weak self] in
            guard let self else { return }
            let outcome = await self.model.setSound(from: file, for: self.showID)
            self.isAdding = false
            self.problem = switch outcome {
            case .added: nil
            case .tooLarge: L10n.showSoundTooLarge
            case .unplayable: L10n.showSoundUnplayable
            }
            self.watcher?.again()
            gtk_widget_grab_focus(self.pick)
        }
    }
}

/// The small turning circle that says something is under way.
private func spinner(running: Bool = false) -> Widget {
    let circle = gtk_spinner_new()!
    gtk_spinner_set_spinning(circle.cast(), running ? 1 : 0)
    return circle
}
