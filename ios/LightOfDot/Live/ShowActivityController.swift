// Live Activities are an iPhone and iPad feature; the Mac app has a menu bar item in their place.
#if os(iOS)
import ActivityKit
import UIKit

/// Keeps the Live Activity in step with the show: one activity from the moment a show starts until it is
/// stopped, updated when the show changes, pauses or carries on.
@MainActor
final class ShowActivityController {
    private var activity: Activity<ShowActivityAttributes>?
    /// The last piece of work sent to the system. Each new one waits for it, so updates arrive in order.
    private var pending: Task<Void, Never>?

    /// Call once, when the app starts.
    static func connect(_ model: AppModel) -> ShowActivityController {
        let controller = ShowActivityController()
        model.onPlaybackChanged = { [weak controller] status in
            controller?.show(status)
        }
        StopShowActivityIntent.stop = { [weak model] in
            _ = await model?.stopAndSettle()
        }
        controller.endLeftovers()
        return controller
    }

    /// Shows `status`, or ends the activity when it is nil.
    func show(_ status: PlaybackStatus?) {
        guard let status else {
            end()
            return
        }
        let content = ActivityContent(state: Self.state(for: status), staleDate: nil)
        if let activity {
            enqueue { await activity.update(content) }
            return
        }
        // The system refuses a new activity unless the app is in front, and the person can switch Live
        // Activities off; the show plays the same either way.
        guard ActivityAuthorizationInfo().areActivitiesEnabled, !status.isPaused else { return }
        activity = try? Activity.request(attributes: ShowActivityAttributes(), content: content, pushType: nil)
    }

    private func end() {
        guard let activity else { return }
        self.activity = nil
        enqueue { await activity.end(nil, dismissalPolicy: .immediate) }
    }

    /// An activity outlives the app when the system closes the app while a show is paused. Nothing is
    /// playing after a fresh start, so whatever is left is taken down.
    private func endLeftovers() {
        let leftovers = Activity<ShowActivityAttributes>.activities
        guard !leftovers.isEmpty else { return }
        enqueue {
            for activity in leftovers {
                await activity.end(nil, dismissalPolicy: .immediate)
            }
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

    nonisolated static func state(for status: PlaybackStatus) -> ShowActivityAttributes.ContentState {
        ShowActivityAttributes.ContentState(
            showID: status.showID,
            showName: status.showName,
            colors: status.colors.map(hex),
            place: status.place,
            lightCount: status.lightCount,
            isPaused: status.isPaused,
            startedAt: status.startedAt
        )
    }

    /// A colour as 0xRRGGBB.
    nonisolated static func hex(_ color: RGB) -> Int {
        func part(_ value: Double) -> Int { Int((min(max(value, 0), 1) * 255).rounded()) }
        return part(color.r) << 16 | part(color.g) << 8 | part(color.b)
    }
}
#endif
