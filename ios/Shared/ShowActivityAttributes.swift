// Live Activities are an iPhone and iPad feature; the Mac app has a menu bar item in their place.
#if os(iOS)
import ActivityKit
import Foundation

/// What the Lock Screen and the Dynamic Island show while light shows play. Compiled into the app,
/// which starts and updates the activity, and into the widget extension, which draws it.
///
/// There is one activity however many places play (spec/rooms.md, section 4): it lists them in the order
/// they were started, and where there is room for one only it shows the one started last with the number
/// of the others.
struct ShowActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        /// One place that plays.
        struct Place: Codable, Hashable, Identifiable {
            /// The place's id on the bridge. The Stop button of its row names it.
            var id: String
            var showID: String
            var showName: String
            /// The show's colours, each 0xRRGGBB.
            var colors: [Int]
            /// The name of the room or zone the show plays in.
            var place: String
            /// Demo mode: the show plays on the screen, and on no light.
            var isOnScreenOnly: Bool
            var lightCount: Int
            /// Nothing is being sent to the lights of this place until the show carries on.
            var isPaused: Bool
            var startedAt: Date
        }

        /// As many places as the Lock Screen has rows for.
        static let maxPlaces = 3

        /// The places that play, in the order they were started. When more play than there are rows
        /// for, these are the ones started last.
        var places: [Place]
        /// How many places play in all.
        var placeCount: Int

        /// The one to show where there is room for one only: the place whose show was started last.
        var latest: Place? { places.last }

        /// How many places play besides that one.
        var others: Int { max(placeCount - 1, 0) }

        /// The app is not in front and nothing keeps it running, so nothing is sent to any light.
        var isPaused: Bool { !places.isEmpty && places.allSatisfy(\.isPaused) }
    }
}
#endif
