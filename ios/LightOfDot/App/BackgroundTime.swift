#if canImport(UIKit)
import UIKit

/// An iPhone, an iPad, an Apple TV and a Vision Pro suspend an app soon after it leaves the screen. What
/// has to be finished first (handing a show over to the Hue Bridge, putting lights back) asks the
/// system for the time it takes.
@MainActor
enum BackgroundTime {
    /// Runs `work` and tells the system when it is done. The system gives about half a minute; should
    /// it take the time back earlier, the work is left to finish or not as it can.
    static func run(_ work: @escaping @MainActor () async -> Void) {
        var task = UIBackgroundTaskIdentifier.invalid
        let end = {
            guard task != .invalid else { return }
            UIApplication.shared.endBackgroundTask(task)
            task = .invalid
        }
        task = UIApplication.shared.beginBackgroundTask(withName: "Light show", expirationHandler: end)
        Task { @MainActor in
            await work()
            end()
        }
    }
}
#endif
