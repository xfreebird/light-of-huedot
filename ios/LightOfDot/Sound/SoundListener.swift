import AVFoundation
import os

/// The microphone as the app uses it. A stand-in takes its place in tests.
protocol SoundInput: AnyObject, Sendable {
    /// Asks for the microphone if the person was never asked. False when they said no, now or earlier.
    func requestAccess() async -> Bool
    /// Starts listening. Does nothing when it listens already. When the microphone cannot be had right
    /// now it stays off, and a later call tries again.
    func start()
    /// Stops listening and gives the microphone back.
    func stop()
    /// What was heard last. Silence while it does not listen or nothing fresh has come in.
    func reading() -> SoundReading
}

/// The device's microphone, analysed as it comes in. Nothing is kept: every piece of sound is reduced to a
/// `SoundReading` and dropped.
///
/// On a Mac there is no audio session to set up: the microphone is simply opened, and whatever plays keeps
/// playing. On iOS the session is set up so that listening disturbs as little as possible:
/// - play-and-record with mixing, because the plain recording category silences whatever other apps are
///   playing, and the point of the show is often that music is on;
/// - sound keeps going to the speaker, to Bluetooth speakers and to AirPlay, where it was, and not to the
///   earpiece, which is where play-and-record would send it by default;
/// - Bluetooth microphones are left alone, because using one would put the headphones into call quality;
/// - measurement mode and no voice processing, so the system does not even out loud and quiet. The show
///   lives on that difference.
final class SoundListener: SoundInput, @unchecked Sendable {
    private let latest = OSAllocatedUnfairLock<TimedReading?>(initialState: nil)
    /// Taking and releasing the microphone can each take a moment, so it happens here and not on the main
    /// thread. Everything below is touched on this queue only.
    private let queue = DispatchQueue(label: "com.xfreebird.lightofhuedot.sound-listener", qos: .userInitiated)
    /// Listening was asked for and not called off since. It can be true while the microphone is off: during
    /// a phone call, say.
    private var isWanted = false
    private var holdsSession = false
    private var engine: AVAudioEngine?
    private var engineObserver: NSObjectProtocol?
    private var sessionObservers: [NSObjectProtocol] = []

    deinit {
        for observer in sessionObservers {
            NotificationCenter.default.removeObserver(observer)
        }
        if let engineObserver {
            NotificationCenter.default.removeObserver(engineObserver)
        }
        engine?.stop()
    }

    func requestAccess() async -> Bool {
        await AVAudioApplication.requestRecordPermission()
    }

    func start() {
        queue.async {
            self.isWanted = true
            self.watchSession()
            self.open()
        }
    }

    func stop() {
        queue.async {
            guard self.isWanted else { return }
            self.isWanted = false
            self.unwatchSession()
            self.close(releasingSession: true)
        }
    }

    func reading() -> SoundReading {
        let newest = latest.withLock { $0 }
        return newest?.reading(at: Self.uptime()) ?? .silent
    }

    /// Seconds on a clock that only runs forward and is cheap enough to read on the audio thread.
    static func uptime() -> Double {
        Double(clock_gettime_nsec_np(CLOCK_UPTIME_RAW)) / 1e9
    }

    // MARK: - Taking and releasing the microphone

    private func open() {
        guard isWanted else { return }
        if let engine, engine.isRunning { return }
        close(releasingSession: false)

        guard takeSession() else { return }

        let engine = AVAudioEngine()
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        // A device with nothing to record from reports a format without a rate; tapping that would crash.
        guard format.sampleRate > 0, format.channelCount > 0 else {
            releaseSession()
            return
        }
        // The tap is given the format the microphone already has, which is the only one it accepts. The
        // system decides how much sound it hands over at a time (a tenth of a second or more).
        let tap = SoundTap(sampleRate: format.sampleRate, latest: latest)
        input.installTap(onBus: 0, bufferSize: AVAudioFrameCount(SoundAnalyzer.windowSize), format: format) { buffer, _ in
            tap.receive(buffer)
        }
        engine.prepare()
        do {
            try engine.start()
        } catch {
            input.removeTap(onBus: 0)
            releaseSession()
            return
        }
        // Headphones going in or out can change the microphone's rate. The engine stops itself then and
        // has to be set up again for the new one.
        engineObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil
        ) { [weak self] _ in
            guard let self else { return }
            self.queue.async { self.reopen() }
        }
        self.engine = engine
    }

    /// Stops listening. The session is kept when the microphone is about to be taken again, or when the
    /// system has already taken the session away.
    private func close(releasingSession: Bool) {
        if let engineObserver {
            NotificationCenter.default.removeObserver(engineObserver)
            self.engineObserver = nil
        }
        if let engine {
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
            self.engine = nil
        }
        // Whatever was heard before must not show up as fresh when listening starts again.
        latest.withLock { $0 = nil }
        if releasingSession {
            releaseSession()
        }
    }

    private func reopen() {
        close(releasingSession: false)
        open()
    }

    #if os(iOS) || os(visionOS)
    /// False when the microphone cannot be had right now: the app is not in front, or a call has it.
    private func takeSession() -> Bool {
        let session = AVAudioSession.sharedInstance()
        do {
            try configure(session)
            try session.setActive(true)
            holdsSession = true
        } catch {
            return false
        }
        guard session.isInputAvailable else {
            releaseSession()
            return false
        }
        return true
    }

    private func configure(_ session: AVAudioSession) throws {
        do {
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
    }

    private func releaseSession() {
        guard holdsSession else { return }
        holdsSession = false
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
    #else
    private func takeSession() -> Bool {
        true
    }

    private func releaseSession() {}
    #endif

    // MARK: - What the system does to the microphone meanwhile

    private func watchSession() {
        #if os(iOS) || os(visionOS)
        guard sessionObservers.isEmpty else { return }
        let center = NotificationCenter.default
        let session = AVAudioSession.sharedInstance()
        sessionObservers = [
            // A phone call, Siri or an alarm takes the microphone away and may give it back.
            center.addObserver(forName: AVAudioSession.interruptionNotification, object: session, queue: nil) { [weak self] note in
                let value = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
                guard let self, let type = value.flatMap(AVAudioSession.InterruptionType.init(rawValue:)) else { return }
                self.queue.async {
                    switch type {
                    case .began: self.close(releasingSession: false)
                    case .ended: self.open()
                    @unknown default: break
                    }
                }
            },
            // A change of route that leaves the rate alone can still stop the engine.
            center.addObserver(forName: AVAudioSession.routeChangeNotification, object: session, queue: nil) { [weak self] _ in
                guard let self else { return }
                self.queue.async { self.reopenIfStopped() }
            },
            center.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification, object: session, queue: nil) { [weak self] _ in
                guard let self else { return }
                self.queue.async { self.reopen() }
            },
        ]
        #endif
    }

    private func unwatchSession() {
        for observer in sessionObservers {
            NotificationCenter.default.removeObserver(observer)
        }
        sessionObservers = []
    }

    /// Only an engine that was running and no longer is gets set up again. One that could not be started
    /// stays off until the app asks again, so a refusal is not answered with a loop of attempts.
    private func reopenIfStopped() {
        guard let engine, !engine.isRunning else { return }
        reopen()
    }
}

/// What the audio thread works with. It belongs to one tap, which calls it from one thread at a time.
private final class SoundTap: @unchecked Sendable {
    private var window: SoundWindow
    private let latest: OSAllocatedUnfairLock<TimedReading?>

    init(sampleRate: Double, latest: OSAllocatedUnfairLock<TimedReading?>) {
        window = SoundWindow(sampleRate: sampleRate)
        self.latest = latest
    }

    /// Takes one piece of sound, mixed down to one channel, and publishes a reading when one is due.
    /// Nothing here allocates or waits, apart from the moment it takes to store the reading.
    func receive(_ buffer: AVAudioPCMBuffer) {
        let format = buffer.format
        let frames = Int(buffer.frameLength)
        let channelCount = Int(format.channelCount)
        guard let channels = buffer.floatChannelData, !format.isInterleaved, frames > 0, channelCount > 0 else { return }
        if channelCount == 1 {
            let only = channels[0]
            window.append(count: frames) { only[$0] }
        } else {
            let share = 1 / Float(channelCount)
            window.append(count: frames) { index in
                var sum: Float = 0
                var channel = 0
                while channel < channelCount {
                    sum += channels[channel][index]
                    channel += 1
                }
                return sum * share
            }
        }
        let now = SoundListener.uptime()
        guard let reading = window.readingIfDue(at: now) else { return }
        let timed = TimedReading(reading: reading, uptime: now)
        latest.withLock { $0 = timed }
    }
}
