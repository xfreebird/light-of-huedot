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
    /// As many playing places as are told.
    static let placeLimit = 12
    /// As many bridges as are named.
    static let bridgeLimit = 12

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

    /// One place that plays on the iPhone, with its show.
    struct Playing: Equatable, Sendable, Identifiable {
        /// The place's id on the bridge. Stop names it.
        var placeID: String
        /// The name of the room or zone.
        var place: String
        var showID: String
        /// The show is held: nothing is sent to the lights until the iPhone app carries on.
        var isPaused = false
        /// The Hue Bridge carries the show on by itself, because the iPhone app cannot play
        /// (spec/on-the-bridge.md). It plays; it is not held.
        var isOnBridge = false
        /// Brightness and speed of the show, in percent.
        var brightness = 100
        var speed = 100
        /// The name of the bridge the place is on, when the iPhone has several (spec/bridges.md).
        var bridge: String?

        var id: String { placeID }
    }

    var shows: [Show] = []
    var link: Link = .noBridge
    /// Whether the iPhone app is on screen. Only then does it play a show itself.
    var isOnScreen = false
    /// A show can be started although the iPhone app is off screen: the Hue Bridge carries it on from
    /// the first moment. Not in demo mode, and not with "Shows go on without the app" switched off.
    var startsOffScreen = false
    /// The show of the current place, or else the one started last. A watch app from before several
    /// places could play reads only this one.
    var playingID: String?
    /// That show is held because the iPhone app left the screen.
    var isPaused = false
    /// The Hue Bridge carries that show on.
    var isOnBridge = false
    /// Brightness and speed of that show, in percent.
    var brightness = 100
    var speed = 100
    /// The room or zone a show asked for from the watch plays in: the iPhone app's current place. Nil in
    /// demo mode.
    var place: String?
    var lights = 0
    /// Every place that plays, each with its show, in the order they were started.
    var sessions: [Playing] = []
    /// The names of the iPhone's bridges, in the order they were paired, when it has several. A watch app
    /// from before does not read them, nor `Playing.bridge`: it lists the places as it always did.
    var bridges: [String] = []

    /// What plays, the place started last first, as it is listed: with several bridges one group for each
    /// that plays, in the iPhone's order, under its name; otherwise one group without a name.
    var groups: [(bridge: String?, sessions: [Playing])] {
        let latest = Array(sessions.reversed())
        guard !bridges.isEmpty, latest.allSatisfy({ $0.bridge.map(bridges.contains) == true }) else {
            return latest.isEmpty ? [] : [(nil, latest)]
        }
        return bridges.compactMap { name in
            let own = latest.filter { $0.bridge == name }
            return own.isEmpty ? nil : (name, own)
        }
    }

    var playing: Show? {
        playingID.flatMap(show(id:))
    }

    func show(id: String) -> Show? {
        shows.first { $0.id == id }
    }

    /// Whether asking for a show can lead anywhere.
    var canPlay: Bool {
        (isOnScreen || startsOffScreen) && link != .noBridge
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
        result.sessions = sessions.prefix(WatchWire.placeLimit).map { session in
            var cut = session
            cut.place = String(session.place.prefix(WatchWire.nameLimit))
            cut.bridge = session.bridge.map { String($0.prefix(WatchWire.nameLimit)) }
            return cut
        }
        result.bridges = bridges.prefix(WatchWire.bridgeLimit).map { String($0.prefix(WatchWire.nameLimit)) }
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
            "offScreen": startsOffScreen,
            "paused": isPaused,
            "bridge": isOnBridge,
            "brightness": brightness,
            "speed": speed,
            "lights": lights,
            "places": state.sessions.map { session -> [String: Any] in
                var place: [String: Any] = [
                    "id": session.placeID, "name": session.place, "show": session.showID,
                    "paused": session.isPaused, "bridge": session.isOnBridge,
                    "brightness": session.brightness, "speed": session.speed,
                ]
                place["on"] = session.bridge
                return place
            },
        ]
        if !state.bridges.isEmpty {
            result["bridges"] = state.bridges
        }
        result["playing"] = playingID
        result["place"] = state.place
        return result
    }

    init(
        shows: [Show] = [], link: Link = .noBridge, isOnScreen: Bool = false, startsOffScreen: Bool = false,
        playingID: String? = nil, isPaused: Bool = false, isOnBridge: Bool = false, brightness: Int = 100,
        speed: Int = 100, place: String? = nil, lights: Int = 0, sessions: [Playing] = [],
        bridges: [String] = []
    ) {
        self.shows = shows
        self.link = link
        self.isOnScreen = isOnScreen
        self.startsOffScreen = startsOffScreen
        self.playingID = playingID
        self.isPaused = isPaused
        self.isOnBridge = isOnBridge
        self.brightness = brightness
        self.speed = speed
        self.place = place
        self.lights = lights
        self.sessions = sessions
        self.bridges = bridges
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
        // An iPhone app from before shows went on without the app says nothing of either.
        startsOffScreen = dictionary["offScreen"] as? Bool ?? false
        isOnBridge = dictionary["bridge"] as? Bool ?? false
        // A show that is not in the list cannot be the one that plays.
        playingID = (dictionary["playing"] as? String).flatMap { id in seen.contains(id) ? id : nil }
        isPaused = dictionary["paused"] as? Bool ?? false
        brightness = WatchWire.clamp(dictionary["brightness"] as? Int ?? 100, to: WatchWire.brightnessRange)
        speed = WatchWire.clamp(dictionary["speed"] as? Int ?? 100, to: WatchWire.speedRange)
        place = (dictionary["place"] as? String).map { String($0.prefix(WatchWire.nameLimit)) }
        lights = max(0, dictionary["lights"] as? Int ?? 0)
        bridges = (dictionary["bridges"] as? [String] ?? []).prefix(WatchWire.bridgeLimit).map { String($0.prefix(WatchWire.nameLimit)) }
        if let rawPlaces = dictionary["places"] as? [[String: Any]] {
            var places = Set<String>()
            sessions = rawPlaces.prefix(WatchWire.placeLimit).compactMap { raw in
                // A place plays one show, and only a show that is in the list.
                guard let id = raw["id"] as? String, !id.isEmpty, id.count <= 100, places.insert(id).inserted,
                      let show = raw["show"] as? String, seen.contains(show)
                else { return nil }
                return Playing(
                    placeID: id,
                    place: String((raw["name"] as? String ?? "").prefix(WatchWire.nameLimit)),
                    showID: show,
                    isPaused: raw["paused"] as? Bool ?? false,
                    isOnBridge: raw["bridge"] as? Bool ?? false,
                    brightness: WatchWire.clamp(raw["brightness"] as? Int ?? 100, to: WatchWire.brightnessRange),
                    speed: WatchWire.clamp(raw["speed"] as? Int ?? 100, to: WatchWire.speedRange),
                    bridge: (raw["on"] as? String).map { String($0.prefix(WatchWire.nameLimit)) }
                )
            }
        } else if let playingID {
            // An iPhone app from before several places could play: what it plays is the one session.
            sessions = [Playing(
                placeID: "", place: place ?? "", showID: playingID, isPaused: isPaused, isOnBridge: isOnBridge,
                brightness: brightness, speed: speed
            )]
        }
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
    /// Plays a show in the iPhone app's current place.
    case play(String)
    /// Stops the show of one place, named by its id; without a place, every show.
    case stop(place: String? = nil)
    /// Of a show that plays, in percent: the one named, or else the one of the current place.
    case brightness(Int, show: String? = nil)
    case speed(Int, show: String? = nil)

    var dictionary: [String: Any] {
        var result: [String: Any] = ["v": WatchWire.version]
        switch self {
        case .state:
            result["do"] = "state"
        case .play(let id):
            result["do"] = "play"
            result["show"] = id
        case .stop(let place):
            result["do"] = "stop"
            result["place"] = place
        case .brightness(let percent, let show):
            result["do"] = "brightness"
            result["percent"] = percent
            result["show"] = show
        case .speed(let percent, let show):
            result["do"] = "speed"
            result["percent"] = percent
            result["show"] = show
        }
        return result
    }

    /// A show or a place as a message may name it: a short piece of text, or nothing.
    private static func name(_ value: Any?) -> String? {
        guard let text = value as? String, !text.isEmpty, text.count <= 100 else { return nil }
        return text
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
            // A place that is there but cannot be read must not turn "stop this one" into "stop all".
            if dictionary["place"] != nil, Self.name(dictionary["place"]) == nil { return nil }
            self = .stop(place: Self.name(dictionary["place"]))
        case "brightness":
            guard let percent = dictionary["percent"] as? Int else { return nil }
            self = .brightness(percent, show: Self.name(dictionary["show"]))
        case "speed":
            guard let percent = dictionary["percent"] as? Int else { return nil }
            self = .speed(percent, show: Self.name(dictionary["show"]))
        default:
            return nil
        }
    }
}

/// The iPhone app's answer. Either way it says how things stand now.
enum WatchReply: Equatable, Sendable {
    enum Refusal: String, Sendable {
        /// The iPhone app is not on screen and the Hue Bridge cannot carry this show on from the start:
        /// it has to be started on the iPhone.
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
