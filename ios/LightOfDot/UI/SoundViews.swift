import SwiftUI

/// What the Live Sound show hears right now: the note, when there is one, and how loud it is. It is drawn
/// from the reading the show's last frame was made from, so it costs no listening of its own.
struct SoundMeter: View {
    let reading: SoundReading
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let barWidth: CGFloat = 120
    private static let barHeight: CGFloat = 6

    private var note: String? {
        reading.pitchHz.flatMap(SoundNote.name(forPitchHz:))
    }

    private var level: Double {
        min(max(reading.level, 0), 1)
    }

    /// The bar takes the colour the note gives the lights.
    private var color: Color {
        guard let pitchHz = reading.pitchHz else { return Theme.onStageSecondary }
        return Color(RGB(hue: SoundNote.hue(forPitchHz: pitchHz), saturation: 0.8, value: 1))
    }

    private var spoken: String {
        guard level > 0 else { return L10n.soundSilence }
        return L10n.soundReadingSpoken(note: note ?? L10n.soundNoClearNote, percent: Int((level * 100).rounded()))
    }

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: level > 0 ? "mic.fill" : "mic")
                .foregroundStyle(Theme.onStageSecondary)
            Text(note ?? "–")
                .font(.footnote.weight(.semibold).monospacedDigit())
                .foregroundStyle(Theme.onStage)
                .frame(minWidth: 34, alignment: .leading)
            Capsule()
                .fill(Theme.stageControl)
                .frame(width: Self.barWidth, height: Self.barHeight)
                .overlay(alignment: .leading) {
                    Capsule()
                        .fill(color)
                        .frame(width: Self.barWidth * level, height: Self.barHeight)
                }
        }
        .animation(reduceMotion ? nil : .linear(duration: 0.12), value: reading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L10n.soundMicrophone)
        .accessibilityValue(spoken)
        .accessibilityAddTraits(.updatesFrequently)
    }
}

/// Shown on the Live Sound screen after the microphone was refused: why the show did not start, and the
/// way to the switch that allows it. An app can ask only once; after a no, Settings is the only way.
struct MicrophoneNotice: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(
                Platform.playsInBackground ? L10n.soundMicrophoneNeededMac : L10n.soundMicrophoneNeeded,
                systemImage: "mic.slash.fill"
            )
            .font(.subheadline)
            .foregroundStyle(Theme.text)
            Button(L10n.showMicrophoneOpenSettings) {
                Platform.openMicrophoneSettings()
            }
            .wordsOnly()
            .font(.subheadline.weight(.semibold))
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.warning.opacity(0.16), in: RoundedRectangle(cornerRadius: Theme.cornerRadius))
        .overlay(RoundedRectangle(cornerRadius: Theme.cornerRadius).stroke(Theme.warning.opacity(0.5), lineWidth: 1))
    }
}
