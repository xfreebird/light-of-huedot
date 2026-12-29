import CAdwaita
import Foundation

/// One show: the dots as they will look, what the show is, its speed and brightness, and Play.
@MainActor
final class ShowPage {
    private(set) var page: Widget!
    private unowned let host: AppWindow
    private var model: AppModel { host.model }
    private let showID: String
    private var watchers: [Watcher] = []
    /// Follows the dots of whichever engine is on the stage.
    private var dotsWatcher: Watcher?
    /// Plays the show on screen only, while it is not the one playing on the lights.
    private var preview: ShowEngine?
    private var previewOf: ShowConfig?
    private var previewCount = 0
    private var onScreen = false
    private var starting = false

    private let stage = StageView(minimumHeight: 260)
    private let heard = label("", "huedot-stage-chip")
    private var picture: IllustrationView?
    private let name = label("", "title-1", wraps: true)
    private let tagline = label("", "huedot-secondary", wraps: true)
    private let about = label("", wraps: true)
    private let flashes = ShowPage.notice(icon: "dialog-warning-symbolic", title: L10n.showFlashesTitle, text: L10n.showFlashesDetail)
    private let microphone = ShowPage.notice(icon: "audio-input-microphone-symbolic", title: L10n.showMicrophoneNeededTitle, text: L10n.showMicrophoneNeededTextLinux)
    private var speed: SliderRow!
    private var brightness: SliderRow!
    private var play: Widget!
    private let picker: PlacePicker
    private let sound: SoundCard
    private let ownActions = hbox(spacing: 10)

    init(host: AppWindow, showID: String) {
        self.host = host
        self.showID = showID
        let model = host.model
        picker = PlacePicker(model: model) { model.path.last == .show(showID) }
        sound = SoundCard(host: host, showID: showID)

        stage.add(heard, horizontal: GTK_ALIGN_START, vertical: GTK_ALIGN_START)
        gtk_widget_set_visible(heard, 0)
        gtk_widget_set_hexpand(stage.root, 1)
        gtk_widget_set_vexpand(stage.root, 1)

        let details = vbox(spacing: 18)
        setMargins(details, bottom: 24)
        let heading = hbox(spacing: 14)
        if let config = model.show(id: showID) {
            let picture = IllustrationView(config: config, minimumWidth: 96, naturalWidth: 96)
            gtk_widget_set_valign(picture.root, GTK_ALIGN_START)
            gtk_widget_set_halign(picture.root, GTK_ALIGN_START)
            gtk_widget_set_hexpand(picture.root, 0)
            self.picture = picture
            append(heading, picture.root)
        }
        let words = vbox(spacing: 4)
        gtk_widget_set_hexpand(words, 1)
        gtk_widget_set_valign(words, GTK_ALIGN_CENTER)
        append(words, name, tagline)
        append(heading, words)

        speed = SliderRow(title: L10n.commonSpeed, range: ShowTuning.speedRange, step: 0.05) { [weak self] value in
            self?.update(speed: value)
        }
        brightness = SliderRow(title: L10n.commonBrightness, range: ShowTuning.brightnessRange, step: 0.05) { [weak self] value in
            self?.update(brightness: value)
        }
        let controls = vbox(spacing: 18)
        addClasses(controls, "huedot-panel")
        append(controls, speed.root, brightness.root)

        play = iconTextButton("media-playback-start-symbolic", "", "pill", "huedot-play") { [weak self] in
            self?.playOrStop()
        }
        gtk_widget_set_halign(picker.button, GTK_ALIGN_CENTER)
        let playing = vbox(spacing: 10)
        append(playing, play, picker.button)

        // A show the person made can be handed on and changed.
        let share = iconTextButton("edit-copy-symbolic", L10n.shareAction, "pill") { [weak self] in
            guard let self, let show = self.model.customShow(id: self.showID) else { return }
            self.host.share(show)
        }
        let edit = iconTextButton("document-edit-symbolic", L10n.commonEdit, "pill") { [weak self] in
            guard let self else { return }
            self.model.path.append(.editor(self.showID))
        }
        gtk_widget_set_hexpand(share, 1)
        gtk_widget_set_hexpand(edit, 1)
        append(ownActions, share, edit)

        append(details, heading, about, flashes, microphone, playing, controls, sound.root, ownActions)

        let side = adw_clamp_new()!
        adw_clamp_set_maximum_size(side.cast(), 460)
        adw_clamp_set_child(side.cast(), details)
        let scroller = scrolled(side)
        gtk_widget_set_size_request(scroller, 340, -1)
        // The stage takes the room that is left; this pane is as wide as what it says.
        gtk_widget_set_hexpand(scroller, 0)

        let panes = twoPanes(stage.root, scroller) { [weak self] narrow in
            MainActor.assumeIsolated {
                guard let self else { return }
                // Stacked, the stage keeps a height of its own and the rest scrolls under it.
                gtk_widget_set_vexpand(self.stage.root, narrow ? 0 : 1)
                gtk_widget_set_size_request(self.stage.root, -1, narrow ? 250 : -1)
                self.stage.field.scale = narrow ? 1 : 1.5
            }
        }
        stage.field.scale = 1.5
        setMargins(panes.box, top: 8, bottom: 20, start: 20, end: 20)

        let built = navigationPage(title: model.show(id: showID)?.name ?? "", content: panes.bin)
        page = built.page

        onSignal(page, "showing") { [weak self] in
            self?.onScreen = true
            self?.syncPreview()
        }
        // For a picture of the sound's part of the screen.
        if model.opensAtSound {
            model.opensAtSound = false
            let card = sound.root
            after(milliseconds: 600) {
                guard let viewport = gtk_scrolled_window_get_child(scroller.cast()) else { return }
                gtk_viewport_scroll_to(viewport.cast(), card, nil)
            }
        }
        onSignal(page, "hidden") { [weak self] in
            self?.onScreen = false
            self?.stopPreview()
        }
        let dots = Watcher { [weak self] in self?.showDots() }
        dotsWatcher = dots
        watchers = [
            Watcher { [weak self] in self?.showDetails() },
            Watcher { [weak self] in self?.showState() },
            dots,
        ]
        keepAlive(self, with: page)
    }

    private static func notice(icon: String, title: String, text: String) -> Widget {
        let box = hbox(spacing: 12)
        addClasses(box, "huedot-warning")
        let image = gtk_image_new_from_icon_name(icon)!
        gtk_widget_set_valign(image, GTK_ALIGN_START)
        let words = vbox(spacing: 2)
        gtk_widget_set_hexpand(words, 1)
        append(words, label(title, "heading", wraps: true), label(text, wraps: true))
        append(box, image, words)
        return box
    }

    private var config: ShowConfig? { model.show(id: showID) }
    private var isActive: Bool { model.activeShowID == showID }

    // MARK: - What the show is

    private func showDetails() {
        guard let config else { return }
        adw_navigation_page_set_title(page.cast(), config.name)
        picture?.show(config)
        setText(name, config.name)
        setText(tagline, config.tagline)
        setText(about, config.description)
        gtk_widget_set_visible(flashes, config.intense ? 1 : 0)
        gtk_widget_set_visible(microphone, config.pattern == .sound && model.microphoneDenied ? 1 : 0)
        gtk_widget_set_visible(ownActions, model.customShow(id: showID) == nil ? 0 : 1)
        // A show that follows sound has no pace of its own.
        gtk_widget_set_visible(speed.root, config.pattern == .sound ? 0 : 1)

        let tuning = model.tuning(for: showID)
        speed.set(tuning.speed, text: String(format: "%.2g×", tuning.speed))
        brightness.set(tuning.brightness, text: L10n.commonPercent(Int((tuning.brightness * 100).rounded())))
    }

    private func update(speed: Double? = nil, brightness: Double? = nil) {
        var next = model.tuning(for: showID)
        if let speed { next.speed = speed }
        if let brightness { next.brightness = brightness }
        model.setTuning(next, for: showID)
        preview?.speed = next.clamped.speed
        preview?.brightness = next.clamped.brightness
    }

    // MARK: - Playing

    private func showState() {
        let targets = model.targetLights.count
        let active = isActive
        let place = model.selectedGroup?.name ?? L10n.homeYourLights
        let several = model.hasSeveralPlaces
        gtk_widget_set_visible(picker.button, several ? 1 : 0)
        if active {
            setIconText(play, icon: "media-playback-stop-symbolic", title: L10n.commonStop)
            gtk_widget_set_sensitive(play, 1)
        } else {
            let title: String
            if targets == 0 {
                title = L10n.showNoLights
            } else if starting {
                title = L10n.showStarting
            } else {
                title = L10n.showPlayIn(place)
            }
            setIconText(play, icon: "media-playback-start-symbolic", title: title)
            gtk_widget_set_sensitive(play, targets == 0 ? 0 : 1)
        }
        setClass(play, "suggested-action", !active)
        setClass(play, "huedot-stop", active)

        gtk_widget_set_tooltip_text(play, Shortcut.playOrStop.tooltip(active ? L10n.commonStop : L10n.showPlayIn(place)))

        if active {
            if model.currentSession?.isOnBridge == true {
                // The app is back and has not heard from the bridge yet, or the bridge cannot be reached.
                stage.setCaption(L10n.carriedNote)
            } else if model.isDemo {
                stage.setCaption(model.hidesDemoCaption ? " " : L10n.showPlayingInDemoMode)
            } else if several {
                // With several places the stage says which one it shows.
                stage.setCaption(L10n.commonTwoParts(first: L10n.homePlayingIn(place), second: lightCount(targets, demo: false)))
            } else {
                stage.setCaption(L10n.showPlayingOn(lightCount(targets, demo: false)))
            }
        } else {
            stage.setCaption(animationsEnabled() ? L10n.commonPreview : L10n.showPreviewReducedMotionLinux)
        }
        syncPreview()
    }

    /// What the button does, and Control and Return.
    func playOrStop() {
        if isActive {
            if let place = model.currentSession?.place.id {
                model.stop(placeID: place)
            }
            return
        }
        guard let config, !starting, !model.targetLights.isEmpty else { return }
        starting = true
        showState()
        Task { [weak self] in
            await self?.model.start(config)
            self?.starting = false
            self?.showState()
        }
    }

    // MARK: - The dots

    private func dotCount() -> Int {
        let count = model.targetLights.count
        return count > 0 ? count : AppModel.demoDotCount
    }

    /// The preview runs while this screen is on top and the show is not the one on the lights; it starts
    /// again when the show or the number of lights changes.
    private func syncPreview() {
        guard onScreen, !isActive, let config, animationsEnabled() else {
            stopPreview()
            return
        }
        let count = dotCount()
        if preview != nil, previewOf == config, previewCount == count {
            return
        }
        stopPreview()
        let engine = ShowEngine(config: config, count: count, tuning: model.tuning(for: showID))
        preview = engine
        previewOf = config
        previewCount = count
        engine.start()
        followDots()
    }

    private func stopPreview() {
        guard preview != nil else { return }
        preview?.stop()
        preview = nil
        previewOf = nil
        followDots()
    }

    /// The engine on the stage has changed. This may be called while another part of the screen is being
    /// brought up to date, so the dots are looked at afterwards, on their own.
    private func followDots() {
        onMainLoop { [weak self] in
            MainActor.assumeIsolated {
                self?.dotsWatcher?.again()
            }
        }
    }

    private func showDots() {
        var reading: SoundReading?
        if isActive, let engine = model.engine {
            stage.field.show(engine.dots)
            reading = engine.heard
        } else if let preview {
            stage.field.show(preview.dots)
        } else if let config {
            // Nothing moves: the show's colours, at rest.
            stage.field.show((0..<dotCount()).map {
                DotVisual(id: $0, state: DotState(color: config.paletteColor($0), brightness: 0.7), transitionMs: 0)
            })
        }
        // What the microphone hears, only while this show really listens.
        if let reading {
            let percent = L10n.commonPercent(Int((reading.level * 100).rounded()))
            if reading.level <= 0.001 {
                setText(heard, L10n.soundSilence)
            } else if let pitch = reading.pitchHz, let note = SoundNote.name(forPitchHz: pitch) {
                setText(heard, L10n.commonTwoParts(first: note, second: percent))
            } else {
                setText(heard, L10n.commonTwoParts(first: L10n.soundNoClearNote, second: percent))
            }
        }
        gtk_widget_set_visible(heard, reading == nil ? 0 : 1)
    }
}
