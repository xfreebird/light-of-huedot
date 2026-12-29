import SwiftUI

/// One show: a live dot preview, its two settings, and the play button. It acts on the current place:
/// Play starts the show there, and the stage shows what plays there.
struct ShowView: View {
    let config: ShowConfig
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var preview: ShowEngine?
    @State private var isStarting = false
    @State private var space = ScreenSpace()
    @State private var shared = SharedText()

    private var arrangement: PaneArrangement { Layout.arrangement(for: space) }

    /// This show plays in the current place. It may play in others as well; this screen is about this one.
    private var isActive: Bool { model.activeShowID == config.id }
    private var tuning: ShowTuning { model.tuning(for: config.id) }
    private var targetCount: Int { model.targetLights.count }

    var body: some View {
        Group {
            if arrangement == .single {
                narrowBody
            } else {
                paneBody
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .pageBackground()
        .measuringScreenSpace($space)
        .navigationTitle(config.name)
        .onScreenShow(config)
        .inlineTitle()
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
        // One flag says the list of places is open, whichever screen opened it; it opens over the screen
        // that is seen.
        .sheet(isPresented: Binding(
            get: { model.showsPlaces && model.path.last == .show(config.id) }, set: { model.showsPlaces = $0 }
        )) {
            PlacePicker()
                .presentationDetents([.medium, .large])
        }
        .toolbar {
            // Only a show the person made can be changed or handed on; everyone has the built-in ones.
            if let own = model.customShow(id: config.id) {
                if let text = shared.text(for: own) {
                    ToolbarItem(placement: .primaryAction) {
                        ShareLink(item: text) {
                            Label(L10n.shareAction, systemImage: "square.and.arrow.up")
                        }
                    }
                    .worksInSideBar()
                }
                ToolbarItem(placement: .primaryAction) {
                    // Said to the list of open screens directly, so it holds whatever way this screen was reached.
                    Button {
                        model.path.append(.editor(config.id))
                    } label: {
                        Label(L10n.commonEdit, systemImage: "pencil")
                    }
                    .keyboardShortcut("e", modifiers: .command)
                }
                .worksInSideBar()
            }
        }
    }

    /// One column: the stage, the words, the settings, and the play button fixed at the bottom.
    private var narrowBody: some View {
        ScrollViewReader { page in
            ScrollView {
                VStack(spacing: 24) {
                    stage(fillsPane: false)
                    details
                    controls
                    soundCard
                        .id(Self.soundPlace)
                }
                .padding(20)
                .frame(maxWidth: Layout.columnWidth)
                .frame(maxWidth: .infinity)
            }
            .onAppear { openAtSound(page) }
        }
        .bottomBar {
            playBar
                .frame(maxWidth: Layout.columnWidth)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
        }
    }

    /// Two panes for iPad, the open iPhone Duo and other wide windows: the stage takes one pane, and
    /// everything there is to read and set, with the play button, scrolls in the other. On a device that
    /// stands half open the stage is on the upright half.
    private var paneBody: some View {
        TwoPanes(arrangement: arrangement) {
            stage(fillsPane: true)
        } secondary: {
            ScrollView {
                VStack(spacing: 24) {
                    details
                    controls
                    soundCard
                    playBar
                }
                .padding(.bottom, Layout.paneSpacing)
            }
        }
    }

    /// The width the stage gets in the current arrangement.
    private var stageWidth: CGFloat {
        switch arrangement {
        case .sideBySide(let leading, _): leading - Layout.paneSpacing
        case .stacked, .single: min(space.size.width - 40, Layout.columnWidth)
        }
    }

    private func stage(fillsPane: Bool) -> some View {
        var sideBySide = false
        if case .sideBySide = arrangement { sideBySide = true }
        return VStack(spacing: 16) {
            if fillsPane {
                Spacer(minLength: 0)
            }
            DotField(dots: visibleDots, scale: fillsPane ? Layout.dotScale(forPaneWidth: stageWidth) : 1)
                .padding(.vertical, fillsPane ? 12 : 28)
                .frame(maxWidth: .infinity, minHeight: fillsPane ? 120 : 220)
            if fillsPane {
                Spacer(minLength: 0)
            }
            if let heard {
                SoundMeter(reading: heard)
            }
            Text(stageCaption)
                .font(.footnote)
                .foregroundStyle(Theme.onStageSecondary)
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: fillsPane ? .infinity : nil)
        .background(Theme.stage, in: RoundedRectangle(cornerRadius: 28))
        // The glow of a dot near the edge stays on the stage; on a light page it would look like a stain.
        .clipShape(RoundedRectangle(cornerRadius: 28))
        .overlay(RoundedRectangle(cornerRadius: 28).stroke(Theme.stageHairline, lineWidth: 1))
        .padding(.bottom, fillsPane && sideBySide ? Layout.paneSpacing : 0)
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 14) {
                ShowIllustration(config: config)
                    .frame(width: 96)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                Text(config.tagline)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(Theme.text)
            }
            Text(config.description)
                .font(.body)
                .foregroundStyle(Theme.secondaryText)
            if config.intense {
                Label(L10n.showFlashesNote, systemImage: "exclamationmark.triangle.fill")
                    .font(.subheadline)
                    .foregroundStyle(Theme.warning)
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Theme.warningPanel(0.14), in: RoundedRectangle(cornerRadius: 16))
            }
            if config.pattern == .sound, model.microphoneDenied {
                MicrophoneNotice()
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var controls: some View {
        VStack(spacing: 18) {
            // Live Sound answers as fast as the lights allow; there is no pace to set.
            if config.pattern != .sound {
                TuningSlider(
                    title: L10n.commonSpeed,
                    valueText: String(format: "%.2g×", tuning.speed),
                    value: Binding(
                        get: { tuning.speed },
                        set: { update(speed: $0) }
                    ),
                    range: ShowTuning.speedRange,
                    step: 0.05
                )
            }
            TuningSlider(
                title: L10n.commonBrightness,
                valueText: L10n.commonPercent(Int((tuning.brightness * 100).rounded())),
                value: Binding(
                    get: { tuning.brightness },
                    set: { update(brightness: $0) }
                ),
                range: ShowTuning.brightnessRange,
                step: 0.05
            )
        }
        .padding(18)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.cornerRadius))
    }

    private static let soundPlace = "sound"

    /// Moves the page up to the show's sound when the screen was asked for that way, once.
    private func openAtSound(_ page: ScrollViewProxy) {
        guard model.opensAtSound else { return }
        model.opensAtSound = false
        // After the page is laid out; before that there is nowhere to move to.
        Task { @MainActor in
            page.scrollTo(Self.soundPlace, anchor: .bottom)
        }
    }

    /// The show's sound, where a show can have one: not the show that listens, which would hear itself.
    @ViewBuilder
    private var soundCard: some View {
        if model.canHaveSound(config) {
            ShowSoundCard(config: config)
        }
    }

    /// Whether this place's show is held although the app is in front: it was paused from the system's
    /// controls, which a show with a sound has.
    private var isPaused: Bool {
        isActive && model.currentSession?.isPaused == true
    }

    /// The play button, and beside it the way to another place when there is more than one that could
    /// play at the same time. With one room the button is alone, as it always was.
    private var playBar: some View {
        HStack(spacing: 12) {
            playButton
            if isPaused, let place = model.selectedGroup {
                Button {
                    model.carryOn(placeID: place.id)
                } label: {
                    Label(L10n.showCarryOn, systemImage: "play.fill")
                }
                .pressStyle(PrimaryButtonStyle())
                .accessibilityIdentifier("carry-on")
            }
            if model.hasSeveralPlaces {
                Button {
                    model.showsPlaces = true
                } label: {
                    Image(systemName: "lightbulb.fill")
                        .font(.headline)
                        .foregroundStyle(Theme.tintedWords)
                        .frame(width: 52, height: 52)
                        .floatingControl(in: Circle(), outlined: true)
                        .contentShape(Circle())
                }
                .drawnByTheApp(in: .circle)
                .accessibilityLabel(model.selectedPlaceName ?? L10n.homeYourLights)
                .accessibilityHint(L10n.homeChoosePlaceHint)
                .accessibilityIdentifier("place-button")
            }
        }
    }

    /// One button for both, so that the keyboard's focus stays on it when the show starts and stops.
    private var playButton: some View {
        Button {
            if isActive {
                if let place = model.selectedGroup {
                    model.stop(placeID: place.id)
                }
            } else if !isStarting {
                isStarting = true
                Task {
                    await model.start(config)
                    isStarting = false
                }
            }
        } label: {
            Label(isActive ? L10n.commonStop : playTitle, systemImage: isActive ? "stop.fill" : "play.fill")
        }
        .pressStyle(
            PrimaryButtonStyle(tint: isActive ? Theme.text : Theme.accent, foreground: isActive ? Theme.onText : Theme.onAccent)
        )
        .keyboardShortcut(.space, modifiers: [])
        .accessibilityIdentifier(isActive ? "stop-button" : "play-button")
        .disabled(!isActive && targetCount == 0)
        .opacity(!isActive && targetCount == 0 ? 0.5 : 1)
    }

    /// Names the place, in demo mode as well: there are several, and their names say that they are demo places.
    private var playTitle: String {
        if targetCount == 0 { return L10n.showNoLights }
        return L10n.showPlayIn(model.selectedPlaceName ?? L10n.homeYourLights)
    }

    private var stageCaption: String {
        if isPaused {
            return L10n.commonPaused
        }
        // The app is back and has not yet heard from the bridge, or the bridge cannot be reached.
        if isActive, model.currentSession?.isOnBridge == true {
            return L10n.carriedNote
        }
        if isActive {
            guard model.isDemo else {
                // With several places the stage says which one it shows.
                guard model.hasSeveralPlaces, let place = model.selectedGroup else {
                    return L10n.showPlayingOn(lightCount(targetCount, demo: false))
                }
                return L10n.commonTwoParts(first: L10n.homePlayingIn(model.name(of: place)), second: lightCount(targetCount, demo: false))
            }
            // A space keeps the line, so the stage is as tall as with the caption.
            return model.hidesDemoCaption ? " " : L10n.showPlayingInDemoMode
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

    /// What the microphone hears, while this show plays and is one that listens. A preview never listens,
    /// so it shows no meter that would suggest it does.
    private var heard: SoundReading? {
        isActive ? model.engine?.heard : nil
    }

    private var previewCount: Int {
        targetCount > 0 ? targetCount : AppModel.demoDotCount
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

struct TuningSlider: View {
    let title: String
    let valueText: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title)
                    .font(.headline)
                    .foregroundStyle(Theme.text)
                Spacer()
                Text(valueText)
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(Theme.secondaryText)
            }
            StepSlider(value: $value, range: range, step: step)
                .accessibilityLabel(title)
                .accessibilityValue(valueText)
        }
    }
}

/// A slider that moves in steps. A Mac draws a dot on the track for every step of such a slider, and these
/// have up to two hundred, so there the slider is a plain one and the value is brought to the nearest step.
struct StepSlider: View {
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double

    var body: some View {
        slider
            .arrowsMove { value = SliderKeys.moved(value, by: $0, in: range, step: step) }
    }

    @ViewBuilder
    private var slider: some View {
        #if os(macOS)
        Slider(value: Binding(get: { value }, set: { value = Self.nearestStep(to: $0, in: range, step: step) }), in: range)
        #else
        Slider(value: $value, in: range, step: step)
        #endif
    }

    static func nearestStep(to value: Double, in range: ClosedRange<Double>, step: Double) -> Double {
        guard step > 0 else { return min(max(value, range.lowerBound), range.upperBound) }
        let stepped = range.lowerBound + ((value - range.lowerBound) / step).rounded() * step
        return min(max(stepped, range.lowerBound), range.upperBound)
    }
}

/// The text Share hands out for a show, worked out once per version of the show and not on every frame of
/// a preview.
final class SharedText {
    private var show: CustomShow?
    private var text: String?

    func text(for show: CustomShow) -> String? {
        if show != self.show {
            self.show = show
            text = ShowLink.shareText(for: show)
        }
        return text
    }
}
