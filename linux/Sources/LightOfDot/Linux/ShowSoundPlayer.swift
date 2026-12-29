import Foundation

/// Plays the sound of a show: one audio file, in a loop without a gap, for as long as the show plays
/// (spec/show-sound.md). It takes the place of the iOS app's class of this name.
///
/// - What a file is made of is left to GStreamer; the loop, the fades and the volume are the app's own
///   (`SoundSource`, `SoundMixer`), so a turn ends with the file's last sample and begins with its first.
/// - The sound plays on the desktop's default output and is in its volume mixer under the app's name. Where
///   there is no sound output the show is simply silent.
/// - Other programs play beside it: nothing on Linux takes the sound away from the app.
@MainActor
final class ShowSoundPlayer: ShowSoundOutput {
    static let shared = ShowSoundPlayer()

    var onEvent: ((ShowSoundEvent) -> Void)?

    private let mixer: SoundMixer
    /// Counts the sounds that were asked for, so that what is said about an earlier one is passed over.
    private var number = 0
    /// A sound was asked for and not stopped since.
    private var hasCue = false
    private var wantsToPlay = false
    private var volume = 1.0
    private var wasSounding = false

    /// - Parameter sink: takes the place of the desktop's sound output in tests (see `huedot_output_new`).
    init(sink: String? = nil) {
        mixer = SoundMixer(sink: sink)
        mixer.onFailure = { [weak self] number in
            Task { @MainActor in self?.failed(number) }
        }
    }

    var isSounding: Bool {
        hasCue && wantsToPlay && volume > 0
    }

    func canPlay(_ url: URL) async -> Bool {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(returning: SoundSource.canPlay(url))
            }
        }
    }

    func play(_ url: URL, volume: Double, title: String, place: String) {
        number += 1
        hasCue = true
        wantsToPlay = true
        self.volume = volume
        mixer.play(url, number: number, volume: volume)
        soundingMayHaveChanged()
    }

    func pause() {
        guard hasCue, wantsToPlay else { return }
        wantsToPlay = false
        mixer.setPlays(false)
        soundingMayHaveChanged()
    }

    func resume() {
        guard hasCue else { return }
        wantsToPlay = true
        mixer.setPlays(true)
        soundingMayHaveChanged()
    }

    func setVolume(_ volume: Double) {
        self.volume = volume
        guard hasCue else { return }
        mixer.setVolume(volume)
        soundingMayHaveChanged()
    }

    /// The desktop's mixer names the app, not the show: there is nothing to tell.
    func describe(title: String, place: String) {}

    func stop() {
        guard hasCue else { return }
        hasCue = false
        wantsToPlay = false
        mixer.stop()
        soundingMayHaveChanged()
    }

    /// Waits until a sound that was stopped has faded out, for an app that is about to end.
    func quiet() async {
        for _ in 0..<60 where !mixer.isQuiet {
            try? await Task.sleep(for: .milliseconds(25))
        }
    }

    private func failed(_ number: Int) {
        guard hasCue, number == self.number else { return }
        hasCue = false
        wantsToPlay = false
        wasSounding = false
        onEvent?(.failed)
    }

    private func soundingMayHaveChanged() {
        let sounding = isSounding
        guard sounding != wasSounding else { return }
        wasSounding = sounding
        onEvent?(.soundingChanged)
    }
}
