// Live Activities are an iPhone and iPad feature; the Mac app has a menu bar item in their place.
#if os(iOS)
import ActivityKit
import UIKit

/// Keeps the Live Activity in step with the shows: one activity from the moment the first show starts
/// until the last one is stopped, updated when a show starts, changes, pauses, carries on or stops in any
/// place, and when the Hue Bridge takes a show because the app leaves the screen.
@MainActor
final class ShowActivityController {
    private var activity: Activity<ShowActivityAttributes>?
    /// The last piece of work sent to the system. Each new one waits for it, so updates arrive in order.
    private var pending: Task<Void, Never>?
    private var comingToFront: Task<Void, Never>?
    /// Nothing plays: the activity goes in a moment, unless a show starts before.
    private var leaving: Task<Void, Never>?

    /// Call once, when the app starts.
    static func connect(_ model: AppModel) -> ShowActivityController {
        let controller = ShowActivityController()
        model.onPlaybackChanged = { [weak controller] status in
            controller?.show(status)
        }
        StopShowActivityIntent.stop = { [weak model] placeID in
            _ = await model?.stopAndSettle(placeID: placeID)
        }
        controller.adoptLeftover()
        // What the bridge carried on while the app was not running is on the model as soon as it has
        // looked at what it remembered; an activity that is left with nothing playing is taken down.
        Task { @MainActor [weak model, weak controller] in
            guard let model else { return }
            model.beginBootstrap()
            controller?.show(model.playback)
        }
        // A show that was started before the app was in front could have no activity then. It gets one now.
        controller.comingToFront = Task { @MainActor [weak model, weak controller] in
            for await _ in NotificationCenter.default.notifications(named: UIApplication.didBecomeActiveNotification).map({ _ in () }) {
                guard let model, let controller else { return }
                if controller.activity.map({ !Self.isShown($0.activityState) }) ?? true, !model.playback.isEmpty {
                    controller.show(model.playback)
                }
            }
        }
        return controller
    }

    /// Shows everything that plays, or ends the activity when nothing does.
    func show(_ playback: [PlaybackStatus]) {
        leaving?.cancel()
        leaving = nil
        guard !playback.isEmpty else {
            endSoon()
            return
        }
        let state = Self.state(for: playback)
        let content = ActivityContent(state: state, staleDate: nil)
        // One that was swiped away, or that the system took down after its hours, cannot be brought back by
        // an update: the shows get a new one, as soon as the app is in front.
        if let activity, !Self.isShown(activity.activityState) {
            self.activity = nil
        }
        if let activity {
            enqueue { await activity.update(content) }
            return
        }
        // The system refuses a new activity unless the app is in front, and the person can switch Live
        // Activities off; the show plays the same either way.
        guard ActivityAuthorizationInfo().areActivitiesEnabled, !state.isPaused else { return }
        activity = try? Activity.request(attributes: ShowActivityAttributes(), content: content, pushType: nil)
    }

    /// A new activity that is asked for in the same moment as the one before it ends is active for the
    /// system and yet never drawn on the Lock Screen (seen on iOS 27.2). That is what happens when a show
    /// starts right after the app does, with the activity of its last run still there. So while the app is in
    /// front, where nobody sees the activity, it stays for a second, and a show that starts takes it on.
    private func endSoon() {
        guard activity != nil, UIApplication.shared.applicationState == .active else {
            end()
            return
        }
        leaving = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            self?.end()
        }
    }

    private func end() {
        guard let activity else { return }
        self.activity = nil
        enqueue { await activity.end(nil, dismissalPolicy: .immediate) }
    }

    /// An activity outlives the app when the system closes the app in the background. The Hue Bridge
    /// may well be carrying the show on that it tells of, so it is kept and brought up to date; were
    /// there several, the others are taken down.
    private func adoptLeftover() {
        let leftovers = Activity<ShowActivityAttributes>.activities.filter { Self.isShown($0.activityState) }
        activity = leftovers.first
        let others = Array(leftovers.dropFirst())
        guard !others.isEmpty else { return }
        enqueue {
            for activity in others {
                await activity.end(nil, dismissalPolicy: .immediate)
            }
        }
    }

    /// Whether the person still sees an activity in this state.
    nonisolated static func isShown(_ state: ActivityState) -> Bool {
        switch state {
        case .ended, .dismissed: false
        default: true
        }
    }

    /// Runs `work` after everything queued before it. The app is often on its way to the background when
    /// a show pauses, so the system is asked for the moment it takes to deliver the update.
    private func enqueue(_ work: @escaping @Sendable () async -> Void) {
        let previous = pending
        var background = UIBackgroundTaskIdentifier.invalid
        background = UIApplication.shared.beginBackgroundTask {
            UIApplication.shared.endBackgroundTask(background)
            background = .invalid
        }
        pending = Task { @MainActor in
            await previous?.value
            await work()
            if background != .invalid {
                UIApplication.shared.endBackgroundTask(background)
                background = .invalid
            }
        }
    }

    /// What the activity is told: the places in the order they were started, cut to the ones started
    /// last when there are more than it has rows for, and how many play in all.
    nonisolated static func state(for playback: [PlaybackStatus]) -> ShowActivityAttributes.ContentState {
        ShowActivityAttributes.ContentState(
            places: playback.suffix(ShowActivityAttributes.ContentState.maxPlaces).map { status in
                ShowActivityAttributes.ContentState.Place(
                    id: status.placeID,
                    showID: status.showID,
                    showName: status.showName,
                    colors: status.colors.map(hex),
                    place: status.place,
                    isOnScreenOnly: status.isOnScreenOnly,
                    lightCount: status.lightCount,
                    isPaused: status.isPaused,
                    isOnBridge: status.isOnBridge,
                    startedAt: status.startedAt
                )
            },
            placeCount: playback.count
        )
    }

    /// A colour as 0xRRGGBB.
    nonisolated static func hex(_ color: RGB) -> Int {
        func part(_ value: Double) -> Int { Int((min(max(value, 0), 1) * 255).rounded()) }
        return part(color.r) << 16 | part(color.g) << 8 | part(color.b)
    }
}
#endif
