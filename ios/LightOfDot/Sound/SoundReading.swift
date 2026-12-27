import Foundation

/// What the microphone heard in one short window of sound. Keep the numbers in step with the Android app.
struct SoundReading: Equatable, Sendable {
    /// How loud, 0...1, next to the loudest the room has been lately. Zero is silence.
    var level: Double
    /// The note that stands out, in hertz; nil when there is no clear tone, as with noise or a clap.
    var pitchHz: Double?
    /// How pure that tone is, 0...1. Singing and whistling come close to 1.
    var clarity: Double

    static let silent = SoundReading(level: 0, pitchHz: nil, clarity: 0)

    /// A made-up tune for the places that must not use the microphone, such as a show's preview: the note
    /// glides up and down one octave every eight seconds while the loudness swells on a shorter beat.
    static func demo(elapsedMs: Double) -> SoundReading {
        let seconds = elapsedMs / 1_000
        return SoundReading(
            level: 0.6 + 0.4 * sin(2 * Double.pi * seconds / 1.7),
            pitchHz: 220 * pow(2, 0.5 + 0.5 * sin(2 * Double.pi * seconds / 8)),
            clarity: 0.9
        )
    }
}

/// How a note becomes a colour, and what it is called.
enum SoundNote {
    /// The pitch that is red. Each octave above it goes once round the colour wheel, so a note keeps its
    /// colour whether a low or a high voice sings it.
    static let redPitchHz = 110.0

    private static let names = ["C", "C♯", "D", "D♯", "E", "F", "F♯", "G", "G♯", "A", "A♯", "B"]

    /// The hue for a pitch, 0...1: 110, 220 and 440 Hz are red (0), middle C is a quarter of the way round.
    static func hue(forPitchHz pitchHz: Double) -> Double {
        guard pitchHz > 0, pitchHz.isFinite else { return 0 }
        let octaves = log2(pitchHz / redPitchHz)
        return octaves - floor(octaves)
    }

    /// The nearest note of the piano with its octave, such as "A3" for 220 Hz; nil for a pitch that is not one.
    static func name(forPitchHz pitchHz: Double) -> String? {
        guard pitchHz > 0, pitchHz.isFinite else { return nil }
        let key = (69 + 12 * log2(pitchHz / 440)).rounded()
        guard (0...127).contains(key) else { return nil }
        let number = Int(key)
        return "\(names[number % 12])\(number / 12 - 1)"
    }
}
