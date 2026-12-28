import Foundation

/// What is playing, for the places outside the app's screens that show it: the Lock Screen and the
/// Dynamic Island.
struct PlaybackStatus: Equatable, Sendable {
    /// As many of a show's colours as are shown next to its name.
    static let maxColors = 5

    var showID: String
    var showName: String
    var colors: [RGB]
    /// The room or zone the show plays in; nil in demo mode, where it plays on screen only.
    var place: String?
    var lightCount: Int
    /// The app is not in front, so nothing is being sent to the lights until it is opened again.
    var isPaused: Bool
    var startedAt: Date
}

/// Links into the app. A link can open a show's screen; it never starts a show, because a link can come
/// from anywhere and some shows flash.
enum DeepLink {
    static let scheme = "lightofhuedot"

    static func show(id: String) -> URL? {
        var parts = URLComponents()
        parts.scheme = scheme
        parts.host = "show"
        parts.path = "/" + id
        return parts.url
    }

    /// The id of the show `url` points at, or nil when it is not one of this app's show links.
    static func showID(from url: URL) -> String? {
        guard url.scheme?.lowercased() == scheme, url.host?.lowercased() == "show" else { return nil }
        let id = url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        return id.isEmpty ? nil : id
    }

    /// What follows "import/" in `url`, or nil when it is not a link that brings a show someone shared
    /// (`lightofhuedot://import/<token>`, see `ShowLink`). Whether a show can be read from it is for
    /// `ShowLink` to say.
    static func sharedShowToken(from url: URL) -> String? {
        guard url.scheme?.lowercased() == scheme, url.host?.lowercased() == "import" else { return nil }
        return url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    }
}
