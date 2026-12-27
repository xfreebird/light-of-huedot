import Foundation

/// Small deterministic generator (SplitMix64) so a show can be replayed exactly in tests.
struct SeededRandom: RandomNumberGenerator, Sendable {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    /// Uniform value in 0..<1.
    mutating func unit() -> Double {
        Double.random(in: 0..<1, using: &self)
    }

    /// Uniform integer in 0..<upperBound. Returns 0 when `upperBound` is 1 or less.
    mutating func int(_ upperBound: Int) -> Int {
        guard upperBound > 1 else { return 0 }
        return Int.random(in: 0..<upperBound, using: &self)
    }
}
