// The home screen widgets are the iPhone and iPad app's (spec/widgets.md).
#if os(iOS)
import Foundation

/// What the app tells its widgets: what plays, the places, and the person's own shows. The app writes it
/// whenever one of them changes; the widget extension reads it and asks nobody else. No key and no address of
/// a bridge is in it. It is a file in the app group, on this device only.
struct WidgetState: Codable, Equatable, Sendable {
    struct Show: Codable, Hashable, Sendable {
        var id: String
        var name: String
        /// Each 0xRRGGBB.
        var colors: [Int]
    }

    struct Place: Codable, Hashable, Sendable {
        var id: String
        var name: String
        /// The name of the bridge the place is on, when several are paired.
        var bridge: String?
    }

    /// Why the last press of a button came to nothing, for the widgets to say for a minute.
    struct Note: Codable, Hashable, Sendable {
        var showID: String
        var text: String
        var at: Date

        static let seconds: TimeInterval = 60
    }

    /// A bridge is paired, or demo mode is on.
    var isConnected = true
    /// A show can be started without the app on the screen: the Hue Bridge carries it on. Where not, a
    /// widget's button opens the app.
    var startsWithoutApp = true
    /// The place that is chosen in the app.
    var currentPlaceID: String?
    var places: [Place] = []
    /// The shows made in the editor. The built-in ones are in the widget extension itself.
    var ownShows: [Show] = []
    var playing = ShowActivityAttributes.ContentState(places: [], placeCount: 0)
    var note: Note?

    /// What plays in a place, or with nil in the one that is chosen in the app.
    func playing(in placeID: String?) -> ShowActivityAttributes.ContentState.Place? {
        guard let id = placeID ?? currentPlaceID else { return nil }
        return playing.places.first { $0.id == id }
    }

    /// The one line that says what plays: the show and its place, or how many places play.
    var playingLine: String {
        guard playing.placeCount > 0 else { return L10n.widgetNothingPlaying }
        guard playing.placeCount == 1, !playing.isPaused, let only = playing.latest else { return playing.headline }
        return L10n.commonTwoParts(first: only.showName, second: only.place)
    }

    /// The note, while it is new enough to be said.
    func note(at date: Date) -> Note? {
        note.flatMap { date.timeIntervalSince($0.at) < Note.seconds ? $0 : nil }
    }

    // MARK: - Where it is kept

    static let group = "group.com.xfreebird.lightofhuedot"

    /// Nil in a build that is not signed for the app group.
    static var file: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)?.appendingPathComponent("widgets.json")
    }

    static func load(from file: URL? = file) -> WidgetState? {
        guard let file, let data = try? Data(contentsOf: file) else { return nil }
        return try? JSONDecoder().decode(WidgetState.self, from: data)
    }

    func save(to file: URL? = file) {
        guard let file, let data = try? JSONEncoder().encode(self) else { return }
        // Readable once the device has been unlocked after a start: a widget is drawn with the screen locked too.
        try? data.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
}

/// The links a widget and the Live Activity open the app with. Has to match `DeepLink` in the app.
enum ShowLinkOut {
    static let app = URL(string: "lightofhuedot://")!

    /// Opens a show's screen, with a place as the current one if one is named. It starts nothing.
    static func show(_ showID: String, placeID: String?) -> URL {
        var parts = URLComponents()
        parts.scheme = "lightofhuedot"
        parts.host = "show"
        parts.path = "/" + showID
        if let placeID {
            parts.queryItems = [URLQueryItem(name: "place", value: placeID)]
        }
        return parts.url ?? app
    }
}
#endif
