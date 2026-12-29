import CPulse
import Foundation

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

/// The computer's microphone, analysed as it comes in. Nothing is kept: every piece of sound is reduced to
/// a `SoundReading` and dropped.
///
/// Sound comes from the desktop's sound server through PulseAudio's simple API, which PipeWire answers as
/// well. The server is asked for one channel of 48 kHz floating-point samples and does the converting, so
/// whatever the microphone delivers the analysis sees the same. Other programs keep playing and recording.
///
/// There is no permission to ask for outside a sandbox: the microphone is the person's own, as for any
/// program they start. `requestAccess` therefore reports whether a sound server answers at all. In a
/// Flatpak the answer depends on the permission the package asks for (`--socket=pulseaudio`).
final class SoundListener: SoundInput, @unchecked Sendable {
    static let sampleRate = 48_000.0

    /// Nil is the source the desktop has chosen as its input.
    private let source: String?
    private let latest = Latest()
    /// Opening and closing the stream can each take a moment, so it happens here and not on the main
    /// thread. `capture` is touched on this queue only.
    private let queue = DispatchQueue(label: "io.github.xfreebird.LightOfHuedot.sound-listener", qos: .userInitiated)
    private var capture: Capture?

    /// - Parameter source: the name of a PulseAudio source to listen to instead of the default one.
    init(source: String? = nil) {
        self.source = source
    }

    deinit {
        capture?.end()
    }

    func requestAccess() async -> Bool {
        let source = source
        return await withCheckedContinuation { continuation in
            queue.async {
                // Already listening: the answer is known.
                if self.capture != nil {
                    continuation.resume(returning: true)
                    return
                }
                // Opened and closed again at once; nothing is read.
                guard let stream = Capture.open(source: source) else {
                    continuation.resume(returning: false)
                    return
                }
                pa_simple_free(stream)
                continuation.resume(returning: true)
            }
        }
    }

    func start() {
        queue.async {
            guard self.capture == nil, let stream = Capture.open(source: self.source) else { return }
            let capture = Capture(stream: stream, latest: self.latest)
            self.capture = capture
            capture.begin()
        }
    }

    func stop() {
        queue.async {
            self.capture?.end()
            self.capture = nil
            // Whatever was heard before must not show up as fresh when listening starts again.
            self.latest.set(nil)
        }
    }

    func reading() -> SoundReading {
        latest.get()?.reading(at: Self.uptime()) ?? .silent
    }

    /// Seconds on a clock that only runs forward and is cheap enough to read on the audio thread.
    static func uptime() -> Double {
        var time = timespec()
        clock_gettime(CLOCK_MONOTONIC, &time)
        return Double(time.tv_sec) + Double(time.tv_nsec) / 1e9
    }
}

/// The newest reading, shared between the thread that takes the audio and whoever asks.
private final class Latest: @unchecked Sendable {
    private let lock = NSLock()
    private var value: TimedReading?

    func get() -> TimedReading? {
        lock.withLock { value }
    }

    func set(_ new: TimedReading?) {
        lock.withLock { value = new }
    }
}

/// One open stream and the thread that reads it.
private final class Capture: @unchecked Sendable {
    /// How many samples are asked for at a time: half a window, about 21 ms.
    private static let chunk = SoundAnalyzer.windowSize / 2

    private let stream: OpaquePointer
    private let latest: Latest
    private let lock = NSLock()
    private var ended = false

    init(stream: OpaquePointer, latest: Latest) {
        self.stream = stream
        self.latest = latest
    }

    /// A stream that records one channel at `SoundListener.sampleRate`. Nil when no sound server answers or
    /// it has nothing to record from.
    static func open(source: String?) -> OpaquePointer? {
        var format = pa_sample_spec(format: PA_SAMPLE_FLOAT32LE, rate: UInt32(SoundListener.sampleRate), channels: 1)
        // Sound is to arrive in pieces of about a chunk, not in the server's default of a couple of seconds.
        let unset = UInt32.max
        var buffering = pa_buffer_attr(
            maxlength: unset, tlength: unset, prebuf: unset, minreq: unset,
            fragsize: UInt32(chunk * MemoryLayout<Float>.size)
        )
        var error: Int32 = 0
        return pa_simple_new(nil, "Light of Huedot", PA_STREAM_RECORD, source, "Live Sound", &format, nil, &buffering, &error)
    }

    func begin() {
        let thread = Thread { [self] in
            run()
        }
        thread.name = "lightofhuedot-sound"
        thread.qualityOfService = .userInitiated
        thread.start()
    }

    /// The thread stops after the piece of sound it is waiting for, and gives the stream back itself.
    func end() {
        lock.withLock { ended = true }
    }

    private func run() {
        defer { pa_simple_free(stream) }
        var window = SoundWindow(sampleRate: SoundListener.sampleRate)
        var samples = [Float](repeating: 0, count: Self.chunk)
        while !lock.withLock({ ended }) {
            var error: Int32 = 0
            let read = samples.withUnsafeMutableBytes { pa_simple_read(stream, $0.baseAddress, $0.count, &error) }
            // The server went away or took the source: listening is over until the show is started again.
            guard read >= 0 else { return }
            samples.withUnsafeBufferPointer { buffer in
                window.append(count: buffer.count) { buffer[$0] }
            }
            let now = SoundListener.uptime()
            if let reading = window.readingIfDue(at: now) {
                latest.set(TimedReading(reading: reading, uptime: now))
            }
        }
    }
}
