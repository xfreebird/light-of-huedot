import Accelerate
import Foundation

/// Turns a short window of microphone samples into a `SoundReading`: how loud it is next to the loudest the
/// room has been lately, and which note stands out, if one does. It is plain arithmetic on the samples it is
/// given, so it gives the same answers in tests, on a device and in the Android app, which follows the same
/// steps.
///
/// The note is found with the McLeod pitch method: the window is compared with itself moved along by every
/// candidate period, and the first period at which it matches itself nearly as well as the best one wins.
/// Taking the first rather than the best keeps a sung note from being heard an octave too low.
///
/// It runs on the thread that takes the audio, about ten times a second, so it is written to stay cheap in
/// a debug build too. The sums go through Accelerate: they are the same sums, but as Swift loops they cost
/// a hundred times more unoptimised. And the loops that remain count by hand, because `for ... in` over a
/// range allocates on every pass in a debug build (measured with Swift 6.4).
struct SoundAnalyzer {
    /// The number of samples in one window. At 48 kHz that is 43 ms, long enough to hold three periods of
    /// the lowest note looked for.
    static let windowSize = 2_048
    /// Anything quieter than this is silence.
    static let silenceDb = -50.0
    /// The loudness that counts as full level in a quiet room. The ceiling never drops below it, so
    /// background hiss is not blown up to full brightness.
    static let quietestPeakDb = -30.0
    /// How fast the ceiling comes down after a loud moment, so the show adapts when the room gets quieter.
    static let peakFallDbPerSecond = 3.0
    /// The pitch search works at about this rate; more adds cost without finding a voice any better.
    static let searchRateHz = 12_000.0
    /// The highest and lowest notes looked for.
    static let highestPitchHz = 1_000.0
    static let lowestPitchHz = 70.0
    /// A window that matches itself less well than this has no clear tone.
    static let clarityThreshold = 0.6
    /// The first period that matches at least this share of the best match is taken as the note.
    static let firstMatchShare = 0.9

    let sampleRate: Double
    /// How many samples are averaged into one for the pitch search.
    private let decimation: Int
    /// The sample rate after that.
    private let rate: Double
    private let tauMin: Int
    private let tauMax: Int
    /// The loudest the room has been lately, in decibels.
    private var peakDb = SoundAnalyzer.quietestPeakDb
    // Working space, made once so that analysing a window allocates nothing.
    private var centered: [Double]
    private var decimated: [Double]
    private let averaging: [Double]
    private var match: [Double]
    private var keyLags: [Int] = []

    init(sampleRate: Double) {
        let usable = sampleRate.isFinite && sampleRate > 0 ? min(sampleRate, 1e9) : 0
        self.sampleRate = usable
        decimation = min(max(1, Int(floor(usable / Self.searchRateHz))), Self.windowSize)
        let count = Self.windowSize / decimation
        rate = usable / Double(decimation)
        tauMin = Int(floor(rate / Self.highestPitchHz))
        tauMax = min(Int(ceil(rate / Self.lowestPitchHz)), count / 2)
        centered = Array(repeating: 0, count: Self.windowSize)
        decimated = Array(repeating: 0, count: count)
        averaging = Array(repeating: 1 / Double(decimation), count: decimation)
        match = Array(repeating: 0, count: tauMax + 1)
        keyLags.reserveCapacity(tauMax + 1)
    }

    /// Analyses one window of `windowSize` mono samples in -1...1. `secondsSinceLast` is the time since the
    /// window before it, which is how far the loudness ceiling has come down meanwhile.
    mutating func analyze(_ samples: [Float], secondsSinceLast: Double) -> SoundReading {
        samples.withUnsafeBufferPointer { analyze($0, secondsSinceLast: secondsSinceLast) }
    }

    /// The same for samples that are not in an array, as on the audio thread. A window of any other length
    /// reads as silence.
    mutating func analyze(_ samples: UnsafeBufferPointer<Float>, secondsSinceLast: Double) -> SoundReading {
        guard samples.count == Self.windowSize, let input = samples.baseAddress else { return .silent }
        let count = vDSP_Length(Self.windowSize)

        // Loudness, with the mean taken out so a microphone's constant offset does not count as sound.
        var energy = 0.0
        centered.withUnsafeMutableBufferPointer { buffer in
            guard let x = buffer.baseAddress else { return }
            var mean = 0.0
            vDSP_vspdp(input, 1, x, 1, count)
            vDSP_meanvD(x, 1, &mean, count)
            var offset = -mean
            vDSP_vsaddD(x, 1, &offset, x, 1, count)
            vDSP_svesqD(x, 1, &energy, count)
        }
        // Samples that are not numbers would otherwise leave the ceiling at infinity for good.
        guard energy.isFinite else { return .silent }
        let db = 20 * log10(max((energy / Double(Self.windowSize)).squareRoot(), 1e-7))
        peakDb = max(Self.quietestPeakDb, db, peakDb - Self.peakFallDbPerSecond * max(secondsSinceLast, 0))
        guard db >= Self.silenceDb else { return .silent }
        let level = Self.unit((db - Self.silenceDb) / (peakDb - Self.silenceDb))

        guard let tone = tone() else {
            return SoundReading(level: level, pitchHz: nil, clarity: 0)
        }
        return SoundReading(level: level, pitchHz: tone.pitchHz, clarity: Self.unit(tone.match))
    }

    /// The best match in the window now in `centered` and, when it is clear enough, the pitch it stands for.
    /// Nil when the window never stops matching itself or never matches itself again within the periods
    /// looked for, as a single slow swing does.
    private mutating func tone() -> (pitchHz: Double?, match: Double)? {
        guard tauMax >= 1 else { return nil }
        measureMatch()

        // A window always matches itself at no shift at all. A period can only begin after that first match
        // has gone, which is where the match first turns negative.
        var lag = 1
        while lag <= tauMax, match[lag] >= 0 {
            lag += 1
        }

        // The best lag of each stretch of positive match after that is a candidate period.
        keyLags.removeAll(keepingCapacity: true)
        var best = -Double.infinity
        while lag <= tauMax {
            guard match[lag] > 0 else {
                lag += 1
                continue
            }
            var top = lag
            var end = lag
            while end <= tauMax, match[end] > 0 {
                if match[end] > match[top] {
                    top = end
                }
                end += 1
            }
            // A stretch that is still rising where the search stops has its real peak further on.
            let stillRising = end > tauMax && top == tauMax
            if top >= tauMin, !stillRising {
                keyLags.append(top)
                best = max(best, match[top])
            }
            lag = end
        }
        guard !keyLags.isEmpty else { return nil }
        guard best >= Self.clarityThreshold else { return (nil, best) }
        // The first candidate that is nearly as good as the best one. The best one itself always is.
        var candidate = 0
        while match[keyLags[candidate]] < Self.firstMatchShare * best {
            candidate += 1
        }
        let tau = keyLags[candidate]

        // The real peak lies between two lags; a parabola through the three values around it says where.
        let peak = match[tau]
        var shift = 0.0
        if tau + 1 <= tauMax {
            let before = match[tau - 1], after = match[tau + 1]
            let curve = before - 2 * peak + after
            if curve != 0 {
                shift = 0.5 * (before - after) / curve
            }
        }
        return (rate / (Double(tau) + shift), peak)
    }

    /// Fills `match` with how well the window matches itself moved along by each lag up to `tauMax`:
    /// 1 is a perfect match, -1 the exact opposite, 0 no likeness (or no sound to compare).
    private mutating func measureMatch() {
        let step = vDSP_Stride(decimation)
        let taps = vDSP_Length(decimation)
        let count = decimated.count
        // Each sample of the slower signal is the mean of `decimation` samples of the window.
        decimated.withUnsafeMutableBufferPointer { buffer in
            guard let y = buffer.baseAddress else { return }
            vDSP_desampD(centered, step, averaging, y, vDSP_Length(count), taps)
        }
        decimated.withUnsafeBufferPointer { buffer in
            guard let y = buffer.baseAddress else { return }
            var tau = 0
            while tau <= tauMax {
                let length = vDSP_Length(count - tau)
                var cross = 0.0
                var early = 0.0
                var late = 0.0
                vDSP_dotprD(y, 1, y + tau, 1, &cross, length)
                vDSP_svesqD(y, 1, &early, length)
                vDSP_svesqD(y + tau, 1, &late, length)
                let power = early + late
                match[tau] = power > 0 ? 2 * cross / power : 0
                tau += 1
            }
        }
    }

    private static func unit(_ value: Double) -> Double {
        min(max(value, 0), 1)
    }
}
