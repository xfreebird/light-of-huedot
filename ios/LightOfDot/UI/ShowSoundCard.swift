import AVKit
import SwiftUI
import UniformTypeIdentifiers

/// The sound of a show, on the show's screen (spec/show-sound.md): the way to pick an audio file, and
/// for a show that has one its name, its volume, the AirPlay button and the ways to change or remove it.
///
/// A built-in show came with a sound (section 5). Its card has the switch for it, and in place of the
/// way to remove it the way back from a file of the person's own to the sound that came with the app.
///
/// A show without a sound may be waiting for one: the sound a community show came with, which is being
/// fetched from the website or could not be (spec/community-sound.md, section 4), or a sound the person's
/// other devices have, which is on its way from iCloud. The card says so above the way to pick a file.
struct ShowSoundCard: View {
    @Environment(AppModel.self) private var model
    let config: ShowConfig

    @State private var isPicking = false
    @State private var isAdding = false
    @State private var problem: String?

    private var sound: ShowSound? { model.sound(for: config.id) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if model.soundSetting(for: config.id).cameWithApp != nil {
                builtIn
            } else if let sound {
                chosen(sound)
            } else {
                if let offer = model.soundOffer(for: config.id) {
                    offered(offer)
                } else if model.awaitedSound(for: config.id) != nil {
                    waiting(L10n.showSoundAwaited)
                        .accessibilityIdentifier("sound-awaited")
                }
                empty
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.cornerRadius))
        .fileImporter(isPresented: $isPicking, allowedContentTypes: [.audio]) { result in
            if case .success(let file) = result {
                add(file)
            }
        }
        .alert(
            problem ?? "",
            isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })
        ) {}
    }

    private var empty: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button {
                isPicking = true
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "music.note")
                    Text(L10n.showSoundAdd)
                    if isAdding {
                        ProgressView()
                            .controlSize(.small)
                    }
                }
                .font(.headline)
                .foregroundStyle(Theme.tintedWords)
                .padding(.horizontal, 16)
                .frame(minHeight: 44)
                .floatingControl(in: Capsule(), fill: Theme.buttonOnCard)
                .contentShape(Capsule())
            }
            .drawnByTheApp(in: .capsule)
            .disabled(isAdding)
            .accessibilityIdentifier("sound-add")
            Text(model.soundsGoToCloud ? L10n.showSoundHintCloud : L10n.showSoundHint)
                .font(.footnote)
                .foregroundStyle(Theme.secondaryText)
        }
    }

    /// The sound this show came with, which is not here: on its way, or it could not be fetched. Then
    /// the person tries again or leaves it; until one of the two, the card goes on saying so.
    @ViewBuilder
    private func offered(_ state: AppModel.SoundOfferState) -> some View {
        switch state {
        case .fetching:
            waiting(L10n.showSoundFetching)
                .accessibilityIdentifier("sound-fetching")
        case .failed:
            VStack(alignment: .leading, spacing: 12) {
                Label(L10n.showSoundFetchFailed, systemImage: "exclamationmark.triangle.fill")
                    .font(.subheadline)
                    .foregroundStyle(Theme.warning)
                    .accessibilityIdentifier("sound-fetch-failed")
                HStack(spacing: 12) {
                    Button {
                        model.fetchOfferedSound(for: config.id)
                    } label: {
                        choice(L10n.showSoundFetchAgain)
                    }
                    .drawnByTheApp(in: .capsule)
                    .accessibilityIdentifier("sound-fetch-again")
                    Button {
                        model.leaveOfferedSound(for: config.id)
                    } label: {
                        choice(L10n.showSoundFetchLeave)
                    }
                    .drawnByTheApp(in: .capsule)
                    .accessibilityIdentifier("sound-fetch-leave")
                }
            }
            .padding(.bottom, 4)
        }
    }

    private func choice(_ title: String) -> some View {
        Text(title)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(Theme.tintedWords)
            .padding(.horizontal, 16)
            .frame(minHeight: 40)
            .floatingControl(in: Capsule(), fill: Theme.buttonOnCard)
            .contentShape(Capsule())
    }

    private func waiting(_ text: String) -> some View {
        HStack(spacing: 10) {
            ProgressView()
                .controlSize(.small)
            Text(text)
                .font(.subheadline)
                .foregroundStyle(Theme.secondaryText)
        }
    }

    /// The sound of a built-in show: the one it came with, or a file of the person's own in its place.
    @ViewBuilder
    private var builtIn: some View {
        let setting = model.soundSetting(for: config.id)
        let isAwaited = setting.own == nil && model.awaitedSound(for: config.id) != nil
        if setting.isOff {
            heading
            soundSwitch(isOn: false)
        } else {
            headingWithSpeakers
            soundSwitch(isOn: true)
            if isAwaited {
                waiting(L10n.showSoundAwaited)
                    .accessibilityIdentifier("sound-awaited")
            } else {
                name(setting.own?.name ?? L10n.showSoundCameWithApp)
                if model.soundIsMissing(for: config.id) {
                    missing(setting.own == nil ? L10n.showSoundMissing : L10n.showSoundMissingOwn)
                }
                volume(setting.volume)
            }
            HStack(spacing: 16) {
                pickButton(setting.own == nil ? L10n.showSoundUseOwn : L10n.showSoundReplace)
                Spacer(minLength: 8)
                if setting.own != nil || isAwaited {
                    Button {
                        model.removeSound(for: config.id)
                    } label: {
                        roundIcon(L10n.showSoundBackToOwn, symbol: "arrow.uturn.backward", tint: Theme.tintedWords)
                    }
                    .drawnByTheApp(in: .circle)
                    .help(L10n.showSoundBackToOwn)
                    .accessibilityIdentifier("sound-back")
                }
            }
            notes
        }
    }

    private func soundSwitch(isOn: Bool) -> some View {
        Toggle(isOn: Binding(get: { isOn }, set: { model.setSoundOn($0, for: config.id) })) {
            // The switch stands at the card's edge on a Mac as well.
            Text(L10n.showSoundOn)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
            .modifier(CardSwitchStyle())
            .font(.subheadline)
            .foregroundStyle(Theme.text)
            .tint(Theme.accent)
            .accessibilityIdentifier("sound-on")
    }

    /// The sound of a show of the person's own.
    @ViewBuilder
    private func chosen(_ sound: ShowSound) -> some View {
        headingWithSpeakers
        name(sound.name)
        if model.soundIsMissing(for: config.id) {
            missing(L10n.showSoundMissing)
        }
        volume(sound.volume)
        HStack(spacing: 16) {
            pickButton(L10n.showSoundReplace)
            Spacer(minLength: 8)
            Button(role: .destructive) {
                model.removeSound(for: config.id)
            } label: {
                roundIcon(L10n.showSoundRemove, symbol: "trash", tint: Theme.warning)
            }
            .drawnByTheApp(in: .circle)
            .accessibilityIdentifier("sound-remove")
        }
        notes
    }

    private var heading: some View {
        Text(L10n.showSoundTitle)
            .font(.headline)
            .foregroundStyle(Theme.text)
    }

    private var headingWithSpeakers: some View {
        HStack(spacing: 12) {
            heading
            Spacer(minLength: 8)
            #if os(iOS) || os(macOS)
            // visionOS has no such button; there the speakers are chosen in Control Centre.
            AirPlayButton()
                .frame(width: 40, height: 40)
                .floatingControl(in: Circle(), fill: Theme.buttonOnCard)
                .accessibilityLabel(L10n.showSoundSpeakers)
                .accessibilityIdentifier("sound-speakers")
            #endif
        }
    }

    private func name(_ text: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "music.note")
                .foregroundStyle(Theme.tintedWords)
                .accessibilityHidden(true)
            Text(text)
                .font(.subheadline)
                .foregroundStyle(Theme.text)
                .lineLimit(1)
                .truncationMode(.middle)
                .accessibilityIdentifier("sound-name")
        }
    }

    private func missing(_ text: String) -> some View {
        Label(text, systemImage: "exclamationmark.triangle.fill")
            .font(.footnote)
            .foregroundStyle(Theme.warning)
            .accessibilityIdentifier("sound-missing")
    }

    private func volume(_ volume: Double) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "speaker.fill")
                .foregroundStyle(Theme.secondaryText)
                .accessibilityHidden(true)
            StepSlider(
                value: Binding(get: { volume }, set: { model.setSoundVolume($0, for: config.id) }),
                range: ShowSound.volumeRange,
                step: 0.05
            )
            .accessibilityLabel(L10n.showSoundVolume)
            .accessibilityValue(L10n.commonPercent(Int((volume * 100).rounded())))
            Image(systemName: "speaker.wave.3.fill")
                .foregroundStyle(Theme.secondaryText)
                .accessibilityHidden(true)
        }
    }

    private func pickButton(_ title: String) -> some View {
        HStack(spacing: 16) {
            Button {
                isPicking = true
            } label: {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.tintedWords)
                    .padding(.horizontal, 16)
                    .frame(minHeight: 40)
                    .floatingControl(in: Capsule(), fill: Theme.buttonOnCard)
                    .contentShape(Capsule())
            }
            .drawnByTheApp(in: .capsule)
            .disabled(isAdding)
            .accessibilityIdentifier("sound-pick")
            if isAdding {
                ProgressView()
                    .controlSize(.small)
            }
        }
    }

    private func roundIcon(_ title: String, symbol: String, tint: Color) -> some View {
        Label(title, systemImage: symbol)
            .labelStyle(.iconOnly)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(tint)
            .frame(width: 40, height: 40)
            .floatingControl(in: Circle(), fill: Theme.buttonOnCard)
            .contentShape(Circle())
    }

    /// Why nothing is heard while sounds are switched off in Settings; on an iPhone and iPad otherwise
    /// what the sound does with the screen locked.
    @ViewBuilder
    private var notes: some View {
        if !model.playsSounds {
            note(L10n.showSoundAllOff)
                .accessibilityIdentifier("sound-all-off")
        } else {
            #if os(iOS)
            note(L10n.showSoundLockedNote)
            #endif
        }
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(.footnote)
            .foregroundStyle(Theme.secondaryText)
    }

    /// The app copies the file, so the one that was picked is only read, and only now.
    private func add(_ file: URL) {
        isAdding = true
        Task {
            let scoped = file.startAccessingSecurityScopedResource()
            let outcome = await model.setSound(from: file, for: config.id)
            if scoped {
                file.stopAccessingSecurityScopedResource()
            }
            isAdding = false
            switch outcome {
            case .added: break
            case .tooLarge: problem = L10n.showSoundTooLarge
            case .unplayable: problem = L10n.showSoundUnplayable
            }
        }
    }
}

#if os(iOS)
/// The system's button for choosing where sound plays: this device, AirPlay speakers, headphones.
struct AirPlayButton: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let view = AVRoutePickerView()
        view.prioritizesVideoDevices = false
        view.tintColor = UIColor(Theme.text)
        view.activeTintColor = UIColor(Theme.accent)
        return view
    }

    func updateUIView(_ view: AVRoutePickerView, context: Context) {}
}
#elseif os(macOS)
/// The system's button for choosing where sound plays. On a Mac it is told which player it is for, and
/// that player's sound alone goes to the speakers chosen.
struct AirPlayButton: NSViewRepresentable {
    func makeNSView(context: Context) -> AVRoutePickerView {
        let view = AVRoutePickerView()
        view.isRoutePickerButtonBordered = false
        view.player = ShowSoundPlayer.shared.player
        return view
    }

    func updateNSView(_ view: AVRoutePickerView, context: Context) {}
}
#endif
