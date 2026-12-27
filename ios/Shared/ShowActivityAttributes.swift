// Live Activities are an iPhone and iPad feature; the Mac app has a menu bar item in their place.
#if os(iOS)
import ActivityKit
import Foundation

/// What the Lock Screen and the Dynamic Island show while a light show plays. Compiled into the app,
/// which starts and updates the activity, and into the widget extension, which draws it.
struct ShowActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var showID: String
        var showName: String
        /// The show's colours, each 0xRRGGBB.
        var colors: [Int]
        /// The room or zone the show plays in; nil in demo mode, where it plays on screen only.
        var place: String?
        var lightCount: Int
        /// The app is not in front, so nothing is being sent to the lights until it is opened again.
        var isPaused: Bool
        var startedAt: Date
    }
}
#endif
