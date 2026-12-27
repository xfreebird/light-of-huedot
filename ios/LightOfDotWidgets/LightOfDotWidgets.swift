import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

@main
struct LightOfDotWidgets: WidgetBundle {
    var body: some Widget {
        ShowLiveActivity()
    }
}

/// The show that is playing, on the Lock Screen and in the Dynamic Island. A show is sent from the app
/// and pauses when the app is not in front, so what this mostly says is "paused, tap to carry on", with
/// a button that stops the show and puts the lights back without opening the app.
struct ShowLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: ShowActivityAttributes.self) { context in
            LockScreenShowView(state: context.state)
                .activityBackgroundTint(ShowActivityStyle.background.opacity(0.9))
                .activitySystemActionForegroundColor(.white)
                .widgetURL(ShowActivityStyle.link(to: context.state.showID))
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    ColorDots(colors: context.state.colors, size: 18)
                        .padding(.leading, 4)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    ShowClock(state: context.state)
                        .padding(.trailing, 4)
                }
                DynamicIslandExpandedRegion(.center) {
                    Text(context.state.showName)
                        .font(.headline)
                        .lineLimit(1)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    HStack {
                        Text(ShowActivityStyle.statusLine(for: context.state))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                        Spacer(minLength: 8)
                        StopButton()
                    }
                }
            } compactLeading: {
                ColorDots(colors: Array(context.state.colors.prefix(3)), size: 10)
            } compactTrailing: {
                Image(systemName: context.state.isPaused ? "pause.fill" : "play.fill")
                    .foregroundStyle(ShowActivityStyle.color(context.state.colors.first))
                    .accessibilityLabel(context.state.isPaused ? L10n.commonPaused : L10n.commonPlaying)
            } minimal: {
                Circle()
                    .fill(ShowActivityStyle.color(context.state.colors.first))
                    .padding(3)
                    .accessibilityLabel(context.state.showName)
            }
            .keylineTint(ShowActivityStyle.color(context.state.colors.first))
            .widgetURL(ShowActivityStyle.link(to: context.state.showID))
        }
    }
}

private struct LockScreenShowView: View {
    let state: ShowActivityAttributes.ContentState

    var body: some View {
        HStack(spacing: 12) {
            ColorDots(colors: state.colors, size: 22)
            VStack(alignment: .leading, spacing: 2) {
                Text(state.showName)
                    .font(.headline)
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Text(ShowActivityStyle.statusLine(for: state))
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.7))
                    .lineLimit(2)
            }
            Spacer(minLength: 8)
            if !state.isPaused {
                ShowClock(state: state)
                    .foregroundStyle(.white.opacity(0.7))
            }
            StopButton()
        }
        .padding(16)
    }
}

/// How long the show has been playing. Nothing while it is paused, because the time would not be true.
private struct ShowClock: View {
    let state: ShowActivityAttributes.ContentState

    var body: some View {
        if state.isPaused {
            Image(systemName: "pause.fill")
                .foregroundStyle(.secondary)
                .accessibilityLabel(L10n.commonPaused)
        } else {
            Text(state.startedAt, style: .timer)
                .font(.subheadline.monospacedDigit())
                .multilineTextAlignment(.trailing)
                .frame(maxWidth: 56)
        }
    }
}

private struct StopButton: View {
    var body: some View {
        Button(intent: StopShowActivityIntent()) {
            Label(L10n.commonStop, systemImage: "stop.fill")
                .font(.subheadline.weight(.semibold))
        }
        .buttonStyle(.borderedProminent)
        .buttonBorderShape(.capsule)
        .tint(ShowActivityStyle.accent)
        .foregroundStyle(.black)
    }
}

/// The show's colours as a row of overlapping dots.
private struct ColorDots: View {
    let colors: [Int]
    let size: CGFloat

    var body: some View {
        HStack(spacing: -size * 0.35) {
            ForEach(Array(colors.enumerated()), id: \.offset) { _, color in
                Circle()
                    .fill(ShowActivityStyle.color(color))
                    .frame(width: size, height: size)
                    .overlay(Circle().stroke(.black.opacity(0.35), lineWidth: 1))
            }
        }
        .accessibilityHidden(true)
    }
}

enum ShowActivityStyle {
    static let background = Color(red: 0.04, green: 0.05, blue: 0.09)
    /// The app's tint as it is on a dark page (0x8C9EFF): the Live Activity is dark in both appearances.
    static let accent = Color(red: 0x8C / 255.0, green: 0x9E / 255.0, blue: 1.0)

    static func color(_ hex: Int?) -> Color {
        guard let hex else { return accent }
        return Color(
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255
        )
    }

    static func statusLine(for state: ShowActivityAttributes.ContentState) -> String {
        if state.isPaused {
            return L10n.livePausedOpenApp
        }
        guard let place = state.place else {
            return L10n.livePlayingOnScreen
        }
        return L10n.commonTwoParts(first: place, second: L10n.countLights(state.lightCount))
    }

    /// Opens the show's screen in the app. Has to match `DeepLink` in the app.
    static func link(to showID: String) -> URL? {
        var parts = URLComponents()
        parts.scheme = "lightofhuedot"
        parts.host = "show"
        parts.path = "/" + showID
        return parts.url
    }
}
