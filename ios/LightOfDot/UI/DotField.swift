import SwiftUI

/// One glowing dot per light, animating the same way the lamp fades.
struct DotField: View {
    let dots: [DotVisual]
    /// Above 1 the dots may grow past their usual size, for stages with room to spare.
    var scale: CGFloat = 1

    var body: some View {
        let columns = Self.columns(for: dots.count)
        LazyVGrid(
            columns: Array(repeating: GridItem(.flexible(), spacing: Self.spacing(for: dots.count)), count: columns),
            spacing: Self.spacing(for: dots.count)
        ) {
            ForEach(dots) { dot in
                GlowDot(visual: dot)
            }
        }
        .frame(maxWidth: CGFloat(columns) * Self.maxDotSize(for: dots.count) * scale)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L10n.showPreviewOf(L10n.countLights(dots.count)))
    }

    static func columns(for count: Int) -> Int {
        switch count {
        case ...1: return 1
        case 2...4: return count
        case 5...8: return 4
        case 9...15: return 5
        case 16...24: return 6
        default: return 8
        }
    }

    static func spacing(for count: Int) -> CGFloat {
        count > 15 ? 12 : 18
    }

    static func maxDotSize(for count: Int) -> CGFloat {
        switch count {
        case ...4: return 96
        case 5...8: return 84
        case 9...15: return 70
        default: return 56
        }
    }
}

struct GlowDot: View {
    let visual: DotVisual

    var body: some View {
        let level = visual.state.brightness
        let color = Color(visual.state.color)
        Circle()
            .fill(color.opacity(level <= 0.001 ? 0.08 : 0.25 + 0.75 * pow(level, 0.6)))
            .overlay(Circle().stroke(Theme.onStage.opacity(0.14), lineWidth: 1))
            .shadow(color: color.opacity(0.85 * level), radius: 4 + 20 * level)
            .aspectRatio(1, contentMode: .fit)
            .animation(.easeInOut(duration: visual.transitionMs / 1_000), value: visual.revision)
    }
}

/// The still artwork on a show card: the first palette colours as a row of dots.
struct PaletteDots: View {
    let config: ShowConfig
    var size: CGFloat = 18

    var body: some View {
        HStack(spacing: size * 0.45) {
            ForEach(Array(config.palette.prefix(5).enumerated()), id: \.offset) { _, rgb in
                Circle()
                    .fill(Color(rgb))
                    .frame(width: size, height: size)
                    .shadow(color: Color(rgb).opacity(0.8), radius: size * 0.45)
            }
        }
        .accessibilityHidden(true)
    }
}
