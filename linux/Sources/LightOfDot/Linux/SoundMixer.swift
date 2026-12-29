import CHuedotSound
import Foundation

/// Plays one sound at a time, in a loop, with fades between one and the next. It has a thread of its own that
/// hands the samples to the desktop; what it is told takes effect there, within a few hundredths of a second.
///
/// While nothing is heard (paused, stopped, turned down to nothing) the desktop's sound output is closed, so
/// the app is in the volume mixer only while it plays. A paused sound carries on from where it was.
final class SoundMixer: @unchecked Sendable {
    /// How long a sound takes to come and to go.
    static let fadeSeconds = 0.5
    /// A change of the volume is spread over this long: too short to notice, long enough not to click.
    static let volumeSeconds = 0.02
    /// How much is handed over at a time.
    private static let pieceSeconds = 0.02

    private struct Sound {
        let number: Int
        let source: SoundSource
    }

    /// See `huedot_output_new`. Nil is the desktop's sound output.
    private let sink: String?
    private let condition = NSCondition()
    // Guarded by the condition: what was asked for.
    private var sound: Sound?
    /// Waits for the one before it to fade out.
    private var next: Sound?
    private var isLeaving = false
    private var plays = false
    private var volume = 1.0
    private var jumps = false
    private var isRunning = false
    private var isSilent = true

    /// Called on the mixer's thread when a sound cannot be played, with the number it was given.
    var onFailure: @Sendable (Int) -> Void = { _ in }

    init(sink: String? = nil) {
        self.sink = sink
    }

    /// Plays a file from its beginning, once what plays now has faded out.
    func play(_ url: URL, number: Int, volume: Double) {
        let source = SoundSource(url)
        source.begin()
        change {
            next?.source.cancel()
            next = Sound(number: number, source: source)
            isLeaving = false
            plays = true
            self.volume = volume
            jumps = false
            if !isRunning {
                isRunning = true
                let thread = Thread { [self] in run() }
                thread.name = "lightofhuedot-player"
                thread.qualityOfService = .userInitiated
                thread.start()
            }
        }
    }

    func setPlays(_ plays: Bool) {
        change {
            self.plays = plays
            jumps = false
        }
    }

    /// Acts at once, but for a sound that is still fading out to make room for the next.
    func setVolume(_ volume: Double) {
        change {
            self.volume = volume
            jumps = true
        }
    }

    func stop() {
        change {
            next?.source.cancel()
            next = nil
            isLeaving = true
        }
    }

    /// True once nothing is heard any more and the output is closed.
    var isQuiet: Bool {
        condition.lock()
        defer { condition.unlock() }
        return isSilent
    }

    private func change(_ body: () -> Void) {
        condition.lock()
        body()
        condition.broadcast()
        condition.unlock()
    }

    // MARK: - The thread

    /// How loud the samples are made, moving to where it should be.
    private struct Gain {
        var now: Float = 0
        private(set) var target: Float = 0
        private var step: Float = 0

        mutating func move(to target: Float, seconds: Double, rate: Int) {
            self.target = target
            step = (target - now) / Float(max(1, seconds * Double(rate)))
        }

        mutating func apply(to samples: inout [Float], frames: Int, channels: Int) {
            samples.withUnsafeMutableBufferPointer { buffer in
                for frame in 0..<frames {
                    if now != target {
                        now += step
                        if step == 0 || (step > 0) == (now >= target) { now = target }
                    }
                    for channel in 0..<channels {
                        buffer[frame * channels + channel] *= now
                    }
                }
            }
        }
    }

    private func run() {
        var gain = Gain()
        var output: OpaquePointer?
        var outputFormat: SoundSource.Format?
        /// Without a sound output the show plays on silently, and the output is looked for again now and then.
        var tryAgainAt = Date.distantPast
        var piece: [Float] = []

        func close(draining: Bool) {
            if let output { huedot_output_free(output, draining) }
            output = nil
            outputFormat = nil
        }

        while true {
            condition.lock()
            let wanted: Float = next == nil && !isLeaving && plays && sound != nil ? Float(volume) : 0
            if gain.now == 0, wanted == 0 {
                // Silence: the moment for whatever waits for it.
                gain = Gain()
                if next != nil || isLeaving {
                    sound?.source.cancel()
                    sound = next
                    next = nil
                    isLeaving = false
                    condition.unlock()
                    continue
                }
                if output != nil {
                    condition.unlock()
                    close(draining: true)
                    continue
                }
                isSilent = true
                condition.wait()
                condition.unlock()
                continue
            }
            isSilent = false
            guard let sound else {
                condition.unlock()
                continue
            }
            let isJump = jumps
            jumps = false
            condition.unlock()

            // Before the first sample there is nothing to fade in: the fade begins with the sound.
            guard let format = sound.source.format else {
                if sound.source.waitForFormat(seconds: 0.1) == .failed { failed(sound) }
                continue
            }
            if wanted != gain.target {
                gain.move(to: wanted, seconds: isJump ? Self.volumeSeconds : Self.fadeSeconds, rate: format.rate)
            }
            let size = Int(Double(format.rate) * Self.pieceSeconds) * format.channels
            if piece.count != size { piece = [Float](repeating: 0, count: size) }

            let frames: Int
            switch sound.source.take(into: &piece, seconds: 0.05) {
            case .frames(let count):
                frames = count
            case .failed:
                failed(sound)
                gain = Gain()
                continue
            case .nothingYet:
                if gain.now == 0 { continue }
                // The decoder is late: silence until it has caught up.
                frames = piece.count / format.channels
                for index in piece.indices { piece[index] = 0 }
            }
            gain.apply(to: &piece, frames: frames, channels: format.channels)

            if output != nil, outputFormat != format {
                close(draining: true)
            }
            if output == nil, Date() >= tryAgainAt {
                output = huedot_output_new(sink, Int32(format.rate), Int32(format.channels))
                outputFormat = output == nil ? nil : format
                if output == nil { tryAgainAt = Date(timeIntervalSinceNow: 5) }
            }
            guard let open = output else {
                Thread.sleep(forTimeInterval: Double(frames) / Double(format.rate))
                continue
            }
            var result = HUEDOT_OUTPUT_FULL
            while result == HUEDOT_OUTPUT_FULL {
                result = huedot_output_push(open, piece, Int32(frames), 200)
            }
            if result == HUEDOT_OUTPUT_GONE {
                close(draining: false)
                tryAgainAt = Date(timeIntervalSinceNow: 1)
            }
        }
    }

    private func failed(_ sound: Sound) {
        condition.lock()
        sound.source.cancel()
        if self.sound?.number == sound.number { self.sound = nil }
        condition.unlock()
        onFailure(sound.number)
    }
}
