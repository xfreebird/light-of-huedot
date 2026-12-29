import AVFoundation
import MediaPlayer
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

/// Plays the sound of a show: one audio file, in a loop without a gap, for as long as the show plays.
///
/// - The loop is the system's (`AVPlayerLooper`). It leaves out the samples an MP3 has before and after
///   its sound, as the file's first frame tells it to, so that the last sample of a turn is followed by the
///   first one of the next. `BuiltInSoundTests` measures that.
/// - It fades in over half a second and out over half a second, so that it never clicks.
/// - It plays as music does: through the device's output or the AirPlay speakers the person chose, and
///   on with the screen locked. On iOS that is what keeps the app running off screen, and with it the show.
/// - The system's controls (Control Centre, the Lock Screen, a headset's button) show the show's name
///   and can pause and stop it. What they ask for goes to the app, which pauses or stops the show.
/// - When the system takes the sound away (a phone call, another app that plays, headphones pulled
///   out), it says so; after a call the sound comes back by itself.
/// - On an Apple TV it is the same: the sound plays on behind other apps, and the remote's Play/Pause
///   button and Control Centre act on it there. While the app is on screen that button belongs to the
///   show's screen.
@MainActor
final class ShowSoundPlayer: ShowSoundOutput {
    /// The app's one player. On a Mac the AirPlay button has to be told which player it is for.
    static let shared = ShowSoundPlayer()

    static let fadeSeconds = 0.5

    let player = AVQueuePlayer()
    var onEvent: ((ShowSoundEvent) -> Void)?

    private var looper: AVPlayerLooper?
    /// The file that was asked for and is not loaded yet, because what played before is still fading out.
    private var next: URL?
    /// A sound was asked for and not stopped since.
    private var hasCue = false
    /// The app wants the sound to be heard: it was asked for and is not paused.
    private var wantsToPlay = false
    /// The system paused the player: a call came in, another app plays, the headphones are gone.
    private var isHeldBySystem = false
    private var volume = 1.0
    private var title = ""
    private var place = ""
    /// The fade that is under way. A later one replaces it.
    private var fade: Task<Void, Never>?
    private var statusObservation: NSKeyValueObservation?
    private var itemObservation: NSKeyValueObservation?
    private var looperObservation: NSKeyValueObservation?
    private var observers: [NSObjectProtocol] = []
    private var wasSounding = false
    /// The show whose sound plays, for its picture in the system's controls. The app says it.
    var shownShow: () -> ShowConfig? = { nil }
    /// The picture that was made last, and the show and colours it is of.
    private var artwork: (showID: String, palette: [RGB], picture: MPMediaItemArtwork)?

    private init() {
        statusObservation = player.observe(\.timeControlStatus) { [weak self] _, _ in
            Task { @MainActor in self?.playerChanged() }
        }
        // A file that is damaged shows here, when the player comes to it.
        itemObservation = player.observe(\.currentItem?.status) { [weak self] player, _ in
            guard player.currentItem?.status == .failed else { return }
            Task { @MainActor in self?.failed() }
        }
        connectSystemControls()
        watchSession()
    }

    var isSounding: Bool {
        hasCue && wantsToPlay && volume > 0 && !isHeldBySystem
    }

    func canPlay(_ url: URL) async -> Bool {
        let asset = AVURLAsset(url: url)
        guard (try? await asset.load(.isPlayable)) == true else { return false }
        let tracks = (try? await asset.loadTracks(withMediaType: .audio)) ?? []
        return !tracks.isEmpty
    }

    func play(_ url: URL, volume: Double, title: String, place: String) {
        // Also a sound that was stopped a moment ago and is still fading out.
        let wasHeard = player.timeControlStatus != .paused
        hasCue = true
        next = url
        wantsToPlay = true
        isHeldBySystem = false
        self.volume = volume
        self.title = title
        self.place = place
        fade?.cancel()
        fade = Task { [weak self] in
            // What played before leaves first, so that two sounds are never heard at once.
            if wasHeard {
                await self?.ramp(to: 0)
            }
            guard let self, !Task.isCancelled else { return }
            self.loadNext()
            self.startIfWanted()
            await self.ramp(to: self.volume)
        }
        tellSystem()
        soundingMayHaveChanged()
    }

    func pause() {
        guard hasCue, wantsToPlay else { return }
        wantsToPlay = false
        fade?.cancel()
        fade = Task { [weak self] in
            await self?.ramp(to: 0)
            guard let self, !Task.isCancelled else { return }
            self.player.pause()
            // Paused before it began: it is ready for when it carries on.
            self.loadNext()
        }
        tellSystem()
        soundingMayHaveChanged()
    }

    func resume() {
        guard hasCue else { return }
        wantsToPlay = true
        isHeldBySystem = false
        fade?.cancel()
        fade = Task { [weak self] in
            if self?.next != nil {
                // Paused and carried on while what played before was still fading out.
                await self?.ramp(to: 0)
            }
            guard let self, !Task.isCancelled else { return }
            self.loadNext()
            self.startIfWanted()
            await self.ramp(to: self.volume)
        }
        tellSystem()
        soundingMayHaveChanged()
    }

    func setVolume(_ volume: Double) {
        self.volume = volume
        guard hasCue else { return }
        // The sound this volume is for has not begun, or it is paused: what plays fades out as it was, and
        // the sound fades in to the new volume.
        if !wantsToPlay || (next != nil && volume > 0) {
            tellSystem()
            soundingMayHaveChanged()
            return
        }
        fade?.cancel()
        fade = nil
        player.volume = Float(volume)
        // Turned down to nothing, the sound is not played at all: silence must not keep the app running.
        if volume > 0 {
            startIfWanted()
        } else {
            player.pause()
            loadNext()
        }
        tellSystem()
        soundingMayHaveChanged()
    }

    func describe(title: String, place: String) {
        self.title = title
        self.place = place
        tellSystem()
    }

    func stop() {
        guard hasCue else { return }
        hasCue = false
        wantsToPlay = false
        isHeldBySystem = false
        fade?.cancel()
        fade = Task { [weak self] in
            await self?.ramp(to: 0)
            guard let self, !Task.isCancelled else { return }
            self.unload()
        }
        tellSystem()
        soundingMayHaveChanged()
    }

    // MARK: - The player

    private func loadNext() {
        guard let url = next else { return }
        next = nil
        load(url)
    }

    /// The loop as this player plays it.
    static func loop(_ item: AVPlayerItem, on player: AVQueuePlayer) -> AVPlayerLooper {
        AVPlayerLooper(player: player, templateItem: item)
    }

    private func load(_ url: URL) {
        looperObservation = nil
        looper?.disableLooping()
        player.pause()
        player.removeAllItems()
        player.volume = 0
        let looper = Self.loop(AVPlayerItem(url: url), on: player)
        // A file that is gone or damaged shows here.
        looperObservation = looper.observe(\.status) { [weak self] looper, _ in
            guard looper.status == .failed else { return }
            Task { @MainActor in self?.failed() }
        }
        self.looper = looper
    }

    private func unload() {
        next = nil
        looperObservation = nil
        looper?.disableLooping()
        looper = nil
        player.pause()
        player.removeAllItems()
        releaseSession()
    }

    private func startIfWanted() {
        guard hasCue, wantsToPlay, volume > 0, looper != nil else { return }
        guard takeSession() else {
            // A call has the sound right now. It comes back when the call is over.
            isHeldBySystem = true
            soundingMayHaveChanged()
            return
        }
        player.play()
    }

    private func failed() {
        guard hasCue, looper != nil else { return }
        hasCue = false
        wantsToPlay = false
        fade?.cancel()
        unload()
        tellSystem()
        wasSounding = false
        onEvent?(.failed)
    }

    /// Moves the player's volume to `target` over the time of a fade, in steps too small to hear.
    private func ramp(to target: Double) async {
        let steps = 25
        let from = Double(player.volume)
        guard abs(from - target) > 0.001 else {
            player.volume = Float(target)
            return
        }
        for step in 1...steps {
            try? await Task.sleep(for: .milliseconds(Int(Self.fadeSeconds * 1_000) / steps))
            if Task.isCancelled { return }
            player.volume = Float(from + (target - from) * Double(step) / Double(steps))
        }
    }

    /// The player stopped or started by something other than this class: the system holds the sound, or
    /// gave it back.
    private func playerChanged() {
        let held = hasCue && wantsToPlay && volume > 0 && looper != nil && player.timeControlStatus == .paused
        guard held != isHeldBySystem else { return }
        isHeldBySystem = held
        tellSystem()
        soundingMayHaveChanged()
    }

    private func soundingMayHaveChanged() {
        let sounding = isSounding
        guard sounding != wasSounding else { return }
        wasSounding = sounding
        onEvent?(.soundingChanged)
    }

    // MARK: - The audio session (iOS, tvOS and visionOS)

    private func takeSession() -> Bool {
        #if os(iOS) || os(visionOS)
        return AudioSessionDesk.shared.setPlays(true)
        #elseif os(tvOS)
        // An Apple TV has no microphone to share the session with: it is set up for playing, and that is all.
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playback, mode: .default, options: [])
            try session.setActive(true)
            return true
        } catch {
            return false
        }
        #else
        return true
        #endif
    }

    private func releaseSession() {
        #if os(iOS) || os(visionOS)
        AudioSessionDesk.shared.setPlays(false)
        #elseif os(tvOS)
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        #endif
    }

    private func watchSession() {
        #if !os(macOS)
        let center = NotificationCenter.default
        let session = AVAudioSession.sharedInstance()
        observers = [
            center.addObserver(forName: AVAudioSession.interruptionNotification, object: session, queue: .main) { [weak self] note in
                let type = (note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt).flatMap(AVAudioSession.InterruptionType.init(rawValue:))
                let options = (note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt).map(AVAudioSession.InterruptionOptions.init(rawValue:)) ?? []
                Task { @MainActor in self?.interrupted(type, shouldResume: options.contains(.shouldResume)) }
            },
            // The audio system started again: the player has lost what it was playing.
            center.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification, object: session, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.interrupted(.ended, shouldResume: true) }
            },
        ]
        #endif
    }

    #if !os(macOS)
    /// A phone call pauses the sound and it comes back afterwards. Another app that starts to play ends
    /// it: the system does not say "resume" then, and the show carries on without its sound until the
    /// person asks for it again.
    private func interrupted(_ type: AVAudioSession.InterruptionType?, shouldResume: Bool) {
        guard hasCue, wantsToPlay, volume > 0 else { return }
        switch type {
        case .began:
            isHeldBySystem = true
        case .ended:
            guard shouldResume else { return }
            isHeldBySystem = false
            fade?.cancel()
            fade = Task { [weak self] in
                guard let self else { return }
                self.startIfWanted()
                await self.ramp(to: self.volume)
            }
        default:
            return
        }
        tellSystem()
        soundingMayHaveChanged()
    }
    #endif

    // MARK: - The system's controls

    private func connectSystemControls() {
        let commands = MPRemoteCommandCenter.shared()
        let asks: [(MPRemoteCommand, ShowSoundEvent)] = [
            (commands.playCommand, .playAsked),
            (commands.pauseCommand, .pauseAsked),
            (commands.togglePlayPauseCommand, .toggleAsked),
            (commands.stopCommand, .stopAsked),
        ]
        for (command, event) in asks {
            command.isEnabled = false
            command.addTarget { [weak self] _ in
                Task { @MainActor in
                    guard let self, self.hasCue else { return }
                    self.onEvent?(event)
                }
                return .success
            }
        }
        // A loop has no next and no previous, and no place to skip to.
        for command in [commands.nextTrackCommand, commands.previousTrackCommand, commands.changePlaybackPositionCommand] {
            command.isEnabled = false
        }
    }

    /// Says what plays to Control Centre and the Lock Screen: the show's name, where it plays, and
    /// whether it is paused. With no sound there is nothing to say, and the controls go away.
    private func tellSystem() {
        let commands = MPRemoteCommandCenter.shared()
        for command in [commands.playCommand, commands.pauseCommand, commands.togglePlayPauseCommand, commands.stopCommand] {
            command.isEnabled = hasCue
        }
        let center = MPNowPlayingInfoCenter.default()
        guard hasCue else {
            center.nowPlayingInfo = nil
            #if os(macOS)
            center.playbackState = .stopped
            #endif
            return
        }
        let isPlaying = isSounding
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: title,
            MPMediaItemPropertyArtist: place,
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.audio.rawValue,
            // A loop has no length and no position.
            MPNowPlayingInfoPropertyIsLiveStream: true,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? 1.0 : 0.0,
        ]
        info[MPMediaItemPropertyArtwork] = picture()
        center.nowPlayingInfo = info
        #if os(macOS)
        center.playbackState = isPlaying ? .playing : .paused
        #endif
    }

    /// The show's own picture, square, for the player in Control Centre and on the Lock Screen.
    private func picture() -> MPMediaItemArtwork? {
        guard let show = shownShow() else { return nil }
        if let artwork, artwork.showID == show.id, artwork.palette == show.palette {
            return artwork.picture
        }
        let side = 600
        guard let drawn = ShowPicture.draw(showID: show.id, palette: show.palette, width: side, height: side) else { return nil }
        let picture = Self.artwork(of: drawn, side: side)
        artwork = (show.id, show.palette, picture)
        return picture
    }

    /// The system asks for the picture on a queue of its own.
    private nonisolated static func artwork(of picture: CGImage, side: Int) -> MPMediaItemArtwork {
        let size = CGSize(width: side, height: side)
        #if canImport(UIKit)
        let image = UIImage(cgImage: picture)
        #else
        let image = NSImage(cgImage: picture, size: size)
        #endif
        return MPMediaItemArtwork(boundsSize: size) { @Sendable _ in image }
    }
}
