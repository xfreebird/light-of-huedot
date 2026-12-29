import SwiftUI

/// The watch app's screens: the list of shows, and the show that plays.
struct WatchRootView: View {
    @Environment(WatchRemote.self) private var remote
    @Environment(\.scenePhase) private var scenePhase
    /// The screens that are open over the list. A plain value kept by this view: the stack compares it and
    /// writes it back only when it changed. An "is presented" switch made from the remote's own value went
    /// round in circles on a busy watch: on every update the stack asked for the screen again, the request
    /// changed what the stack observes, and the first frame never came.
    @State private var path: [WatchScreen] = []

    var body: some View {
        NavigationStack(path: $path) {
            WatchShowsView()
                .navigationDestination(for: WatchScreen.self) { _ in
                    WatchPlayerView()
                }
        }
        .alert(remote.notice ?? "", isPresented: Binding(
            get: { remote.notice != nil },
            set: { if !$0 { remote.notice = nil } }
        )) {
            Button(L10n.watchOk) {}
        }
        // The remote says when the screen of the show that plays opens and closes (a show was started, the
        // app was opened while one plays, the show ended), and going back on the watch tells the remote.
        // Each side is written only when it differs, so the two come to rest after one step.
        .onChange(of: remote.showsPlayer, initial: true) { _, shows in
            let wanted: [WatchScreen] = shows ? [.player] : []
            if path != wanted {
                path = wanted
            }
        }
        .onChange(of: path) { _, path in
            let isOpen = !path.isEmpty
            if remote.showsPlayer != isOpen {
                remote.showsPlayer = isOpen
            }
        }
        // Once the first frame is up, and then every time the wrist comes up again.
        .task {
            remote.wake()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                remote.wake()
            }
        }
    }
}

/// What can be open over the list of shows.
enum WatchScreen: Hashable {
    /// The show that plays.
    case player
}

/// The shows the iPhone app has. Before the iPhone has said anything there is nothing to list.
private struct WatchShowsView: View {
    @Environment(WatchRemote.self) private var remote

    var body: some View {
        Group {
            if let state = remote.state {
                list(state)
            } else if remote.isReachable {
                WatchStateView(symbol: "iphone", title: L10n.watchWaitingTitle, note: L10n.watchWaitingNote)
            } else {
                WatchStateView(symbol: "iphone.slash", title: L10n.watchNotReachable, note: L10n.watchWaitingNote)
            }
        }
        .navigationTitle(L10n.watchShowsTitle)
    }

    private func list(_ state: WatchState) -> some View {
        let canPlay = remote.isReachable && state.canPlay
        let own = state.shows.filter(\.isCustom)
        return List {
            if let problem = problem(state) {
                WatchProblemRow(symbol: problem.symbol, title: problem.title, note: problem.note)
                    .listRowBackground(Color.clear)
                    .accessibilityIdentifier("problem")
            }
            // What plays on the iPhone, a row for each place, the one started last on top.
            // With several Hue Bridges they stand bridge by bridge, each under its name.
            ForEach(Array(state.groups.enumerated()), id: \.offset) { _, group in
                if let bridge = group.bridge {
                    Section(bridge) {
                        playing(group.sessions, state: state)
                    }
                } else {
                    playing(group.sessions, state: state)
                }
            }
            if state.sessions.count > 1 {
                Button(role: .destructive) {
                    remote.stopAll()
                } label: {
                    Label(L10n.playingStopAll, systemImage: "stop.fill")
                }
                .accessibilityIdentifier("stop-all")
            }
            Section {
                ForEach(state.shows.filter { !$0.isCustom }) { show in
                    row(show, state: state)
                }
            }
            if !own.isEmpty {
                Section(L10n.homeYourShows) {
                    ForEach(own) { show in
                        row(show, state: state)
                    }
                }
            }
        }
        // A list that cannot be used looks like one.
        .foregroundStyle(canPlay ? .primary : .secondary)
    }

    private func playing(_ sessions: [WatchState.Playing], state: WatchState) -> some View {
        ForEach(sessions) { session in
            if let show = state.show(id: session.showID) {
                // The place that was started last is the first one there is.
                let index = Array(state.sessions.reversed()).firstIndex(of: session) ?? 0
                Button {
                    remote.open(session)
                } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(heading(session, among: state.sessions.count))
                            .font(.caption2)
                            .foregroundStyle(WatchColors.accent)
                            .lineLimit(1)
                        WatchShowLabel(show: show)
                    }
                }
                .accessibilityIdentifier(index == 0 ? "now-playing" : "now-playing-\(index)")
            }
        }
    }

    /// What stands over a playing show's name: that it plays, is held, or is carried on by the Hue
    /// Bridge, and with several places where.
    private func heading(_ session: WatchState.Playing, among count: Int) -> String {
        let held = session.isPaused ? L10n.commonPaused : session.isOnBridge ? L10n.commonOnTheBridge : nil
        guard count > 1, !session.place.isEmpty else { return held ?? L10n.watchNowPlaying }
        return held.map { L10n.commonTwoParts(first: session.place, second: $0) } ?? session.place
    }

    private func row(_ show: WatchState.Show, state: WatchState) -> some View {
        // The place where this show plays, if it plays: the one started last when there are several.
        let playing = state.sessions.last { $0.showID == show.id }
        return Button {
            if let playing {
                remote.open(playing)
            } else {
                remote.play(show)
            }
        } label: {
            HStack {
                WatchShowLabel(show: show)
                Spacer(minLength: 4)
                if remote.startingID == show.id {
                    ProgressView()
                        .frame(width: 20)
                } else if let playing {
                    Image(systemName: playing.isPaused ? "pause.fill" : "play.fill")
                        .font(.caption)
                        .foregroundStyle(WatchColors.accent)
                }
            }
        }
        .disabled(!(remote.isReachable && state.canPlay) && playing == nil)
        .accessibilityIdentifier("show-\(show.id)")
    }

    /// The one thing that stands in the way, most basic first.
    private func problem(_ state: WatchState) -> (symbol: String, title: String, note: String)? {
        if !remote.isReachable {
            return ("iphone.slash", L10n.watchNotReachable, L10n.watchNotReachableNote)
        }
        if !state.isOnScreen, !state.startsOffScreen {
            return ("iphone", L10n.watchOpenOnIphone, L10n.watchOpenOnIphoneNote)
        }
        if state.link == .noBridge {
            return ("lightbulb.slash", L10n.watchNoBridge, L10n.watchNoBridgeNote)
        }
        return nil
    }
}

/// A show's name over its colours.
private struct WatchShowLabel: View {
    let show: WatchState.Show

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(show.name)
                .font(.headline)
                .lineLimit(2)
            WatchDots(colors: show.colors, size: 9)
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(show.name)
    }
}

/// A show's colours as a row of dots.
struct WatchDots: View {
    let colors: [Int]
    let size: CGFloat
    var glow = false

    var body: some View {
        HStack(spacing: size * 0.45) {
            ForEach(Array(colors.prefix(5).enumerated()), id: \.offset) { _, hex in
                Circle()
                    .fill(WatchColors.color(hex))
                    .frame(width: size, height: size)
                    .shadow(color: glow ? WatchColors.color(hex).opacity(0.8) : .clear, radius: size * 0.35)
            }
        }
        .accessibilityHidden(true)
    }
}

/// Fills the screen when there is nothing to list.
private struct WatchStateView: View {
    let symbol: String
    let title: String
    let note: String

    var body: some View {
        ScrollView {
            VStack(spacing: 8) {
                Image(systemName: symbol)
                    .font(.title2)
                    .foregroundStyle(WatchColors.accent)
                Text(title)
                    .font(.headline)
                    .multilineTextAlignment(.center)
                Text(note)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 4)
        }
    }
}

/// The first row of the list while shows cannot be started.
private struct WatchProblemRow: View {
    let symbol: String
    let title: String
    let note: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(title, systemImage: symbol)
                .font(.headline)
                .foregroundStyle(WatchColors.accent)
            Text(note)
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }
}

/// The show that plays in one place: stop it, turn its brightness on the crown, make it slower or faster.
/// With shows in several places it says under the name which place this is, and Stop ends this one only.
///
/// Everything is on one screen, because the crown sets the brightness and so cannot scroll. The screen is
/// the same on every watch and holds nothing that comes or goes with the room there is: a layout that
/// asks how much room it has, on a screen whose bar changes as it opens, went round in circles here.
private struct WatchPlayerView: View {
    @Environment(WatchRemote.self) private var remote
    /// Where the crown stands, in percent of brightness.
    @State private var crown = 100.0

    var body: some View {
        let state = remote.state
        let shown = remote.shown
        let show = shown.flatMap { state?.show(id: $0.showID) }
        let brightness = shown?.brightness ?? 100
        let speed = shown?.speed ?? 100
        let isPaused = shown?.isPaused == true
        let isOnBridge = !isPaused && shown?.isOnBridge == true
        VStack(spacing: 5) {
            WatchDots(colors: show?.colors ?? [], size: 12, glow: true)
                .frame(height: 16)
            Text(show?.name ?? "")
                .font(.headline)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .accessibilityIdentifier("playing-name")
            if let shown, (state?.sessions.count ?? 0) > 1, !shown.place.isEmpty {
                Text(shown.place)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .accessibilityIdentifier("playing-place")
            }
            Spacer(minLength: 0)
            HStack(spacing: 6) {
                Image(systemName: "sun.max.fill")
                    .font(.caption)
                    .foregroundStyle(WatchColors.accent)
                ProgressView(value: Double(brightness), total: 100)
                    .progressViewStyle(.linear)
                    .tint(WatchColors.accent)
                Text(L10n.commonPercent(brightness))
                    .font(.caption.monospacedDigit())
                    .frame(minWidth: 44, alignment: .trailing)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(L10n.commonBrightness)
            .accessibilityValue(L10n.commonPercent(brightness))
            .accessibilityHint(L10n.watchCrownHint)
            .accessibilityIdentifier("brightness")
            Spacer(minLength: 0)
            if isPaused {
                // Speed means nothing while the show is held; this says how to carry on instead.
                Text(L10n.watchPausedNote)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .lineLimit(3)
                    .minimumScaleFactor(0.8)
                    .frame(height: WatchPill.height)
                    .accessibilityIdentifier("paused-note")
            } else if isOnBridge {
                // The bridge drifts through the show's colours at the pace it was given; the speed is
                // the app's to change again when it plays.
                Text(L10n.carriedNote)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .lineLimit(3)
                    .minimumScaleFactor(0.8)
                    .frame(height: WatchPill.height)
                    .accessibilityIdentifier("carried-note")
            } else {
                HStack(spacing: 6) {
                    Button {
                        remote.changeSpeed(up: false)
                    } label: {
                        Image(systemName: "tortoise.fill")
                    }
                    .disabled(speed <= WatchWire.speedRange.lowerBound)
                    .accessibilityLabel(L10n.stepSlower)
                    .accessibilityIdentifier("slower")
                    Text(L10n.commonPercent(speed))
                        .font(.footnote.monospacedDigit())
                        .frame(minWidth: 50)
                        .accessibilityLabel(L10n.commonSpeed)
                        .accessibilityValue(L10n.commonPercent(speed))
                        .accessibilityIdentifier("speed")
                    Button {
                        remote.changeSpeed(up: true)
                    } label: {
                        Image(systemName: "hare.fill")
                    }
                    .disabled(speed >= WatchWire.speedRange.upperBound)
                    .accessibilityLabel(L10n.stepFaster)
                    .accessibilityIdentifier("faster")
                }
                .buttonStyle(WatchPill(color: WatchColors.accent))
            }
            Button {
                remote.stop()
            } label: {
                Label(L10n.commonStop, systemImage: "stop.fill")
            }
            .buttonStyle(WatchPill(color: .red))
            .accessibilityIdentifier("stop")
        }
        .padding(.horizontal, 6)
        .padding(.bottom, 2)
        // On a larger watch the room left over goes between the parts.
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .focusable()
        .digitalCrownRotation(
            $crown,
            from: Double(WatchWire.brightnessRange.lowerBound),
            through: Double(WatchWire.brightnessRange.upperBound),
            by: 5,
            sensitivity: .low,
            isContinuous: false,
            isHapticFeedbackEnabled: true
        )
        .navigationTitle(isPaused ? L10n.commonPaused : isOnBridge ? L10n.commonOnTheBridge : L10n.commonPlaying)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            crown = Double(brightness)
        }
        .onChange(of: crown) { _, value in
            remote.setBrightness(Int(value.rounded()))
        }
        .onChange(of: brightness) { _, value in
            // Brightness changed on the iPhone: the crown carries on from there.
            if abs(Double(value) - crown) >= 1 {
                crown = Double(value)
            }
        }
    }
}

/// A button of one fixed height, lower than the system's, so that the player fits the smallest watch.
private struct WatchPill: ButtonStyle {
    static let height = 36.0
    let color: Color

    func makeBody(configuration: Configuration) -> some View {
        Face(configuration: configuration, color: color)
    }

    private struct Face: View {
        let configuration: Configuration
        let color: Color
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            configuration.label
                .font(.body.weight(.semibold))
                .foregroundStyle(color)
                .frame(maxWidth: .infinity)
                .frame(height: WatchPill.height)
                .background(color.opacity(configuration.isPressed ? 0.34 : 0.2), in: Capsule())
                .opacity(isEnabled ? 1 : 0.4)
        }
    }
}
