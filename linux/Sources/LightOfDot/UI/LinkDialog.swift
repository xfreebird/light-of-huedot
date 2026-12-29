import CAdwaita
import Foundation

/// Adds a show from a link. Either the person pastes a link here, or one came in from outside the app.
/// The show is shown first and added only when the person says so; nothing plays.
@MainActor
final class LinkDialog {
    private let dialog: Widget
    private unowned let host: AppWindow
    private var model: AppModel { host.model }
    private let content = vbox(spacing: 16)
    private var entry: LinkEntry
    private var preview: ShowEngine?
    private var previewWatcher: Watcher?

    init(host: AppWindow, entry: LinkEntry, closed: @escaping () -> Void) {
        self.host = host
        self.entry = entry
        dialog = adw_dialog_new().widget
        adw_dialog_set_content_width(dialog.cast(), 480)

        setMargins(content, top: 4, bottom: 24, start: 24, end: 24)
        let view = adw_toolbar_view_new()!
        adw_toolbar_view_add_top_bar(view.cast(), adw_header_bar_new())
        adw_toolbar_view_set_content(view.cast(), content)
        adw_dialog_set_child(dialog.cast(), view)

        onSignal(dialog, "closed") { [weak self] in
            self?.endPreview()
            closed()
        }
        build()
    }

    func present() {
        adw_dialog_present(dialog.cast(), host.window)
    }

    func close() {
        adw_dialog_close(dialog.cast())
    }

    /// What the dialog is about has changed: a pasted link was read, or another link came in.
    func show(_ next: LinkEntry) {
        guard next != entry else { return }
        entry = next
        build()
    }

    private func build() {
        endPreview()
        removeChildren(content)
        switch entry {
        case .paste:
            adw_dialog_set_title(dialog.cast(), L10n.importAction)
            buildPaste()
        case .offer(let show, let sound):
            adw_dialog_set_title(dialog.cast(), L10n.importTitle)
            buildOffer(show, sound: sound)
        }
    }

    // MARK: - Pasting a link

    private func buildPaste() {
        let field = gtk_entry_new()!
        gtk_entry_set_placeholder_text(field.cast(), L10n.importPrompt)
        setAccessibleLabel(field, L10n.importPrompt)
        gtk_widget_set_hexpand(field, 1)
        let problem = label(L10n.importInvalid, "error", wraps: true)
        gtk_widget_set_visible(problem, 0)

        let read: () -> Void = { [weak self] in
            guard let self else { return }
            let text = String(cString: gtk_editable_get_text(field.cast()))
            guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
            switch self.model.read(link: text) {
            case .offer(let show, let sound):
                self.model.linkEntry = .offer(show, sound: sound)
            case .already(let id):
                self.model.openExisting(showID: id)
            case .unreadable:
                gtk_widget_set_visible(problem, 1)
            }
        }
        onSignal(field, "activate", read)
        onSignal(field, "changed") {
            gtk_widget_set_visible(problem, 0)
        }
        let paste = iconTextButton("edit-paste-symbolic", L10n.importPaste) {
            readClipboardText { text in
                guard let text else { return }
                gtk_editable_set_text(field.cast(), text.trimmingCharacters(in: .whitespacesAndNewlines))
            }
        }
        let row = hbox(spacing: 8)
        append(row, field, paste)
        let next = button(L10n.importContinue, "pill", "suggested-action", action: read)
        gtk_widget_set_halign(next, GTK_ALIGN_CENTER)
        setMargins(next, top: 4)
        append(content, row, problem, next)
        gtk_widget_grab_focus(field)
    }

    // MARK: - The show a link holds

    private func buildOffer(_ show: CustomShow, sound: CommunitySound?) {
        let config = show.config
        let name = label(config.name, "title-2", wraps: true)
        let tagline = label(config.tagline, "huedot-secondary", wraps: true)
        let words = vbox(spacing: 2)
        append(words, name, tagline)

        // Its first step as the lights would show it, and the whole show on screen for whoever wants to see it.
        let stage = StageView(minimumHeight: 170)
        let count = model.targetLights.isEmpty ? AppModel.demoDotCount : model.targetLights.count
        let still: () -> Void = {
            let colours = config.timeline.first?.colors ?? []
            stage.field.show((0..<count).map { index in
                let item = colours.isEmpty ? StepColor(hue: 0, saturation: 0, brightness: 0.8) : colours[index % colours.count]
                return DotVisual(id: index, state: DotState(color: item.rgb, brightness: item.brightness), transitionMs: 0)
            })
        }
        still()
        var previewButton: Widget?
        previewButton = iconTextButton("media-playback-start-symbolic", L10n.commonPreview, "pill") { [weak self] in
            guard let self, let previewButton else { return }
            if self.preview == nil {
                let engine = ShowEngine(config: config, count: count)
                self.preview = engine
                engine.start()
                self.previewWatcher = Watcher { [weak self] in
                    guard let engine = self?.preview else { return }
                    stage.field.show(engine.dots)
                }
                setIconText(previewButton, icon: "media-playback-stop-symbolic", title: L10n.editorStopPreview)
            } else {
                self.endPreview()
                still()
                setIconText(previewButton, icon: "media-playback-start-symbolic", title: L10n.commonPreview)
            }
        }
        if let previewButton, animationsEnabled() {
            stage.add(previewButton, horizontal: GTK_ALIGN_END, vertical: GTK_ALIGN_START)
        }
        append(content, words, stage.root)

        if config.intense {
            let flashes = hbox(spacing: 10)
            addClasses(flashes, "huedot-warning")
            append(flashes, gtk_image_new_from_icon_name("dialog-warning-symbolic"), label(L10n.showFlashesNote, wraps: true))
            append(content, flashes)
        }

        // A show from the community gallery may come with a sound. Nothing is fetched before the choice.
        if let sound {
            let row = hbox(spacing: 10)
            addClasses(row, "huedot-note")
            let icon = gtk_image_new_from_icon_name("audio-x-generic-symbolic")!
            gtk_widget_set_valign(icon, GTK_ALIGN_START)
            addClasses(icon, "huedot-accent")
            append(row, icon, label(L10n.importSoundNote(sizeText(sound.size)), wraps: true))
            append(content, row)
        }
        let add = button(sound == nil ? L10n.importAdd : L10n.importAddWithSound, "pill", "suggested-action") { [weak self] in
            self?.endPreview()
            self?.model.add(shared: show, sound: sound)
        }
        gtk_widget_set_halign(add, GTK_ALIGN_CENTER)
        append(content, label(L10n.importNote, "huedot-secondary", wraps: true, centred: true), add)
        if sound != nil {
            let without = button(L10n.importAddWithoutSound, "pill") { [weak self] in
                self?.endPreview()
                self?.model.add(shared: show)
            }
            gtk_widget_set_halign(without, GTK_ALIGN_CENTER)
            append(content, without)
        }
        gtk_widget_grab_focus(add)
    }

    private func endPreview() {
        previewWatcher?.cancel()
        previewWatcher = nil
        preview?.stop()
        preview = nil
    }
}

/// The size of a file as the desktop writes one: "403.0 kB".
func sizeText(_ bytes: Int) -> String {
    guard let text = g_format_size(guint64(max(bytes, 0))) else { return "" }
    defer { g_free(text) }
    return String(cString: text)
}
