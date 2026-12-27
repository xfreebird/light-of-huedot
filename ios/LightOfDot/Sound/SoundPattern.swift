import Foundation

/// Live Sound: the note that is heard sets the colour and the loudness sets the brightness. One dot is
/// retargeted per step, in turn, which is as fast as a bridge takes commands, so a sound sweeps across the
/// lights instead of landing on all of them late.
struct SoundPattern: ShowPattern {
    /// Sound with no clear note, such as a clap, keeps the last colour but washes it out this far.
    static let tonelessSaturation = 0.3
    /// In silence the last colour stays, softened, at the show's base brightness.
    static let silentSaturation = 0.6
    /// A dot gets brighter fast, so a beat is seen as one, and dims slowly, so it does not flicker.
    static let riseMs = 120.0
    static let fallMs = 350.0
    static let settleMs = 600.0
    /// A light gets a new target at most this often, so one or two lights on their own still change less
    /// than three times a second, however fast the sound is.
    static let revisitMs = 350.0
    /// Loudness is felt in ratios; this lifts quiet sounds so talking is already clearly visible.
    static let loudnessCurve = 0.6

    /// The hue of the last note heard. It stays while there is no note to replace it.
    private var lastHue = 0.0
    /// The brightness each dot was last sent, to tell rising from falling.
    private var shown: [Double] = []

    mutating func next(_ context: inout PatternContext) -> ShowFrame {
        let config = context.config
        if context.step == 0 {
            return ShowFrame(all: DotCommand(config.opening, config.baseBrightness, transitionMs: Self.settleMs), holdMs: 700)
        }
        if shown.count != context.count {
            shown = Array(repeating: 0, count: context.count)
        }
        let index = (context.step - 1) % context.count
        let reading = context.sound

        let command: DotCommand
        if reading.level <= 0 {
            let color = RGB(hue: lastHue, saturation: Self.silentSaturation, value: 1)
            command = DotCommand(color, config.baseBrightness, transitionMs: Self.settleMs)
        } else {
            var saturation = Self.tonelessSaturation
            if let pitchHz = reading.pitchHz {
                lastHue = SoundNote.hue(forPitchHz: pitchHz)
                saturation = 0.55 + 0.45 * reading.clarity
            }
            let color = RGB(hue: lastHue, saturation: saturation, value: 1)
            let span = config.maxBrightness - config.minBrightness
            let brightness = config.minBrightness + span * pow(reading.level, Self.loudnessCurve)
            command = DotCommand(color, brightness, transitionMs: brightness > shown[index] ? Self.riseMs : Self.fallMs)
        }
        shown[index] = command.state.brightness
        return ShowFrame(dots: [index: command], holdMs: config.stepMs, minHoldMs: Self.revisitMs / Double(context.count))
    }
}
