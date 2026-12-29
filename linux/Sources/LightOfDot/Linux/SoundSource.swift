import CHuedotSound
import Foundation

/// An audio file as an endless row of samples: when it is through, its first sample follows its last one.
///
/// A thread of its own decodes a little ahead of what is heard. A file that is not long is kept as samples
/// after its first turn, so it is decoded once; a longer one is opened again for each turn, which takes less
/// time than what waits in front of the output lasts.
final class SoundSource: @unchecked Sendable {
    struct Format: Equatable, Sendable {
        var rate: Int
        var channels: Int
    }

    /// Up to this many numbers of a turn are kept: a minute and a half in stereo. 32 MB at most.
    static let keptNumbers = 8 << 20
    /// So much is decoded ahead, in seconds.
    static let ahead = 2.0
    /// A file that has not given a first sample after this many seconds is not going to.
    static let patience = 15.0

    private let url: URL
    private let keptNumbers: Int
    private let condition = NSCondition()
    // Guarded by the condition from here on.
    private var formatSeen: Format?
    private var ring: [Float] = []
    private var first = 0
    private var held = 0
    private var hasFailed = false
    private var isCancelled = false

    /// - Parameter keptNumbers: tests set it to 0, to have every turn decoded.
    init(_ url: URL, keptNumbers: Int = SoundSource.keptNumbers) {
        self.url = url
        self.keptNumbers = keptNumbers
    }

    /// Begins to decode. Nothing is delivered before this.
    func begin() {
        let thread = Thread { [self] in run() }
        thread.name = "lightofhuedot-decoder"
        thread.start()
    }

    /// Nobody wants the samples any more; the thread ends by itself.
    func cancel() {
        condition.lock()
        isCancelled = true
        condition.broadcast()
        condition.unlock()
    }

    /// Known once there are samples.
    var format: Format? {
        condition.lock()
        defer { condition.unlock() }
        return formatSeen
    }

    enum Readiness {
        case ready, notYet, failed
    }

    /// Waits up to `seconds` for the first samples, without taking any.
    func waitForFormat(seconds: Double) -> Readiness {
        condition.lock()
        defer { condition.unlock() }
        let deadline = Date(timeIntervalSinceNow: seconds)
        while formatSeen == nil {
            if hasFailed { return .failed }
            if isCancelled || !condition.wait(until: deadline) { return .notYet }
        }
        return .ready
    }

    enum Taken: Equatable {
        /// So many frames (samples of every channel) are at the beginning of the buffer.
        case frames(Int)
        /// Nothing came in time.
        case nothingYet
        /// The file cannot be played: it is gone or damaged.
        case failed
    }

    /// Takes the next frames, as many as there are and `buffer` has room for. Waits up to `seconds` for the
    /// first one.
    func take(into buffer: inout [Float], seconds: Double) -> Taken {
        condition.lock()
        defer { condition.unlock() }
        let deadline = Date(timeIntervalSinceNow: seconds)
        while held == 0 {
            if hasFailed { return .failed }
            if isCancelled || !condition.wait(until: deadline) { return .nothingYet }
        }
        guard let channels = formatSeen?.channels else { return .nothingYet }
        let count = min(held, buffer.count / channels * channels)
        let head = min(count, ring.count - first)
        buffer.withUnsafeMutableBufferPointer { into in
            ring.withUnsafeBufferPointer { from in
                into.baseAddress!.update(from: from.baseAddress! + first, count: head)
                (into.baseAddress! + head).update(from: from.baseAddress!, count: count - head)
            }
        }
        first = (first + count) % ring.count
        held -= count
        condition.broadcast()
        return .frames(count / channels)
    }

    // MARK: - The thread

    private func run() {
        let turn = MP3Turn(file: url)
        var kept: [Float]? = []
        while true {
            guard let delivered = decode(turn, keeping: &kept) else { return }
            // A file without a single sample would be opened again and again.
            guard delivered > 0 else { return fail() }
            if let kept, !kept.isEmpty {
                while kept.withUnsafeBufferPointer(deliver) {}
                return
            }
        }
    }

    /// Decodes the file once. Returns how many frames it had, or nil when it is over: cancelled or failed.
    private func decode(_ turn: MP3Turn?, keeping kept: inout [Float]?) -> Int? {
        guard let decoder = huedot_decoder_new(url.path, turn.map { Int64($0.from) } ?? -1) else {
            fail()
            return nil
        }
        defer { huedot_decoder_free(decoder) }
        var skip = turn?.skip ?? 0
        var left = turn?.count ?? .max
        var delivered = 0
        var waiting = 0.0
        while left > 0 {
            var samples: UnsafePointer<Float>?
            var frames: Int32 = 0
            switch huedot_decoder_next(decoder, 100, &samples, &frames) {
            case HUEDOT_DECODER_SAMPLES:
                waiting = 0
                let channels = Int(huedot_decoder_channels(decoder))
                guard let samples, prepare(Format(rate: Int(huedot_decoder_rate(decoder)), channels: channels)) else {
                    fail()
                    return nil
                }
                let passed = min(skip, Int(frames))
                skip -= passed
                let count = min(Int(frames) - passed, left)
                left -= count
                delivered += count
                let part = UnsafeBufferPointer(start: samples + passed * channels, count: count * channels)
                if kept != nil {
                    if kept!.count + part.count <= keptNumbers {
                        kept!.append(contentsOf: part)
                    } else {
                        kept = nil
                    }
                }
                guard deliver(part) else { return nil }
            case HUEDOT_DECODER_WAIT:
                waiting += 0.1
                if cancelled { return nil }
                if waiting > Self.patience {
                    fail()
                    return nil
                }
            case HUEDOT_DECODER_END:
                return delivered
            default:
                fail()
                return nil
            }
        }
        return delivered
    }

    private var cancelled: Bool {
        condition.lock()
        defer { condition.unlock() }
        return isCancelled
    }

    /// Takes in how the samples come. False when that has changed since the turn before.
    private func prepare(_ format: Format) -> Bool {
        condition.lock()
        defer { condition.unlock() }
        guard formatSeen == nil else { return formatSeen == format }
        formatSeen = format
        ring = [Float](repeating: 0, count: Int(Double(format.rate) * Self.ahead) * format.channels)
        return true
    }

    /// Puts samples into the ring, waiting for room. False when nobody wants them any more.
    private func deliver(_ samples: UnsafeBufferPointer<Float>) -> Bool {
        var done = 0
        condition.lock()
        defer { condition.unlock() }
        while done < samples.count {
            while held == ring.count, !isCancelled {
                condition.wait()
            }
            if isCancelled { return false }
            let at = (first + held) % ring.count
            let count = min(samples.count - done, ring.count - held, ring.count - at)
            ring.withUnsafeMutableBufferPointer { into in
                (into.baseAddress! + at).update(from: samples.baseAddress! + done, count: count)
            }
            held += count
            done += count
            condition.broadcast()
        }
        return true
    }

    private func fail() {
        condition.lock()
        hasFailed = true
        condition.broadcast()
        condition.unlock()
    }

    /// Whether the file gives at least one sample.
    static func canPlay(_ url: URL) -> Bool {
        let source = SoundSource(url)
        source.begin()
        defer { source.cancel() }
        return source.waitForFormat(seconds: patience + 1) == .ready
    }
}
