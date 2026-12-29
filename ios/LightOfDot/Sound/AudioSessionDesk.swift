#if os(iOS) || os(visionOS)
import AVFoundation

/// The app's one audio session, set up for what the app does with sound at the moment: it may listen
/// (the Live Sound show), play (the sound of a show), both, or neither. The microphone and the player
/// each say what they need, and neither undoes what the other set up.
///
/// A Mac has no audio session: there the microphone is simply opened and the player simply plays.
final class AudioSessionDesk: @unchecked Sendable {
    static let shared = AudioSessionDesk()

    /// How the session is set up.
    enum Setup: Equatable {
        /// Nothing needs sound: the session is given back, and other apps' sound comes back up.
        case idle
        /// Listening only, set up to disturb as little as possible (see `SoundListener`).
        case listening
        /// Playing only: as music is played, also with the screen locked and through AirPlay.
        case playing
        /// A show listens in one place while the sound of another show plays.
        case both

        init(listens: Bool, plays: Bool) {
            switch (listens, plays) {
            case (false, false): self = .idle
            case (true, false): self = .listening
            case (false, true): self = .playing
            case (true, true): self = .both
            }
        }
    }

    private let lock = NSLock()
    private var listens = false
    private var plays = false

    /// Says that the microphone is wanted, or no longer. False when the session cannot be had right now:
    /// the app is not in front, or a call has it.
    @discardableResult
    func setListens(_ value: Bool) -> Bool {
        lock.withLock {
            listens = value
            return apply()
        }
    }

    /// Says that a sound is about to play, or has ended. False when the session cannot be had right now.
    @discardableResult
    func setPlays(_ value: Bool) -> Bool {
        lock.withLock {
            plays = value
            return apply()
        }
    }

    private func apply() -> Bool {
        let session = AVAudioSession.sharedInstance()
        do {
            switch Setup(listens: listens, plays: plays) {
            case .idle:
                try? session.setActive(false, options: .notifyOthersOnDeactivation)
                return true
            case .listening:
                do {
                    // Play-and-record with mixing, because the plain recording category silences whatever
                    // other apps are playing; sound stays on the speaker, Bluetooth speakers and AirPlay;
                    // measurement mode, so the system does not even out loud and quiet.
                    try session.setCategory(
                        .playAndRecord,
                        mode: .measurement,
                        options: [.mixWithOthers, .defaultToSpeaker, .allowBluetoothA2DP, .allowAirPlay]
                    )
                } catch {
                    // Should a device refuse that combination, listening matters more than the music.
                    try session.setCategory(.record, mode: .measurement)
                }
                // Recording mutes taps and system sounds by default; this show is no reason to.
                try? session.setAllowHapticsAndSystemSoundsDuringRecording(true)
            case .playing:
                try session.setCategory(.playback, mode: .default, options: [])
            case .both:
                try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .allowBluetoothA2DP, .allowAirPlay])
                try? session.setAllowHapticsAndSystemSoundsDuringRecording(true)
            }
            try session.setActive(true)
            return true
        } catch {
            return false
        }
    }
}
#endif
