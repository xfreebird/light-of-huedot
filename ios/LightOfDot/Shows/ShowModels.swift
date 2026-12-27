import Foundation

/// What one dot (one light) should look like.
struct DotState: Equatable, Sendable {
    var color: RGB
    /// 0...1. Zero means the light is off.
    var brightness: Double

    var isOn: Bool { brightness > 0.001 }
}

/// A target state plus how long the light takes to get there.
struct DotCommand: Equatable, Sendable {
    var state: DotState
    var transitionMs: Double

    init(_ color: RGB, _ brightness: Double, transitionMs: Double) {
        state = DotState(color: color, brightness: min(max(brightness, 0), 1))
        self.transitionMs = max(transitionMs, 0)
    }
}

/// One step of a show, in show time (before the speed setting is applied).
struct ShowFrame: Equatable, Sendable {
    /// Changes for individual dots, keyed by dot index.
    var dots: [Int: DotCommand] = [:]
    /// A change for every dot at once. Sent as one group command when the bridge allows it.
    var all: DotCommand?
    /// How long to wait before the next frame.
    var holdMs: Double
    /// Real-time lower bound for the wait, whatever the speed. Keeps abrupt changes under three per second.
    var minHoldMs: Double = 0
}

enum PatternKind: String, Sendable, CaseIterable {
    case wave, flicker, lightning, chase, beat, sparkle, lava, breathe
    /// Plays the steps of a show made in the editor.
    case timeline
    /// Follows what the microphone hears.
    case sound
}

/// A show the engine can play: one of the built-in ones, or one made in the editor.
struct ShowConfig: Identifiable, Equatable, Hashable, Sendable {
    let id: String
    let name: String
    let tagline: String
    let description: String
    let pattern: PatternKind
    let palette: [RGB]
    var base: RGB = .black
    var baseBrightness = 0.05
    var minBrightness = 0.5
    var maxBrightness = 1.0
    var stepMs = 400.0
    var cycleMs = 30_000.0
    var spread = 0.5
    var swellMs = 10_000.0
    var attackMs = 100.0
    var decayMs = 1_200.0
    var burst = false
    /// The show contains abrupt flashes; the app shows a notice.
    var intense = false
    /// The steps of a show made in the editor; empty for the built-in shows.
    var timeline: [TimelineStep] = []

    /// Made in the editor, so it can be edited and deleted.
    var isCustom: Bool { id.hasPrefix(CustomShow.idPrefix) }

    var opening: RGB { palette.first ?? .white }
    var midBrightness: Double { (minBrightness + maxBrightness) / 2 }

    /// Palette colour by index, wrapping around.
    func paletteColor(_ index: Int) -> RGB {
        guard !palette.isEmpty else { return .white }
        return palette[((index % palette.count) + palette.count) % palette.count]
    }
}

/// The two things a person can adjust per show.
struct ShowTuning: Codable, Equatable, Sendable {
    var speed = 1.0
    var brightness = 1.0

    static let speedRange = 0.25...2.0
    static let brightnessRange = 0.1...1.0

    var clamped: ShowTuning {
        ShowTuning(
            speed: min(max(speed, Self.speedRange.lowerBound), Self.speedRange.upperBound),
            brightness: min(max(brightness, Self.brightnessRange.lowerBound), Self.brightnessRange.upperBound)
        )
    }
}

/// State handed to a pattern each time it produces a frame.
struct PatternContext: Sendable {
    let count: Int
    let config: ShowConfig
    var random: SeededRandom
    /// Number of frames produced so far. The intro frame is step 0.
    var step = 0
    /// Show time elapsed so far: the sum of every earlier frame's `holdMs`.
    var elapsedMs = 0.0
    /// The brightness setting changed since the last frame, so the dots no longer show what was sent.
    /// A pattern that leaves unchanged dots alone must send them all again.
    var refresh = false
    /// What is heard right now, for the pattern that follows sound. The engine fills it in before every
    /// frame: from the microphone for the show that plays, from a made-up tune everywhere else.
    var sound = SoundReading.silent
}

protocol ShowPattern {
    mutating func next(_ context: inout PatternContext) -> ShowFrame
}
