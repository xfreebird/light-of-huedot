import Foundation

// The scene the app keeps in each room or zone it has played in, so that the Hue system can carry a
// show on when the app cannot (spec/on-the-bridge.md, section 2).

/// A scene as the bridge has it, as far as the app looks at it.
struct HueScene: Equatable, Sendable {
    var id: String
    /// The room or zone it belongs to.
    var groupID: String
    /// `metadata.appdata`.
    var appdata: String
    /// `status.active`: `inactive`, `static` or `dynamic_palette`.
    var active: String
    /// The lights its actions name.
    var lightIDs: [String]

    /// One of the app's own. The app never changes or deletes any other scene.
    var isOwn: Bool { appdata.hasPrefix(SceneContent.prefix) }

    /// The mark of the show that was last put into it.
    var mark: String { isOwn ? String(appdata.dropFirst(SceneContent.prefix.count)) : "" }

    var drifts: Bool { active == TakeOver.drifting }
}

/// What the app writes into its scene, in the words of the Hue API, version 2.
enum SceneContent {
    static let name = "Light of Huedot"
    /// A scene is the app's own when its `appdata` begins with this.
    static let prefix = "lohd."
    /// How long the lights take to join the drift when a place is handed over.
    static let handOverMs = 2_000

    /// A show in a scene: one action for each light the show drives, the show's colours as the palette
    /// and its pace. With `mark`, the name and the mark as well.
    static func show(_ show: BridgeShow, lights: [HueLight], mark: String?) -> [String: Any] {
        let colours = show.colours
        let mean = percent(show.meanBrightness)
        var content: [String: Any] = [
            "actions": lights.enumerated().map { index, light -> [String: Any] in
                var action: [String: Any] = ["on": ["on": true], "dimming": ["brightness": mean]]
                // A light without colour gets the brightness alone.
                if light.supportsColor, !colours.isEmpty {
                    action["color"] = ["xy": point(colours[index % colours.count])]
                }
                return ["target": ["rid": light.id, "rtype": "light"], "action": action]
            },
            "palette": [
                "color": colours.map { colour -> [String: Any] in
                    ["color": ["xy": point(colour)], "dimming": ["brightness": percent(colour.brightness)]]
                },
                "dimming": [["brightness": mean]],
                "color_temperature": [[String: Any]](),
                "effects": [String](),
            ] as [String: Any],
            "speed": show.sceneSpeed,
        ]
        if let mark {
            content["metadata"] = ["name": name, "appdata": prefix + mark]
        }
        return content
    }

    /// Making the scene for the first time is the same content, with the room or zone.
    static func new(_ show: BridgeShow, lights: [HueLight], mark: String, in place: HueGroup) -> [String: Any] {
        var content = self.show(show, lights: lights, mark: mark)
        content["group"] = ["rid": place.localID, "rtype": place.kind == .zone ? "zone" : "room"]
        content["auto_dynamic"] = false
        return content
    }

    /// Handing a place over: the lights begin to drift through the scene's colours. Nothing else may
    /// be in this request; a bridge refuses a recall together with a change.
    static let handOver: [String: Any] = ["recall": ["action": TakeOver.drifting, "duration": handOverMs]]

    /// Says that a show was started here, and nothing about the show: for the show that listens, which no
    /// scene can hold (section 9).
    static func mark(_ mark: String) -> [String: Any] {
        ["metadata": ["name": name, "appdata": prefix + mark]]
    }

    /// The drift ends and the lights keep the show's colours.
    static let stand: [String: Any] = ["recall": ["action": "static"]]

    /// Percent as the bridge takes it, to one decimal, never below its lowest level.
    static func percent(_ brightness: Double) -> Double {
        (min(max(brightness * 100, 1), 100) * 10).rounded() / 10
    }

    private static func point(_ colour: BridgeColour) -> [String: Any] {
        let xy = colour.rgb.xy
        return ["x": xy.x, "y": xy.y]
    }
}

/// Keeps the app's scenes on one bridge: finds them, makes one where there is none, puts shows into
/// them and recalls them. Every request it makes takes the turn of a group command, of which the bridge
/// gets one a second.
@MainActor
final class SceneKeeper {
    /// Where a show went, and the mark the scene carries now.
    struct Placed: Equatable, Sendable {
        var sceneID: String
        var mark: String
    }

    private let api: HueAPI
    private let queue: CommandQueue
    /// The app's scene of each room or zone, by the id it has on the bridge, as this run of the app last saw them.
    /// Nil until the bridge was asked.
    private var known: [String: HueScene]?
    /// What this app wrote over in its scene of each room or zone: the marks that were there before, and its
    /// own that took their place. A bridge may go on showing an old mark for a while, or not take a new one
    /// into a scene that exists; an old mark must not pass for another device (section 9).
    private(set) var replaced: [String: Replaced] = [:]

    struct Replaced: Codable, Equatable, Sendable {
        var old: Set<String>
        var mark: String
    }

    /// `earlier` is the keeper of the same bridge before it was found at another address.
    init(api: HueAPI, queue: CommandQueue, after earlier: SceneKeeper? = nil) {
        self.api = api
        self.queue = queue
        replaced = earlier?.replaced ?? [:]
    }

    /// Every scene of the bridge as it is now. One request.
    func all() async throws -> [HueScene] {
        let api = api
        let scenes = asWritten(try await queue.inGroupTurn { try await api.scenes() })
        saw(scenes)
        return scenes
    }

    /// Every scene of the bridge as it is now, for a look that is made again and again while a show plays
    /// (section 9). It sends nothing to a light, so it does not take the turn of a group command.
    func look() async throws -> [HueScene] {
        let scenes = asWritten(try await api.scenes())
        saw(scenes)
        return scenes
    }

    /// Reads the scenes again before those of `places` are written over: what is known of them may be old.
    /// Where there is none yet nothing is written over, and the first time the bridge is asked in any case.
    func refresh(before places: [HueGroup]) async {
        guard places.contains(where: { known?[$0.localID] != nil }) else { return }
        _ = try? await look()
    }

    /// The scenes with the mark this app wrote where the bridge still shows one that was written over. No
    /// other device ever writes a mark a second time: every start makes a new one.
    private func asWritten(_ scenes: [HueScene]) -> [HueScene] {
        scenes.map { scene in
            guard scene.isOwn, let own = replaced[scene.groupID], own.old.contains(scene.mark) else { return scene }
            var scene = scene
            scene.appdata = SceneContent.prefix + own.mark
            return scene
        }
    }

    /// `mark` takes the place of what the scene of a room or zone carries.
    private func replace(_ old: String, with mark: String, in groupID: String) {
        var marks = replaced[groupID]?.old ?? []
        marks.insert(old)
        if let own = replaced[groupID]?.mark {
            marks.insert(own)
        }
        marks.remove(mark)
        replaced[groupID] = Replaced(old: marks, mark: mark)
    }

    /// What an earlier run of the app had replaced in a scene it handed over.
    func remember(_ earlier: Replaced, in groupID: String) {
        guard replaced[groupID] == nil else { return }
        replaced[groupID] = earlier
    }

    private func saw(_ scenes: [HueScene]) {
        var own: [String: HueScene] = [:]
        for scene in scenes.sorted(by: { $0.id < $1.id }) where scene.isOwn && own[scene.groupID] == nil {
            own[scene.groupID] = scene
        }
        known = own
    }

    /// The app's scene of a place among `scenes`: of several, the one whose id comes first. `placeID` is
    /// the id the place has on this bridge (`HueGroup.localID`).
    nonisolated static func own(of placeID: String, among scenes: [HueScene]) -> HueScene? {
        scenes.filter { $0.isOwn && $0.groupID == placeID }.min { $0.id < $1.id }
    }

    /// The app's scene of a place; nil when it has none there yet. The first time it reads the bridge's
    /// scenes; of several that are the app's (two devices made one at the same moment) the others are
    /// deleted.
    func scene(of place: HueGroup) async throws -> HueScene? {
        if let known {
            return known[place.localID]
        }
        let scenes = try await all()
        let mine = scenes.filter { $0.isOwn && $0.groupID == place.localID }.sorted { $0.id < $1.id }
        for extra in mine.dropFirst() {
            try? await delete(extra.id)
        }
        return mine.first
    }

    /// Puts a show into the scene of a place, making the scene if there is none, and returns where it
    /// went. Throws when the bridge refuses or cannot be reached.
    func put(_ show: BridgeShow, mark: String, into place: HueGroup, lights: [HueLight]) async throws -> Placed {
        if let scene = try await scene(of: place) {
            do {
                try await write(scene.id, SceneContent.show(show, lights: lights, mark: mark))
                replace(scene.mark, with: mark, in: place.localID)
                note(scene.id, mark: mark, in: place, lights: lights)
                return Placed(sceneID: scene.id, mark: mark)
            } catch HueError.badResponse(404) {
                // Someone deleted it: it is made anew below.
                known?[place.localID] = nil
            } catch let refusal as HueError where refusal.isAboutContent {
                // Writing the name and the mark into a scene that exists was not tried on a real
                // bridge. Should a bridge not take them, the show goes in without, and keeps the mark
                // the scene has.
                try await write(scene.id, SceneContent.show(show, lights: lights, mark: nil))
                return Placed(sceneID: scene.id, mark: scene.mark)
            }
        }
        let api = api
        let content = try JSONSerialization.data(withJSONObject: SceneContent.new(show, lights: lights, mark: mark, in: place))
        let id = try await queue.inGroupTurn { try await api.makeScene(content) }
        note(id, mark: mark, in: place, lights: lights)
        return Placed(sceneID: id, mark: mark)
    }

    /// Writes a new mark into the scene of a place and leaves the rest of it. Nil when the place has no
    /// scene of the app's: none is made for this.
    func mark(_ mark: String, in place: HueGroup) async throws -> Placed? {
        guard let scene = Self.own(of: place.localID, among: try await look()) else { return nil }
        try await write(scene.id, SceneContent.mark(mark))
        replace(scene.mark, with: mark, in: place.localID)
        known?[place.localID]?.appdata = SceneContent.prefix + mark
        return Placed(sceneID: scene.id, mark: mark)
    }

    /// Hands the scene's lights over to the bridge: they drift through its colours from now on.
    func handOver(_ sceneID: String) async throws {
        try await write(sceneID, SceneContent.handOver)
    }

    /// Ends the drift; the lights keep the show's colours.
    func stand(_ sceneID: String) async throws {
        try await write(sceneID, SceneContent.stand)
    }

    /// Deletes the app's scenes on this bridge, for when the bridge is disconnected. Nothing else
    /// deletes them.
    func deleteOwn() async {
        guard let scenes = try? await all() else { return }
        for scene in scenes where scene.isOwn {
            try? await delete(scene.id)
        }
        known = [:]
    }

    private func write(_ sceneID: String, _ content: [String: Any]) async throws {
        let api = api
        let body = try JSONSerialization.data(withJSONObject: content)
        try await queue.inGroupTurn { try await api.writeScene(id: sceneID, body) }
    }

    private func delete(_ sceneID: String) async throws {
        let api = api
        try await queue.inGroupTurn { try await api.deleteScene(id: sceneID) }
    }

    private func note(_ sceneID: String, mark: String, in place: HueGroup, lights: [HueLight]) {
        known?[place.localID] = HueScene(
            id: sceneID, groupID: place.localID, appdata: SceneContent.prefix + mark, active: "inactive", lightIDs: lights.map(\.id)
        )
    }
}

extension HueError {
    /// The bridge answered and would not have what it was sent, as against not answering at all.
    var isAboutContent: Bool {
        switch self {
        case .bridge: true
        case .badResponse(let status): (400..<500).contains(status)
        default: false
        }
    }
}
