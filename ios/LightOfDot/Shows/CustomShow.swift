import Foundation

/// One light's colour in a step of a custom show. Brightness 0 switches the light off.
struct StepColor: Codable, Equatable, Hashable, Sendable {
    /// Position on the colour wheel, 0...1.
    var hue: Double
    /// 0 is white, 1 is the full colour.
    var saturation: Double
    /// 0...1.
    var brightness: Double

    /// Stored under the same short names as on Android.
    private enum CodingKeys: String, CodingKey {
        case hue = "h"
        case saturation = "s"
        case brightness = "b"
    }

    /// The colour at full strength; how bright the light is comes from `brightness`.
    var rgb: RGB { RGB(hue: hue, saturation: saturation, value: 1) }

    var isOff: Bool { brightness <= 0.001 }

    var clamped: StepColor {
        StepColor(
            hue: min(max(hue, 0), 1),
            saturation: min(max(saturation, 0), 1),
            brightness: min(max(brightness, 0), 1)
        )
    }
}

/// One step of a custom show: the lights glide to `colors` for `fadeMs`, then hold until `durationMs` is over.
struct TimelineStep: Codable, Equatable, Hashable, Sendable {
    var durationMs: Double
    var fadeMs: Double
    /// One colour for all lights, or up to six that repeat along the lights in this order.
    var colors: [StepColor]

    static let durationRange = 300.0...60_000.0
    static let maxColors = 6
    /// The step lengths the editor offers, in seconds.
    static let durationChoices: [Double] = [0.3, 0.5, 0.75, 1, 1.5, 2, 3, 4, 5, 6, 8, 10, 15, 20, 30, 45, 60]

    /// A change this quick is a jump, not a fade; such steps are held long enough to stay under three a second.
    var isAbrupt: Bool { fadeMs < 150 }

    var sanitized: TimelineStep {
        let duration = min(max(durationMs, Self.durationRange.lowerBound), Self.durationRange.upperBound)
        let kept = colors.prefix(Self.maxColors).map(\.clamped)
        return TimelineStep(
            durationMs: duration,
            fadeMs: min(max(fadeMs, 0), duration),
            colors: kept.isEmpty ? [StepColor(hue: 0, saturation: 0, brightness: 0.8)] : kept
        )
    }
}

/// A show the user built in the editor: steps that play in order and repeat.
struct CustomShow: Codable, Equatable, Identifiable, Sendable {
    var id: String
    var name: String
    var steps: [TimelineStep]

    static let idPrefix = "custom-"
    static let maxSteps = 24
    static let maxNameLength = 30
    static let defaultName = L10n.customDefaultName

    /// What a new show starts with: amber, rose and violet, four seconds each.
    static let starterSteps: [TimelineStep] = [
        TimelineStep(durationMs: 4_000, fadeMs: 2_000, colors: [StepColor(hue: 0.09, saturation: 0.75, brightness: 0.9)]),
        TimelineStep(durationMs: 4_000, fadeMs: 2_000, colors: [StepColor(hue: 0.95, saturation: 0.6, brightness: 0.8)]),
        TimelineStep(durationMs: 4_000, fadeMs: 2_000, colors: [StepColor(hue: 0.74, saturation: 0.7, brightness: 0.7)]),
    ]

    /// How long one pass through the steps takes at normal speed.
    var loopMs: Double { steps.reduce(0) { $0 + $1.durationMs } }

    /// This show with every value brought inside its limits.
    var sanitized: CustomShow {
        let trimmed = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(Self.maxNameLength))
        let kept = steps.prefix(Self.maxSteps).map(\.sanitized)
        return CustomShow(
            id: id,
            name: trimmed.isEmpty ? Self.defaultName : trimmed,
            steps: kept.isEmpty ? Self.starterSteps : kept
        )
    }

    /// The show in the form the engine plays.
    var config: ShowConfig {
        let clean = sanitized
        var palette: [RGB] = []
        for color in clean.steps.flatMap(\.colors) where !color.isOff && !palette.contains(color.rgb) {
            palette.append(color.rgb)
            if palette.count == 6 { break }
        }
        if palette.isEmpty {
            palette = [.white]
        }
        let count = clean.steps.count
        return ShowConfig(
            id: clean.id,
            name: clean.name,
            tagline: L10n.customTagline(steps: L10n.countSteps(count), duration: formatDuration(clean.loopMs)),
            description: L10n.customDescription(count),
            pattern: .timeline,
            palette: palette,
            base: palette[0],
            intense: count > 1 && clean.steps.contains { $0.isAbrupt && $0.durationMs < 1_000 },
            timeline: clean.steps
        )
    }
}

/// A length of time as people read it: "0.3 s", "4 s", "1 min 12 s".
func formatDuration(_ milliseconds: Double) -> String {
    let seconds = max(milliseconds, 0) / 1_000
    guard seconds < 60 else {
        let total = Int(seconds.rounded())
        return total % 60 == 0 ? L10n.durationMinutes(total / 60) : L10n.durationMinutesSeconds(minutes: total / 60, seconds: total % 60)
    }
    let hundredths = Int((seconds * 100).rounded())
    if hundredths % 100 == 0 {
        return L10n.durationSeconds("\(hundredths / 100)")
    }
    if hundredths % 10 == 0 {
        return L10n.durationSeconds("\(hundredths / 100).\(hundredths % 100 / 10)")
    }
    return L10n.durationSeconds("\(hundredths / 100).\(hundredths % 100 < 10 ? "0" : "")\(hundredths % 100)")
}
