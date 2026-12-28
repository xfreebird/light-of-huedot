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
            /// The Hue Bridge carries the show on by itself while the app cannot play
            /// (spec/on-the-bridge.md). It plays; it is not paused.
            var isOnBridge = false
            var startedAt: Date

            init(
                id: String, showID: String, showName: String, colors: [Int], place: String, isOnScreenOnly: Bool,
                lightCount: Int, isPaused: Bool, isOnBridge: Bool = false, startedAt: Date
            ) {
                self.id = id
                self.showID = showID
                self.showName = showName
                self.colors = colors
                self.place = place
                self.isOnScreenOnly = isOnScreenOnly
                self.lightCount = lightCount
                self.isPaused = isPaused
                self.isOnBridge = isOnBridge
                self.startedAt = startedAt
            }

            /// An activity that an earlier version of the app started says nothing about the bridge.
            init(from decoder: Decoder) throws {
                let values = try decoder.container(keyedBy: CodingKeys.self)
                id = try values.decode(String.self, forKey: .id)
                showID = try values.decode(String.self, forKey: .showID)
                showName = try values.decode(String.self, forKey: .showName)
                colors = try values.decode([Int].self, forKey: .colors)
                place = try values.decode(String.self, forKey: .place)
                isOnScreenOnly = try values.decode(Bool.self, forKey: .isOnScreenOnly)
                lightCount = try values.decode(Int.self, forKey: .lightCount)
                isPaused = try values.decode(Bool.self, forKey: .isPaused)
                isOnBridge = try values.decodeIfPresent(Bool.self, forKey: .isOnBridge) ?? false
                startedAt = try values.decode(Date.self, forKey: .startedAt)
            }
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

        /// The app is not in front, nothing keeps it running and the bridge carries no show on, so
        /// nothing moves any light.
        var isPaused: Bool { !places.isEmpty && places.allSatisfy(\.isPaused) }

        /// The Hue Bridge carries every show on that is not paused: the app plays none.
        var isOnBridge: Bool {
            let playing = places.filter { !$0.isPaused }
            return !playing.isEmpty && playing.allSatisfy(\.isOnBridge)
        }

        /// The line under the show's name where there is room for one place: that everything is paused,
        /// or where the show started last plays, with the number of the other places when there are any,
        /// and that the Hue Bridge carries the show on when it does.
        var statusLine: String {
            if isPaused {
                return L10n.livePausedOpenApp
            }
            guard let latest else { return "" }
            if others > 0 {
                let line = L10n.playingPlaceAndOthers(place: latest.place, count: others)
                return isOnBridge ? L10n.commonTwoParts(first: line, second: L10n.commonOnTheBridge) : line
            }
            if latest.isOnBridge {
                return L10n.commonTwoParts(first: latest.place, second: L10n.commonOnTheBridge)
            }
            if latest.isOnScreenOnly {
                return L10n.livePlayingOnScreen
            }
            return L10n.commonTwoParts(first: latest.place, second: L10n.countLights(latest.lightCount))
        }

        /// The line above the list where several places play: how many, that the Hue Bridge carries them
        /// on when it does, or that everything is paused.
        var headline: String {
            if isPaused {
                return L10n.livePausedOpenApp
            }
            let line = L10n.playingInPlaces(placeCount)
            return isOnBridge ? L10n.commonTwoParts(first: line, second: L10n.commonOnTheBridge) : line
        }

        /// What is read aloud for the small sign that says whether the show plays.
        var stateWord: String {
            isPaused ? L10n.commonPaused : isOnBridge ? L10n.commonOnTheBridge : L10n.commonPlaying
        }
    }
}
#endif
