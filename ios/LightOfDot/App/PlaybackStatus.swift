import Foundation

/// What plays in one place, for the places outside the app's screens that show it: the Lock Screen and
/// the Dynamic Island, the Mac's menu bar, the watch.
///
/// The system is told the list of playing places, each with its show, in the order they were started
/// (spec/rooms.md, section 4). Where there is room for one only, it is the one started last, with the
/// number of the others.
struct PlaybackStatus: Equatable, Sendable, Identifiable {
    /// As many of a show's colours as are shown next to its name.
    static let maxColors = 5

    /// The room, zone or home the show plays in, as the bridge names it.
    var placeID: String
    var showID: String
    var showName: String
    var colors: [RGB]
    /// The name of the room or zone the show plays in.
    var place: String
    /// Demo mode: the show plays on the screen, and on no light.
    var isOnScreenOnly: Bool
    var lightCount: Int
    /// Nothing is being sent to the lights of this place until the show carries on.
    var isPaused: Bool
    /// The Hue Bridge carries the show on by itself, because the app cannot play (spec/on-the-bridge.md).
    /// Such a place plays: it is never paused.
    var isOnBridge = false
    var startedAt: Date

    var id: String { placeID }
}

extension Array where Element == PlaybackStatus {
    /// The one to show where there is room for one only: the place whose show was started last.
    var latest: PlaybackStatus? { last }

    /// How many places play besides that one.
    var others: Int { Swift.max(count - 1, 0) }
}

/// Links into the app. A link can open a show's screen; it never starts a show, because a link can come
/// from anywhere and some shows flash.
enum DeepLink {
    static let scheme = "lightofhuedot"

    /// The link to a show's screen. With a place, that place becomes the current one when the link is
    /// opened, so that the screen shows what plays there; choosing a place never stops or starts anything.
    static func show(id: String, placeID: String? = nil) -> URL? {
        var parts = URLComponents()
        parts.scheme = scheme
        parts.host = "show"
        parts.path = "/" + id
        if let placeID {
            parts.queryItems = [URLQueryItem(name: "place", value: placeID)]
        }
        return parts.url
    }

    /// The id of the show `url` points at, or nil when it is not one of this app's show links.
    static func showID(from url: URL) -> String? {
        guard url.scheme?.lowercased() == scheme, url.host?.lowercased() == "show" else { return nil }
        let id = url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        return id.isEmpty ? nil : id
    }

    /// The place a show link names, if it names one.
    static func placeID(from url: URL) -> String? {
        guard showID(from: url) != nil else { return nil }
        let value = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "place" }?.value
        return value.flatMap { $0.isEmpty ? nil : $0 }
    }

    /// What follows "import/" in `url`, or nil when it is not a link that brings a show someone shared
    /// (`lightofhuedot://import/<token>`, see `ShowLink`). Whether a show can be read from it is for
    /// `ShowLink` to say.
    static func sharedShowToken(from url: URL) -> String? {
        guard url.scheme?.lowercased() == scheme, url.host?.lowercased() == "import" else { return nil }
        return url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    }

    /// `url` as it is written, when it is a link that brings a show someone shared; nil when it is not.
    /// `ShowLink` reads the show from it, and beside it the sound of a community show that comes with
    /// one, which the link names after its token (spec/community-sound.md, section 3).
    static func sharedShowLink(from url: URL) -> String? {
        guard sharedShowToken(from: url) != nil else { return nil }
        // Nothing is decoded or put in order: what follows the token is read as it was written. Only the
        // link's beginning, where capitals mean nothing, is written the way the reader knows it.
        let text = url.absoluteString
        let start = text.prefix(ShowLink.appPrefix.count)
        return start.lowercased() == ShowLink.appPrefix ? ShowLink.appPrefix + text.dropFirst(start.count) : text
    }
}
