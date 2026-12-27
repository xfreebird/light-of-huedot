import Foundation

/// Keeps the newest samples from the microphone and decides when they are analysed. A microphone hands sound
/// over in pieces of whatever size it likes; a show only needs to know what the room sounds like about ten
/// times a second, and it wants the newest sound, not all of it.
///
/// It holds its own storage and allocates nothing once made, so it can run on the thread that takes the audio.
struct SoundWindow {
    /// Windows are analysed no closer together than this, however fast sound arrives. Keeps the processor idle.
    static let minimumIntervalSeconds = 0.06

    private var analyzer: SoundAnalyzer
    /// The newest samples, oldest first.
    private var samples = [Float](repeating: 0, count: SoundAnalyzer.windowSize)
    /// How many of them, counted from the end, are sound and not the zeros it started with.
    private var filled = 0
    private var analyzedAt: Double?

    init(sampleRate: Double) {
        analyzer = SoundAnalyzer(sampleRate: sampleRate)
    }

    /// Adds `count` samples, oldest first; `sample` gives the one at each index. What does not fit in a
    /// window is dropped from the old end.
    mutating func append(count: Int, sample: (Int) -> Float) {
        guard count > 0 else { return }
        let size = samples.count
        let taken = min(count, size)
        let skipped = count - taken
        samples.withUnsafeMutableBufferPointer { buffer in
            guard let base = buffer.baseAddress else { return }
            base.update(from: base + taken, count: size - taken)
            let fresh = base + (size - taken)
            // Counted by hand: `for ... in` over a range allocates on every pass in a debug build.
            var index = 0
            while index < taken {
                fresh[index] = sample(skipped + index)
                index += 1
            }
        }
        filled = min(filled + taken, size)
    }

    /// What the newest window sounds like, or nil when it is not full yet or the last one was analysed less
    /// than `minimumIntervalSeconds` ago. `uptime` is the time now, in seconds on a clock that never goes back.
    mutating func readingIfDue(at uptime: Double) -> SoundReading? {
        guard filled == samples.count else { return nil }
        var elapsed = 0.0
        if let analyzedAt {
            elapsed = uptime - analyzedAt
            guard elapsed >= Self.minimumIntervalSeconds else { return nil }
        }
        analyzedAt = uptime
        return analyzer.analyze(samples, secondsSinceLast: elapsed)
    }
}

/// A reading and when it was taken, so that an old one is not taken for what the room sounds like now.
struct TimedReading: Equatable, Sendable {
    /// With no newer reading after this long the microphone has stopped delivering, whatever the reason,
    /// and the lights should not hang on the last thing it heard.
    static let staleAfterSeconds = 0.5

    var reading: SoundReading
    var uptime: Double

    /// The reading, or silence once it is too old.
    func reading(at now: Double) -> SoundReading {
        now - uptime <= Self.staleAfterSeconds ? reading : .silent
    }
}
