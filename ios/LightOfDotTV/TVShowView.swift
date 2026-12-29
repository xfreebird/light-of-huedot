import SwiftUI

/// One show on the television: the stage on the left, and on the right what it is, the button that plays
/// it, and speed and brightness in steps.
struct TVShowView: View {
    private enum Control: Hashable {
        case play
    }

    let config: ShowConfig
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var preview: ShowEngine?
    @State private var isStarting = false
    @FocusState private var focus: Control?

    private var isActive: Bool { model.activeShowID == config.id }
    private var tuning: ShowTuning { model.tuning(for: config.id) }
    private var targetCount: Int { model.targetLights.count }

    var body: some View {
        HStack(alignment: .top, spacing: 72) {
            stage
            VStack(alignment: .leading, spacing: 30) {
                details
                playButton
                soundSwitch
                steps
                // The room or zone the show plays in; a menu when there is more than one.
                TVPlaceControl()
                    .padding(.top, 6)
            }
            .frame(width: 700, alignment: .leading)
            .glassButtons()
        }
        .padding(.top, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.background.ignoresSafeArea())
        .defaultFocus($focus, .play)
        .onPlayPauseCommand(perform: playOrStop)
        .onAppear(perform: startPreview)
        .onDisappear(perform: stopPreview)
        .onChange(of: isActive) { _, active in
            if active {
                stopPreview()
            } else {
                startPreview()
            }
        }
        .onChange(of: targetCount) { _, _ in
            stopPreview()
            startPreview()
        }
        .onChange(of: config) { _, _ in
            stopPreview()
            startPreview()
        }
    }

    private var stage: some View {
        VStack(spacing: 24) {
            Spacer(minLength: 0)
            TVStageDots(dots: visibleDots)
                .frame(maxWidth: .infinity)
            Spacer(minLength: 0)
            Text(stageCaption)
                .font(.callout)
                .foregroundStyle(Theme.onStageSecondary)
                .accessibilityIdentifier("stage-caption")
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.stage, in: RoundedRectangle(cornerRadius: 44))
        // The glow of a dot near the edge stays on the stage; on a light page it would look like a stain.
        .clipShape(RoundedRectangle(cornerRadius: 44))
        .overlay(RoundedRectangle(cornerRadius: 44).stroke(Theme.stageHairline, lineWidth: 2))
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 24) {
                ShowIllustration(config: config)
                    .frame(width: 180)
                    .clipShape(RoundedRectangle(cornerRadius: 18))
                VStack(alignment: .leading, spacing: 6) {
                    Text(config.name)
                        .font(.title3.bold())
                        .foregroundStyle(Theme.text)
                    Text(config.tagline)
                        .font(.callout)
                        .foregroundStyle(Theme.secondaryText)
                }
            }
            Text(config.description)
                .font(.caption)
                .foregroundStyle(Theme.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
            if config.intense {
                Label(L10n.showFlashesNote, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(Theme.warning)
                    .fixedSize(horizontal: false, vertical: true)
            }
            sound
        }
    }

    /// The show's sound: the one it was given on another of the person's devices and which iCloud brought
    /// (spec/show-sound.md, section 4), by its name, or that it is still on its way; for a built-in show
    /// otherwise the sound that came with the app. A sound that was switched off on another device is
    /// none. An Apple TV changes nothing about it; the switch below silences it on this Apple TV, and the
    /// one in Settings every show.
    @ViewBuilder
    private var sound: some View {
        let setting = model.soundSetting(for: config.id)
        if setting.isOff {
            EmptyView()
        } else if !model.playsSounds, setting.hasSound {
            soundLine(L10n.showSoundAllOff, symbol: "speaker.slash")
                .accessibilityIdentifier("show-sound-all-off")
        } else if let own = setting.own {
            soundLine(L10n.showSoundPlaysWith(own.name), symbol: "music.note")
                .accessibilityIdentifier("show-sound")
        } else if model.awaitedSound(for: config.id) != nil {
            soundLine(L10n.showSoundAwaited, symbol: "icloud.and.arrow.down")
                .accessibilityIdentifier("show-sound-awaited")
        } else if setting.cameWithApp != nil {
            soundLine(L10n.showSoundCameWithApp, symbol: "music.note")
                .accessibilityIdentifier("show-sound")
        }
    }

    private func soundLine(_ text: String, symbol: String) -> some View {
        Label(text, systemImage: symbol)
            .font(.caption)
            .foregroundStyle(Theme.secondaryText)
            .fixedSize(horizontal: false, vertical: true)
    }

    /// Whether this show has a sound that could be heard here, and so a switch for it.
    private var hasSound: Bool {
        let setting = model.soundSetting(for: config.id)
        return model.playsSounds && !setting.isOff && setting.hasSound
    }

    @ViewBuilder
    private var soundSwitch: some View {
        if hasSound {
            Toggle(isOn: Binding(
                get: { !model.silencedShows.contains(config.id) },
                set: { model.setSilencedHere(!$0, for: config.id) }
            )) {
                Label(L10n.showSoundOn, systemImage: model.silencedShows.contains(config.id) ? "speaker.slash.fill" : "speaker.wave.2.fill")
            }
            .accessibilityIdentifier("show-sound-switch")
        }
    }

    private var playButton: some View {
        VStack(alignment: .leading, spacing: 12) {
            Button(action: playOrStop) {
                Label(isActive ? L10n.commonStop : playTitle, systemImage: isActive ? "stop.fill" : "play.fill")
                    .frame(maxWidth: .infinity)
            }
            .mainGlassButton()
            .focused($focus, equals: .play)
            .disabled(!isActive && (targetCount == 0 || isStarting))
            .accessibilityIdentifier("play-button")
            Text(L10n.tvShowRemoteHint)
                .font(.caption2)
                .foregroundStyle(Theme.secondaryText)
        }
    }

    private var steps: some View {
        VStack(spacing: 18) {
            TVStepRow(
                title: L10n.commonSpeed,
                valueText: String(format: "%.3g×", tuning.speed),
                name: "speed",
                lessLabel: L10n.stepSlower,
                moreLabel: L10n.stepFaster,
                canLess: TVSteps.canMove(tuning.speed, in: ShowTuning.speedRange, up: false),
                canMore: TVSteps.canMove(tuning.speed, in: ShowTuning.speedRange, up: true)
            ) { up in
                update(speed: TVSteps.next(after: tuning.speed, step: TVSteps.speed, in: ShowTuning.speedRange, up: up))
            }
            TVStepRow(
                title: L10n.commonBrightness,
                valueText: L10n.commonPercent(Int((tuning.brightness * 100).rounded())),
                name: "brightness",
                lessLabel: L10n.stepDimmer,
                moreLabel: L10n.stepBrighter,
                canLess: TVSteps.canMove(tuning.brightness, in: ShowTuning.brightnessRange, up: false),
                canMore: TVSteps.canMove(tuning.brightness, in: ShowTuning.brightnessRange, up: true)
            ) { up in
                update(brightness: TVSteps.next(after: tuning.brightness, step: TVSteps.brightness, in: ShowTuning.brightnessRange, up: up))
            }
        }
    }

    /// Names the place, in demo mode as well: there are several, and their names say that they are demo places.
    private var playTitle: String {
        if targetCount == 0 { return L10n.showNoLights }
        return L10n.showPlayIn(model.selectedGroup.map { TVLaunch.name(of: $0, in: model) } ?? L10n.homeYourLights)
    }

    private var stageCaption: String {
        // The app is back and has not yet heard from the bridge, or the bridge cannot be reached.
        if isActive, model.currentSession?.isOnBridge == true {
            return L10n.carriedNote
        }
        if isActive {
            return model.isDemo && !TVLaunch.isForStorePictures
                ? L10n.showPlayingInDemoMode
                : L10n.showPlayingOn(L10n.countLights(targetCount))
        }
        return preview == nil ? L10n.showPreviewReducedMotion : L10n.commonPreview
    }

    private var visibleDots: [DotVisual] {
        if isActive, let engine = model.engine {
            return engine.dots
        }
        if let preview {
            return preview.dots
        }
        return (0..<previewCount).map {
            DotVisual(id: $0, state: DotState(color: config.paletteColor($0), brightness: 0.7), transitionMs: 0)
        }
    }

    private var previewCount: Int {
        targetCount > 0 ? targetCount : AppModel.demoDotCount
    }

    private func playOrStop() {
        if isActive {
            if let place = model.selectedGroup {
                model.stop(placeID: place.id)
            }
        } else if targetCount > 0, !isStarting {
            isStarting = true
            Task {
                await model.start(config)
                isStarting = false
            }
        }
    }

    private func startPreview() {
        guard preview == nil, !isActive, !reduceMotion else { return }
        let engine = ShowEngine(config: config, count: previewCount, tuning: tuning)
        preview = engine
        engine.start()
    }

    private func stopPreview() {
        preview?.stop()
        preview = nil
    }

    private func update(speed: Double? = nil, brightness: Double? = nil) {
        var next = tuning
        if let speed { next.speed = speed }
        if let brightness { next.brightness = brightness }
        model.setTuning(next, for: config.id)
        preview?.speed = next.clamped.speed
        preview?.brightness = next.clamped.brightness
    }
}

/// One glowing dot per light, laid out for a television: fewer in a row and far larger than on a phone.
private struct TVStageDots: View {
    let dots: [DotVisual]

    private static let spacing = 44.0

    var body: some View {
        let columns = Self.columns(for: dots.count)
        LazyVGrid(
            columns: Array(repeating: GridItem(.flexible(), spacing: Self.spacing), count: columns),
            spacing: Self.spacing
        ) {
            ForEach(dots) { dot in
                GlowDot(visual: dot)
            }
        }
        .frame(maxWidth: Double(columns) * Self.dotSize(for: dots.count) + Double(columns - 1) * Self.spacing)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L10n.showPreviewOf(L10n.countLights(dots.count)))
    }

    static func columns(for count: Int) -> Int {
        switch count {
        case ...1: 1
        case 2...3: count
        case 4: 2
        case 5...6: 3
        case 7...12: 4
        case 13...20: 5
        case 21...30: 6
        default: 8
        }
    }

    static func dotSize(for count: Int) -> Double {
        switch count {
        case ...6: 220
        case 7...12: 170
        case 13...20: 130
        default: 96
        }
    }
}

/// A setting with a button to either side of its value: the remote has no way to drag a slider.
private struct TVStepRow: View {
    let title: String
    let valueText: String
    /// For the names tests find the parts by.
    let name: String
    let lessLabel: String
    let moreLabel: String
    let canLess: Bool
    let canMore: Bool
    let move: (_ up: Bool) -> Void

    var body: some View {
        HStack(spacing: 20) {
            Text(title)
                .font(.callout.weight(.semibold))
                .foregroundStyle(Theme.text)
            Spacer()
            Button {
                move(false)
            } label: {
                Image(systemName: "minus")
            }
            .disabled(!canLess)
            .accessibilityLabel(lessLabel)
            .accessibilityIdentifier("\(name)-down")
            Text(valueText)
                .font(.callout.monospacedDigit())
                .foregroundStyle(Theme.text)
                .frame(minWidth: 130)
                .accessibilityIdentifier("\(name)-value")
            Button {
                move(true)
            } label: {
                Image(systemName: "plus")
            }
            .disabled(!canMore)
            .accessibilityLabel(moreLabel)
            .accessibilityIdentifier("\(name)-up")
        }
        .accessibilityElement(children: .contain)
    }
}
