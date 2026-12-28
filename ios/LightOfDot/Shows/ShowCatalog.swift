import Foundation

/// The seventeen built-in shows. Keep ids, order, texts and numbers in step with the Android catalog.
enum ShowCatalog {
    static let all: [ShowConfig] = [
        ShowConfig(
            id: "aurora",
            name: L10n.catalogAuroraName,
            tagline: L10n.catalogAuroraTagline,
            description: L10n.catalogAuroraDescription,
            pattern: .wave,
            palette: colors(0x00E5A0, 0x00B8D9, 0x7C4DFF, 0x1DE9B6, 0xB388FF),
            minBrightness: 0.35,
            maxBrightness: 0.9,
            stepMs: 300,
            cycleMs: 36_000,
            spread: 0.6,
            swellMs: 14_000
        ),
        ShowConfig(
            id: "sunset",
            name: L10n.catalogSunsetName,
            tagline: L10n.catalogSunsetTagline,
            description: L10n.catalogSunsetDescription,
            pattern: .wave,
            palette: colors(0xFFB347, 0xFF7043, 0xE91E63, 0x8E24AA, 0xFF8A65),
            minBrightness: 0.6,
            maxBrightness: 0.85,
            stepMs: 400,
            cycleMs: 80_000,
            spread: 0.25,
            swellMs: 30_000
        ),
        ShowConfig(
            id: "ocean",
            name: L10n.catalogOceanName,
            tagline: L10n.catalogOceanTagline,
            description: L10n.catalogOceanDescription,
            pattern: .wave,
            palette: colors(0x0D47A1, 0x0288D1, 0x00BCD4, 0x26C6DA, 0x1565C0),
            minBrightness: 0.2,
            maxBrightness: 0.9,
            stepMs: 300,
            cycleMs: 28_000,
            spread: 0.8,
            swellMs: 9_000
        ),
        ShowConfig(
            id: "rainbow",
            name: L10n.catalogRainbowName,
            tagline: L10n.catalogRainbowTagline,
            description: L10n.catalogRainbowDescription,
            pattern: .wave,
            palette: colors(0xFF0000, 0xFF8000, 0xFFE600, 0x00D94A, 0x00C8FF, 0x2B50FF, 0x9B30FF, 0xFF2DAA),
            minBrightness: 0.85,
            maxBrightness: 0.85,
            stepMs: 250,
            cycleMs: 18_000,
            spread: 1.0,
            swellMs: 10_000
        ),
        ShowConfig(
            id: "campfire",
            name: L10n.catalogCampfireName,
            tagline: L10n.catalogCampfireTagline,
            description: L10n.catalogCampfireDescription,
            pattern: .flicker,
            palette: colors(0xFF6A00, 0xFF8C1A, 0xFFB347, 0xE64A19),
            minBrightness: 0.3,
            maxBrightness: 0.95,
            stepMs: 160
        ),
        ShowConfig(
            id: "thunder",
            name: L10n.catalogThunderName,
            tagline: L10n.catalogThunderTagline,
            description: L10n.catalogThunderDescription,
            pattern: .lightning,
            palette: colors(0xDDE8FF, 0xFFFFFF, 0xC9D6FF),
            base: RGB(hex: 0x23305E),
            baseBrightness: 0.12,
            maxBrightness: 1.0,
            intense: true
        ),
        ShowConfig(
            id: "running-dot",
            name: L10n.catalogRunningDotName,
            tagline: L10n.catalogRunningDotTagline,
            description: L10n.catalogRunningDotDescription,
            pattern: .chase,
            palette: colors(0xFFFFFF, 0xFFE082, 0x80DEEA, 0xF48FB1),
            base: RGB(hex: 0x1A237E),
            baseBrightness: 0.06,
            maxBrightness: 1.0,
            stepMs: 340
        ),
        ShowConfig(
            id: "disco",
            name: L10n.catalogDiscoName,
            tagline: L10n.catalogDiscoTagline,
            description: L10n.catalogDiscoDescription,
            pattern: .beat,
            palette: colors(0xFF1744, 0x2979FF, 0x00E676, 0xFFEA00, 0xD500F9, 0x00E5FF),
            minBrightness: 0.5,
            maxBrightness: 1.0,
            stepMs: 500,
            intense: true
        ),
        ShowConfig(
            id: "starlight",
            name: L10n.catalogStarlightName,
            tagline: L10n.catalogStarlightTagline,
            description: L10n.catalogStarlightDescription,
            pattern: .sparkle,
            palette: colors(0xFFFFFF, 0xFFF3D6, 0xCFE3FF),
            base: RGB(hex: 0x101B4D),
            baseBrightness: 0.08,
            minBrightness: 0.6,
            maxBrightness: 1.0,
            stepMs: 1_100,
            attackMs: 120,
            decayMs: 1_800
        ),
        ShowConfig(
            id: "fireworks",
            name: L10n.catalogFireworksName,
            tagline: L10n.catalogFireworksTagline,
            description: L10n.catalogFireworksDescription,
            pattern: .sparkle,
            palette: colors(0xFF1744, 0xFFEA00, 0x00E676, 0x2979FF, 0xD500F9, 0xFF9100),
            base: RGB(hex: 0x0B0B2A),
            baseBrightness: 0.04,
            minBrightness: 0.8,
            maxBrightness: 1.0,
            stepMs: 500,
            attackMs: 60,
            decayMs: 900,
            burst: true,
            intense: true
        ),
        ShowConfig(
            id: "lava",
            name: L10n.catalogLavaName,
            tagline: L10n.catalogLavaTagline,
            description: L10n.catalogLavaDescription,
            pattern: .lava,
            palette: colors(0xFF3D00, 0xFF6D00, 0xD500F9, 0xAA00FF, 0xFF1744),
            minBrightness: 0.4,
            maxBrightness: 0.9,
            stepMs: 900
        ),
        ShowConfig(
            id: "zen",
            name: L10n.catalogZenName,
            tagline: L10n.catalogZenTagline,
            description: L10n.catalogZenDescription,
            pattern: .breathe,
            palette: colors(0xFFD9A0, 0xFFC4B0, 0xE0C3FC, 0xBDE0FE),
            minBrightness: 0.15,
            maxBrightness: 0.8,
            stepMs: 4_000
        ),
        ShowConfig(
            id: "yoga",
            name: L10n.catalogYogaName,
            tagline: L10n.catalogYogaTagline,
            description: L10n.catalogYogaDescription,
            pattern: .wave,
            palette: colors(0x8BC6A2, 0xFFC8A2, 0xC3B1E1, 0x7FD1C7, 0xF7B5C4),
            minBrightness: 0.4,
            maxBrightness: 0.75,
            stepMs: 500,
            cycleMs: 60_000,
            spread: 0.35,
            swellMs: 20_000
        ),
        ShowConfig(
            id: "meditation",
            name: L10n.catalogMeditationName,
            tagline: L10n.catalogMeditationTagline,
            description: L10n.catalogMeditationDescription,
            pattern: .lava,
            palette: colors(0x3D2C8D, 0x5B3FA8, 0x7E57C2, 0x2C3E91, 0x9C6ADE),
            minBrightness: 0.12,
            maxBrightness: 0.4,
            stepMs: 2_400
        ),
        ShowConfig(
            id: "rock",
            name: L10n.catalogRockName,
            tagline: L10n.catalogRockTagline,
            description: L10n.catalogRockDescription,
            pattern: .beat,
            palette: colors(0xFF1A1A, 0xFFFFFF, 0x2962FF, 0xFF8F00),
            minBrightness: 0.35,
            maxBrightness: 1.0,
            stepMs: 430,
            intense: true
        ),
        ShowConfig(
            id: "gratitude",
            name: L10n.catalogGratitudeName,
            tagline: L10n.catalogGratitudeTagline,
            description: L10n.catalogGratitudeDescription,
            pattern: .sparkle,
            palette: colors(0xFFD9A0, 0xFF9E80, 0xFF80AB, 0xFFE082),
            base: RGB(hex: 0xFFB45A),
            baseBrightness: 0.35,
            minBrightness: 0.6,
            maxBrightness: 0.9,
            stepMs: 2_400,
            attackMs: 1_200,
            decayMs: 3_200
        ),
        ShowConfig(
            id: "sound",
            name: L10n.catalogSoundName,
            tagline: L10n.catalogSoundTagline,
            description: L10n.catalogSoundDescription,
            pattern: .sound,
            palette: colors(0xFF2D55, 0xFFB300, 0x00E676, 0x00B8FF, 0x7C4DFF, 0xFF4FD8),
            baseBrightness: 0.08,
            minBrightness: 0.25,
            maxBrightness: 1.0,
            // One light per step, as fast as a bridge takes commands.
            stepMs: 125,
            // A clap or a drum makes the lights jump, so the show carries the same notice as the flashing ones.
            intense: true
        ),
    ]

    static func show(id: String) -> ShowConfig? {
        all.first { $0.id == id }
    }

    /// What the bridge is given for each built-in show when it carries the show on: the show's colours,
    /// each as hue (0…360), saturation and brightness, and a pace from 0.05 to 1 (spec/on-the-bridge.md,
    /// section 3). These are the values of spec/bridge-shows.json, and a test holds the two together.
    /// The show that follows sound has none: it needs the microphone, so nothing but the app can play it.
    static let onTheBridge: [String: BridgeShow] = [
        "aurora": bridge(0.25, [161.9, 1.0, 0.76], [189.1, 1.0, 0.72], [255.8, 0.698, 0.85], [165.0, 0.876, 0.78], [261.7, 0.467, 0.85]),
        "sunset": bridge(0.2, [35.2, 0.722, 0.9], [14.4, 0.737, 0.9], [339.6, 0.871, 0.82], [287.5, 0.788, 0.6], [14.4, 0.604, 0.9]),
        "ocean": bridge(0.3, [216.5, 0.919, 0.54], [201.2, 0.99, 0.7], [186.8, 1.0, 0.71], [186.7, 0.826, 0.73], [211.9, 0.891, 0.64]),
        "rainbow": bridge(0.45, [0.0, 1.0, 1.0], [30.1, 1.0, 1.0], [54.1, 1.0, 1.0], [140.5, 1.0, 0.85], [192.9, 1.0, 1.0], [229.5, 0.831, 1.0], [271.0, 0.812, 1.0], [324.3, 0.824, 1.0]),
        "campfire": bridge(0.7, [24.9, 1.0, 0.85], [29.9, 0.898, 0.7], [35.2, 0.722, 0.55], [14.3, 0.891, 0.9]),
        "thunder": bridge(0.35, [234.6, 0.794, 0.3], [232.7, 0.728, 0.38], [231.9, 0.698, 0.45], [211.9, 0.891, 0.35], [220.6, 0.133, 0.6]),
        "running-dot": bridge(0.6, [0.0, 0.0, 0.7], [45.1, 0.49, 0.7], [186.8, 0.453, 0.64], [339.8, 0.414, 0.67]),
        "disco": bridge(1.0, [348.4, 0.91, 1.0], [217.6, 0.839, 1.0], [150.8, 1.0, 0.9], [55.1, 1.0, 1.0], [291.3, 1.0, 0.98], [186.1, 1.0, 1.0]),
        "starlight": bridge(0.4, [0.0, 0.0, 0.35], [42.4, 0.161, 0.5], [215.0, 0.188, 0.25]),
        "fireworks": bridge(0.85, [348.4, 0.91, 0.9], [55.1, 1.0, 0.9], [150.8, 1.0, 0.81], [217.6, 0.839, 0.9], [291.3, 1.0, 0.88], [34.1, 1.0, 0.9]),
        "lava": bridge(0.15, [14.4, 1.0, 0.85], [25.6, 1.0, 0.85], [291.3, 1.0, 0.83], [280.0, 1.0, 0.85], [348.4, 0.91, 0.85]),
        "zen": bridge(0.1, [36.0, 0.373, 0.6], [15.2, 0.31, 0.6], [270.5, 0.226, 0.59], [207.7, 0.256, 0.6]),
        "yoga": bridge(0.12, [143.4, 0.298, 0.54], [24.5, 0.365, 0.7], [262.5, 0.213, 0.62], [172.7, 0.392, 0.57], [346.4, 0.267, 0.68]),
        "meditation": bridge(0.08, [250.5, 0.688, 0.25], [256.0, 0.625, 0.3], [261.9, 0.552, 0.34], [229.3, 0.697, 0.26], [265.9, 0.523, 0.39]),
        "rock": bridge(0.9, [0.0, 0.898, 1.0], [0.0, 0.0, 1.0], [224.0, 0.839, 1.0], [33.6, 1.0, 1.0]),
        "gratitude": bridge(0.15, [36.0, 0.373, 0.75], [14.2, 0.498, 0.75], [339.7, 0.498, 0.75], [45.1, 0.49, 0.75]),
    ]

    private static func bridge(_ speed: Double, _ colours: [Double]...) -> BridgeShow {
        BridgeShow(colours: colours.map { BridgeColour(hue: $0[0], saturation: $0[1], brightness: $0[2]) }, speed: speed)
    }

    private static func colors(_ values: UInt32...) -> [RGB] {
        values.map { RGB(hex: $0) }
    }
}
