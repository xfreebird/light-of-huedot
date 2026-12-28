import Foundation

// What the iPhone app and the Apple Watch app say to each other. WatchConnectivity carries dictionaries of
// property-list values, so everything here turns into one and back. This one file is compiled into both
// apps: neither side can change the form without the other.
//
// The watch never talks to the bridge. It asks the iPhone app, and the iPhone app decides.

/// The form's number. A side that reads a higher number takes the keys it knows and leaves the rest.
enum WatchWire {
    static let version = 1
    /// Longer lists and names are cut: the application context has to stay small.
    static let showLimit = 120
    static let nameLimit = 60
    static let colorLimit = 6

    static let brightnessRange = 10...100
    static let speedRange = 25...200
    /// How far one press of the watch's speed buttons goes, in percent.
    static let speedStep = 25
}

/// What the iPhone tells the watch: which shows there are and what is going on. It travels as the
/// application context, so the watch has the latest one even when it was not running, and inside every
/// reply.
struct WatchState: Equatable, Sendable {
    struct Show: Equatable, Sendable, Identifiable {
        var id: String
        var name: String
        /// The show's colours as 0xRRGGBB.
        var colors: [Int]
        /// Made by the person, not built in.
        var isCustom: Bool
    }

    enum Link: String, Sendable {
        /// A bridge is connected.
        case ready
        /// The iPhone app is in demo mode: shows play on its screen only.
        case demo
        /// Nothing to play on yet.
        case noBridge
    }

    var shows: [Show] = []
    var link: Link = .noBridge
    /// Whether the iPhone app is on screen. Only then can it play a show.
    var isOnScreen = false
    var playingID: String?
    /// The show is held because the iPhone app left the screen.
    var isPaused = false
    /// Brightness and speed of the show that plays, in percent.
    var brightness = 100
    var speed = 100
    /// The room or zone the shows play in. Nil in demo mode.
    var place: String?
    var lights = 0

    var playing: Show? {
        playingID.flatMap { id in shows.first { $0.id == id } }
    }

    /// Whether asking for a show can lead anywhere.
    var canPlay: Bool {
        isOnScreen && link != .noBridge
    }

    /// The state cut to what travels: a list, names and colours no longer than the limits. What is sent
    /// and what is read back are then the same.
    var bounded: WatchState {
        var result = self
        result.shows = shows.prefix(WatchWire.showLimit).map { show in
            Show(
                id: show.id,
                name: String(show.name.prefix(WatchWire.nameLimit)),
                colors: Array(show.colors.prefix(WatchWire.colorLimit)),
                isCustom: show.isCustom
            )
        }
        result.place = place.map { String($0.prefix(WatchWire.nameLimit)) }
        return result
    }

    var dictionary: [String: Any] {
        let state = bounded
        var result: [String: Any] = [
            "v": WatchWire.version,
            "shows": state.shows.map { show -> [String: Any] in
                ["id": show.id, "name": show.name, "colors": show.colors, "custom": show.isCustom]
            },
            "link": link.rawValue,
            "onScreen": isOnScreen,
            "paused": isPaused,
            "brightness": brightness,
            "speed": speed,
            "lights": lights,
        ]
        result["playing"] = playingID
        result["place"] = state.place
        return result
    }

    init(
        shows: [Show] = [], link: Link = .noBridge, isOnScreen: Bool = false, playingID: String? = nil,
        isPaused: Bool = false, brightness: Int = 100, speed: Int = 100, place: String? = nil, lights: Int = 0
    ) {
        self.shows = shows
        self.link = link
        self.isOnScreen = isOnScreen
        self.playingID = playingID
        self.isPaused = isPaused
        self.brightness = brightness
        self.speed = speed
        self.place = place
        self.lights = lights
    }

    /// Nil when this is not a state at all. Single values that are missing or out of range are brought to
    /// something harmless: what comes from the other device is read, never trusted.
    init?(dictionary: [String: Any]) {
        guard let version = dictionary["v"] as? Int, version >= 1,
              let rawShows = dictionary["shows"] as? [[String: Any]],
              let link = (dictionary["link"] as? String).flatMap(Link.init(rawValue:))
        else { return nil }
        var seen = Set<String>()
        shows = rawShows.prefix(WatchWire.showLimit).compactMap { raw in
            guard let id = raw["id"] as? String, !id.isEmpty, id.count <= 100, seen.insert(id).inserted,
                  let name = raw["name"] as? String
            else { return nil }
            let colors = (raw["colors"] as? [Int] ?? []).prefix(WatchWire.colorLimit).map { min(max($0, 0), 0xFFFFFF) }
            return Show(id: id, name: String(name.prefix(WatchWire.nameLimit)), colors: Array(colors), isCustom: raw["custom"] as? Bool ?? false)
        }
        self.link = link
        isOnScreen = dictionary["onScreen"] as? Bool ?? false
        // A show that is not in the list cannot be the one that plays.
        playingID = (dictionary["playing"] as? String).flatMap { id in seen.contains(id) ? id : nil }
        isPaused = dictionary["paused"] as? Bool ?? false
        brightness = WatchWire.clamp(dictionary["brightness"] as? Int ?? 100, to: WatchWire.brightnessRange)
        speed = WatchWire.clamp(dictionary["speed"] as? Int ?? 100, to: WatchWire.speedRange)
        place = (dictionary["place"] as? String).map { String($0.prefix(WatchWire.nameLimit)) }
        lights = max(0, dictionary["lights"] as? Int ?? 0)
    }
}

extension WatchWire {
    static func clamp(_ value: Int, to range: ClosedRange<Int>) -> Int {
        min(max(value, range.lowerBound), range.upperBound)
    }
}

/// What the watch asks of the iPhone app. A request, not an order: the iPhone app checks every one.
enum WatchCommand: Equatable, Sendable {
    /// "What is going on?" The answer carries the state.
    case state
    case play(String)
    case stop
    /// Of the show that plays, in percent.
    case brightness(Int)
    case speed(Int)

    var dictionary: [String: Any] {
        var result: [String: Any] = ["v": WatchWire.version]
        switch self {
        case .state:
            result["do"] = "state"
        case .play(let id):
            result["do"] = "play"
            result["show"] = id
        case .stop:
            result["do"] = "stop"
        case .brightness(let percent):
            result["do"] = "brightness"
            result["percent"] = percent
        case .speed(let percent):
            result["do"] = "speed"
            result["percent"] = percent
        }
        return result
    }

    init?(dictionary: [String: Any]) {
        guard let version = dictionary["v"] as? Int, version >= 1, let name = dictionary["do"] as? String else { return nil }
        switch name {
        case "state":
            self = .state
        case "play":
            guard let id = dictionary["show"] as? String, !id.isEmpty, id.count <= 100 else { return nil }
            self = .play(id)
        case "stop":
            self = .stop
        case "brightness":
            guard let percent = dictionary["percent"] as? Int else { return nil }
            self = .brightness(percent)
        case "speed":
            guard let percent = dictionary["percent"] as? Int else { return nil }
            self = .speed(percent)
        default:
            return nil
        }
    }
}

/// The iPhone app's answer. Either way it says how things stand now.
enum WatchReply: Equatable, Sendable {
    enum Refusal: String, Sendable {
        /// The iPhone app is not on screen, and a show plays only there.
        case notOnScreen
        /// No bridge is connected, or the bridge no longer accepts the app.
        case notConnected
        case unknownShow
        case noLights
        /// The bridge did not answer.
        case unreachable
        /// The show follows sound and the iPhone app may not use the microphone.
        case microphoneDenied
        /// Brightness and speed belong to the show that plays, and none does.
        case notPlaying
        /// The iPhone app did not understand the request.
        case unknownCommand
    }

    case done(WatchState)
    case refused(Refusal, WatchState)

    var state: WatchState {
        switch self {
        case .done(let state), .refused(_, let state): state
        }
    }

    var dictionary: [String: Any] {
        switch self {
        case .done(let state):
            ["v": WatchWire.version, "ok": true, "state": state.dictionary]
        case .refused(let why, let state):
            ["v": WatchWire.version, "ok": false, "why": why.rawValue, "state": state.dictionary]
        }
    }

    init?(dictionary: [String: Any]) {
        guard let ok = dictionary["ok"] as? Bool,
              let state = (dictionary["state"] as? [String: Any]).flatMap(WatchState.init(dictionary:))
        else { return nil }
        if ok {
            self = .done(state)
        } else {
            // A reason this version does not know is still a refusal.
            let why = (dictionary["why"] as? String).flatMap(Refusal.init(rawValue:)) ?? .unknownCommand
            self = .refused(why, state)
        }
    }
}
