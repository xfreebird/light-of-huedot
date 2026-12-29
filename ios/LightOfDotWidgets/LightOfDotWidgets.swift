import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

@main
struct LightOfDotWidgets: WidgetBundle {
    var body: some Widget {
        OneShowWidget()
        ShowsWidget()
        ShowLiveActivity()
    }
}

/// The shows that are playing, on the Lock Screen and in the Dynamic Island. When the app is not in front
/// the Hue Bridge carries a show on, unless a sound that is heard keeps the app playing; a show the bridge
/// cannot carry pauses. So what this says is what plays where, that the bridge has it ("On the bridge"),
/// or "paused, open the app to carry on", with buttons that stop a show and put the lights back without
/// opening the app.
///
/// With one place it shows that place. With several, the Lock Screen lists them, each with its own Stop
/// button, and the Dynamic Island, which has room for one, shows the place started last with the number
/// of the others and one button that stops all (spec/rooms.md, section 4).
struct ShowLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: ShowActivityAttributes.self) { context in
            LockScreenShowView(state: context.state)
                .activityBackgroundTint(ShowActivityStyle.background.opacity(0.9))
                .activitySystemActionForegroundColor(.white)
                .widgetURL(ShowActivityStyle.link(to: context.state.latest))
        } dynamicIsland: { context in
            let state = context.state
            let colors = state.latest?.colors ?? []
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    ColorDots(colors: colors, size: 18)
                        .padding(.leading, 4)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    if let latest = state.latest {
                        ShowClock(place: latest)
                            .padding(.trailing, 4)
                    }
                }
                DynamicIslandExpandedRegion(.center) {
                    Text(state.latest?.showName ?? "")
                        .font(.headline)
                        .lineLimit(1)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    HStack {
                        Text(state.statusLine)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                        Spacer(minLength: 8)
                        StopButton(all: state.placeCount > 1)
                    }
                }
            } compactLeading: {
                ColorDots(colors: Array(colors.prefix(3)), size: 10)
            } compactTrailing: {
                if state.placeCount > 1 {
                    // No room for a list: how many places play.
                    Text(verbatim: "\(state.placeCount)")
                        .font(.caption.weight(.bold).monospacedDigit())
                        .foregroundStyle(ShowActivityStyle.color(colors.first))
                        .accessibilityLabel(L10n.playingInPlaces(state.placeCount))
                } else {
                    Image(systemName: state.isPaused ? "pause.fill" : "play.fill")
                        .foregroundStyle(ShowActivityStyle.color(colors.first))
                        .accessibilityLabel(state.stateWord)
                }
            } minimal: {
                Circle()
                    .fill(ShowActivityStyle.color(colors.first))
                    .padding(3)
                    .accessibilityLabel(state.latest?.showName ?? "")
            }
            .keylineTint(ShowActivityStyle.color(colors.first))
            .widgetURL(ShowActivityStyle.link(to: state.latest))
        }
    }
}

private struct LockScreenShowView: View {
    let state: ShowActivityAttributes.ContentState

    var body: some View {
        if state.placeCount > 1 {
            places
        } else if let only = state.latest {
            single(only)
        }
    }

    /// One place, in two lines beside the button. The colours stand before the name and the clock after the
    /// place: as columns of their own they left the name about 50 points on a phone 375 points wide.
    private func single(_ place: ShowActivityAttributes.ContentState.Place) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    ColorDots(colors: place.colors, size: 16)
                    Text(place.showName)
                        .font(.headline)
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                // Where the line and the clock do not fit side by side, the line says more than the clock.
                ViewThatFits(in: .horizontal) {
                    if !place.isPaused {
                        HStack(spacing: 8) {
                            Text(state.statusLine)
                                .font(.subheadline)
                                .lineLimit(1)
                            ShowClock(place: place, alignment: .leading)
                                .frame(width: 60, alignment: .leading)
                        }
                    }
                    Text(state.statusLine)
                        .font(.subheadline)
                        .lineLimit(2)
                }
                .foregroundStyle(.white.opacity(0.7))
            }
            Spacer(minLength: 0)
            StopButton(all: false)
        }
        .padding(16)
    }

    /// Several places: what plays where, each row with a button that stops that place, under a line that
    /// says how many there are and stops them all.
    private var places: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(state.headline)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .lineLimit(2)
                Spacer(minLength: 8)
                StopButton(all: true)
            }
            ForEach(state.places) { place in
                HStack(spacing: 8) {
                    Link(destination: ShowActivityStyle.link(to: place) ?? ShowActivityStyle.fallbackLink) {
                        HStack(spacing: 8) {
                            ColorDots(colors: Array(place.colors.prefix(3)), size: 14)
                            Text(place.showName)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.white)
                                .lineLimit(1)
                                .layoutPriority(1)
                            Text(place.place)
                                .font(.subheadline)
                                .foregroundStyle(.white.opacity(0.7))
                                .lineLimit(1)
                            if place.isPaused, !state.isPaused {
                                Image(systemName: "pause.fill")
                                    .font(.caption)
                                    .foregroundStyle(.white.opacity(0.7))
                                    .accessibilityLabel(L10n.commonPaused)
                            }
                        }
                    }
                    Spacer(minLength: 4)
                    Button(intent: StopShowActivityIntent(placeID: place.id)) {
                        Image(systemName: "stop.fill")
                            .font(.caption)
                    }
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.circle)
                    .tint(.white)
                    .accessibilityLabel(L10n.playingStopIn(name: place.showName, place: place.place))
                }
            }
            if state.placeCount > state.places.count {
                Text(L10n.playingMore(state.placeCount - state.places.count))
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.7))
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }
}

/// How long the show has been playing, also while the Hue Bridge carries it on. Nothing while it is
/// paused, because the time would not be true.
private struct ShowClock: View {
    let place: ShowActivityAttributes.ContentState.Place
    var alignment: TextAlignment = .trailing

    var body: some View {
        if place.isPaused {
            Image(systemName: "pause.fill")
                .foregroundStyle(.secondary)
                .accessibilityLabel(L10n.commonPaused)
        } else {
            Text(place.startedAt, style: .timer)
                .font(.subheadline.monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .multilineTextAlignment(alignment)
                // A running clock takes all the width it is offered.
                .frame(maxWidth: 60)
        }
    }
}

/// Stops every show. `all` only changes what the button says: "Stop" for one place, "Stop all" for several.
private struct StopButton: View {
    let all: Bool

    var body: some View {
        Button(intent: StopShowActivityIntent(placeID: nil)) {
            Label(all ? L10n.playingStopAll : L10n.commonStop, systemImage: "stop.fill")
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
        }
        // The text beside the button gives way, never the button: squeezed, it wrote its word downwards.
        .fixedSize()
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
    /// Opens the app, for a row whose own link could not be made.
    static let fallbackLink = ShowLinkOut.app

    static func color(_ hex: Int?) -> Color {
        guard let hex else { return accent }
        return Color(
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255
        )
    }

    /// Opens the show's screen in the app, with the place it plays in as the current one.
    static func link(to place: ShowActivityAttributes.ContentState.Place?) -> URL? {
        place.map { ShowLinkOut.show($0.showID, placeID: $0.id) }
    }
}
