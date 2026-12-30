import XCTest
@testable import LightOfDot

/// A show goes on without the app (spec/on-the-bridge.md), as the app does it against a bridge that is
/// not there: the scene it keeps in each room, handing a place over when the app cannot keep playing,
/// taking it over when the app is back, and stopping a show the bridge carries.
@MainActor
final class CarryOnTests: XCTestCase {
    /// A bridge with two rooms of three lights each, a zone that has one light of each, and the whole
    /// home. No place has a group, so every command of a show is for one light and shows up under its id.
    /// It keeps scenes, and its lights drift when a scene is recalled to, as a real bridge was seen to do
    /// (section 8 of the contract).
    final class Bridge: HueHTTP, @unchecked Sendable {
        struct Lamp {
            var isOn = true
            var brightness = 40.0
            var drifts = false
            var canDrift = true
            var hasColour = true
        }

        struct Scene {
            var id: String
            var group: String
            var kind = "room"
            var name = ""
            var appdata: String?
            var active = "inactive"
            var lights: [String] = []
            var colours = 0
            var speed: Double?
            var autoDynamic: Bool?
        }

        struct Request {
            var method: String
            var path: String
            var body: [String: Any]
            var at: TimeInterval

            var isAboutScenes: Bool { path.contains("/resource/scene") }
            var isRecall: Bool { body["recall"] != nil }
            var target: String { String(path.split(separator: "/").last ?? "") }
        }

        struct State {
            var lamps: [String: Lamp] = Dictionary(uniqueKeysWithValues: (1...6).map { ("l\($0)", Lamp()) })
            var scenes: [Scene] = []
            /// A seventh light that is in no room, only in "all lights".
            var hasStrayLight = false
            /// Nothing is answered at all.
            var isSilent = false
            /// Requests about scenes are answered with what the bridge would not have.
            var refusesScenes = false
            /// A name and a mark written into a scene that exists are not taken.
            var refusesMarks = false
            /// A name and a mark written into a scene that exists are answered as done and are not kept.
            var ignoresMarks = false
            /// After a scene was written, so many readings still show the mark it had before.
            var staleReadings = 0
            var stale: [String: (mark: String?, left: Int)] = [:]
            var made = 0
            var requests: [Request] = []
        }

        private let lock = NSLock()
        private var state = State()

        func change(_ body: (inout State) -> Void) {
            lock.withLock { body(&state) }
        }

        var now: State { lock.withLock { state } }

        var requests: [Request] { now.requests }
        var sceneRequests: [Request] { requests.filter(\.isAboutScenes) }
        /// What was asked of scenes apart from reading them. While a show plays the app reads them every few
        /// seconds (section 9).
        var sceneWrites: [Request] { sceneRequests.filter { $0.method != "GET" } }
        var recalls: [Request] { sceneRequests.filter(\.isRecall) }
        /// The commands that went to one light, in order.
        func commands(to light: String) -> [[String: Any]] {
            requests.filter { $0.method == "PUT" && $0.path.hasSuffix("/light/" + light) }.map(\.body)
        }
        /// How many commands went to lights so far.
        var lightCommands: Int { requests.filter { $0.method == "PUT" && $0.path.contains("/resource/light/") }.count }
        /// The app's own scenes of one room or zone.
        func ownScenes(of group: String) -> [Scene] {
            now.scenes.filter { $0.group == group && ($0.appdata ?? "").hasPrefix("lohd.") }
        }

        func send(method: String, path: String, headers: [String: String], body: Data?, timeout: TimeInterval) async throws -> (status: Int, data: Data) {
            try lock.withLock {
                let json = (body.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]) ?? [:]
                if state.isSilent { throw URLError(.timedOut) }
                state.requests.append(Request(method: method, path: path, body: json, at: ProcessInfo.processInfo.systemUptime))
                let parts = path.split(separator: "/").map(String.init)
                let kind = parts.count > 3 ? parts[3] : ""
                let id = parts.count > 4 ? parts[4] : nil
                switch (method, kind) {
                case ("GET", "light"):
                    return (200, Data(lights().utf8))
                case ("GET", "room"):
                    return (200, Data(Self.rooms.utf8))
                case ("GET", "zone"):
                    return (200, Data(Self.zones.utf8))
                case ("GET", "scene"):
                    let scenes = state.scenes.map { scene -> Scene in
                        guard let old = state.stale[scene.id], old.left > 0 else { return scene }
                        state.stale[scene.id]?.left -= 1
                        var shown = scene
                        shown.appdata = old.mark
                        return shown
                    }
                    return (200, try JSONSerialization.data(withJSONObject: ["errors": [Any](), "data": scenes.map(Self.json)]))
                case ("POST", "scene"):
                    if state.refusesScenes { return (200, Self.refusal) }
                    state.made += 1
                    var scene = Scene(id: "scene-\(state.made)", group: (json["group"] as? [String: String])?["rid"] ?? "")
                    scene.kind = (json["group"] as? [String: String])?["rtype"] ?? ""
                    scene.autoDynamic = json["auto_dynamic"] as? Bool
                    write(json, into: &scene)
                    state.scenes.append(scene)
                    return (200, Data(#"{"errors":[],"data":[{"rid":"\#(scene.id)","rtype":"scene"}]}"#.utf8))
                case ("PUT", "scene"):
                    guard let index = state.scenes.firstIndex(where: { $0.id == id }) else { return (404, Data()) }
                    if state.refusesScenes { return (200, Self.refusal) }
                    if let recall = (json["recall"] as? [String: Any])?["action"] as? String {
                        // A recall together with a change is refused, as a real bridge refuses it.
                        guard json.count == 1 else { return (200, Self.refusal) }
                        state.scenes[index].active = recall
                        for light in state.scenes[index].lights {
                            guard var lamp = state.lamps[light] else { continue }
                            lamp.isOn = true
                            lamp.drifts = recall == "dynamic_palette" && lamp.canDrift
                            state.lamps[light] = lamp
                        }
                        return (200, Data())
                    }
                    if state.refusesMarks, json["metadata"] != nil { return (200, Self.refusal) }
                    // The lights drift on, and the scene no longer says that it plays.
                    var scene = state.scenes[index]
                    scene.active = "inactive"
                    let old = scene.appdata
                    write(json, into: &scene)
                    if state.ignoresMarks { scene.appdata = old }
                    if state.staleReadings > 0 { state.stale[scene.id] = (old, state.staleReadings) }
                    state.scenes[index] = scene
                    return (200, Data())
                case ("DELETE", "scene"):
                    state.scenes.removeAll { $0.id == id }
                    return (200, Data())
                case ("PUT", "light"):
                    guard let id, state.lamps[id] != nil || (id == "l7" && state.hasStrayLight) else { return (404, Data()) }
                    // A command to a light ends the drift in it; one without "on" leaves it on or off.
                    state.lamps[id]?.drifts = false
                    if let on = (json["on"] as? [String: Bool])?["on"] {
                        state.lamps[id]?.isOn = on
                    }
                    return (200, Data())
                default:
                    return (404, Data())
                }
            }
        }

        private func write(_ json: [String: Any], into scene: inout Scene) {
            if let metadata = json["metadata"] as? [String: String] {
                scene.name = metadata["name"] ?? scene.name
                scene.appdata = metadata["appdata"] ?? scene.appdata
            }
            if let actions = json["actions"] as? [[String: Any]] {
                scene.lights = actions.compactMap { ($0["target"] as? [String: String])?["rid"] }
            }
            if let palette = json["palette"] as? [String: Any] {
                scene.colours = (palette["color"] as? [Any])?.count ?? 0
            }
            scene.speed = (json["speed"] as? NSNumber)?.doubleValue ?? scene.speed
        }

        private static let refusal = Data(#"{"errors":[{"description":"the bridge will not have this"}],"data":[]}"#.utf8)

        private static func json(_ scene: Scene) -> [String: Any] {
            var metadata: [String: Any] = ["name": scene.name]
            metadata["appdata"] = scene.appdata
            return [
                "id": scene.id,
                "group": ["rid": scene.group, "rtype": scene.kind],
                "metadata": metadata,
                "status": ["active": scene.active],
                "actions": scene.lights.map { ["target": ["rid": $0, "rtype": "light"], "action": [String: Any]()] as [String: Any] },
            ]
        }

        private func lights() -> String {
            let numbers = state.hasStrayLight ? Array(1...7) : Array(1...6)
            let items = numbers.map { number -> String in
                let lamp = state.lamps["l\(number)"] ?? Lamp()
                let colour = lamp.hasColour ? #""color":{"xy":{"x":0.4,"y":0.4}},"# : ""
                let values = lamp.canDrift ? #"["none","dynamic_palette"]"# : #"["none"]"#
                return """
                {"id":"l\(number)","owner":{"rid":"d\(number)","rtype":"device"},"metadata":{"name":"Light \(number)"},
                 "on":{"on":\(lamp.isOn)},"dimming":{"brightness":\(lamp.brightness)},\(colour)
                 "dynamics":{"status":"\(lamp.drifts ? "dynamic_palette" : "none")","status_values":\(values)}}
                """
            }
            return #"{"errors":[],"data":["# + items.joined(separator: ",") + "]}"
        }

        private static let rooms = """
        {"errors":[],"data":[
          {"id":"living","metadata":{"name":"Living room"},
           "children":[{"rid":"d1","rtype":"device"},{"rid":"d2","rtype":"device"},{"rid":"d3","rtype":"device"}]},
          {"id":"kitchen","metadata":{"name":"Kitchen"},
           "children":[{"rid":"d4","rtype":"device"},{"rid":"d5","rtype":"device"},{"rid":"d6","rtype":"device"}]}
        ]}
        """

        private static let zones = """
        {"errors":[],"data":[
          {"id":"corner","metadata":{"name":"Corner"},"children":[{"rid":"l3","rtype":"light"},{"rid":"l4","rtype":"light"}]}
        ]}
        """
    }

    private var suite = ""
    private var folder: URL!

    override func setUp() async throws {
        suite = "carry-on-\(UUID().uuidString)"
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(suite, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        UserDefaults.standard.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: folder)
    }

    /// What one "device" remembers. Two models made with it are two runs of the app on that device.
    private func storage() -> Storage {
        Storage(defaults: UserDefaults(suiteName: suite)!)
    }

    private static let paired = PairedBridge(id: "test-bridge", host: "bridge.invalid", name: "Test", fingerprint: "")

    /// A model that is connected to `bridge`. The second a bridge needs between two requests about
    /// scenes is cut short, except where a test is about that second.
    private func model(
        on bridge: Bridge, storage: Storage? = nil, groupInterval: TimeInterval = 0.03, offScreen: Bool = false,
        sound: FakeSoundOutput? = nil, prepare: (AppModel) -> Void = { _ in }
    ) async -> AppModel {
        let library = SoundLibrary(directory: folder.appendingPathComponent("Sounds", isDirectory: true))
        let model = AppModel(storage: storage ?? self.storage(), transport: { _ in bridge }, sounds: sound == nil ? nil : library)
        model.soundOutput = sound
        model.groupInterval = groupInterval
        if offScreen {
            model.beginsOffScreen()
        }
        prepare(model)
        await model.adopt(Self.paired)
        return model
    }

    private func show(_ id: String) -> ShowConfig {
        ShowCatalog.show(id: id)!
    }

    /// Waits until `condition` holds, for as long as a loaded machine may need.
    private func wait(_ what: String, for condition: () -> Bool) async {
        for _ in 0..<400 where !condition() {
            try? await Task.sleep(for: .milliseconds(25))
        }
        XCTAssertTrue(condition(), what)
    }

    /// Starts a show and waits until it is in the scene of its place.
    private func play(_ showID: String, in placeID: String, on model: AppModel, _ bridge: Bridge) async {
        let written = bridge.sceneRequests.filter { $0.method != "GET" && !$0.isRecall }.count
        await model.start(show(showID), in: placeID, announce: false)
        await wait("\(showID) is in the scene of \(placeID)") {
            bridge.sceneRequests.filter { $0.method != "GET" && !$0.isRecall }.count > written
        }
        // All the lights of a bridge go into the scenes of several rooms, and a bridge may need asking twice.
        await model.sceneSettled(placeID: placeID)
    }

    /// The app leaves the screen, and whatever that leads to with the bridge is through.
    private func leave(_ model: AppModel) async {
        model.setForeground(false)
        await model.bridgeSettled()
    }

    private func comeBack(_ model: AppModel) async {
        model.setForeground(true)
        await model.bridgeSettled()
    }

    private func mark(of scene: Bridge.Scene?) -> String {
        String((scene?.appdata ?? "").dropFirst("lohd.".count))
    }

    // MARK: - The scene (section 2)

    func testTheFirstShowInARoomMakesTheSceneOnceItsFirstChangesWereSent() async throws {
        let bridge = Bridge()
        let model = await model(on: bridge)
        await play("campfire", in: "kitchen", on: model, bridge)

        let scene = try XCTUnwrap(bridge.ownScenes(of: "kitchen").first)
        XCTAssertEqual(bridge.now.scenes.count, 1, "one scene for the room")
        XCTAssertEqual(scene.name, "Light of Huedot")
        XCTAssertEqual(scene.kind, "room")
        XCTAssertEqual(scene.autoDynamic, false, "it never starts to play by itself")
        XCTAssertTrue(BridgeMark.isMark(mark(of: scene)), scene.appdata ?? "")
        XCTAssertEqual(scene.lights, ["l4", "l5", "l6"], "an action for each light the show drives")
        XCTAssertEqual(scene.colours, ShowCatalog.onTheBridge["campfire"]?.colours.count)
        XCTAssertEqual(scene.speed, 0.855)
        XCTAssertEqual(scene.active, "inactive", "putting the show there hands nothing over")

        // The show never waits for the scene: its lights were told first.
        let requests = bridge.requests
        let firstCommand = try XCTUnwrap(requests.firstIndex { $0.method == "PUT" && $0.path.contains("/resource/light/") })
        let firstScene = try XCTUnwrap(requests.firstIndex(where: \.isAboutScenes))
        XCTAssertLessThan(firstCommand, firstScene, "the show's first changes go out before anything about the scene")
        XCTAssertEqual(bridge.sceneRequests.prefix(2).map(\.method), ["GET", "POST"])
        XCTAssertEqual(bridge.sceneWrites.map(\.method), ["POST"], "the scene is made in one request")
        XCTAssertEqual(model.sessions.map(\.isOnBridge), [false])
        XCTAssertEqual(storage().handOvers, [], "nothing is handed over while the app plays")
        model.stopAll()
    }

    func testASceneThatIsThereIsWrittenAgainWithANewMarkForEveryStart() async throws {
        let bridge = Bridge()
        bridge.change {
            $0.scenes = [
                Bridge.Scene(id: "old", group: "kitchen", name: "Light of Huedot", appdata: "lohd.aaaaaaaaaaa", lights: ["l4"], colours: 2, speed: 0.1),
                Bridge.Scene(id: "relax", group: "kitchen", name: "Relax", lights: ["l4", "l5", "l6"]),
            ]
        }
        let model = await model(on: bridge)
        await play("campfire", in: "kitchen", on: model, bridge)
        let first = try XCTUnwrap(bridge.ownScenes(of: "kitchen").first)
        XCTAssertEqual(bridge.now.scenes.map(\.id), ["old", "relax"], "no second scene is made, and no other scene is touched")
        XCTAssertEqual(first.id, "old")
        XCTAssertNotEqual(first.appdata, "lohd.aaaaaaaaaaa", "the mark is chosen anew")
        XCTAssertEqual(first.lights, ["l4", "l5", "l6"])
        XCTAssertEqual(first.speed, 0.855)

        await play("ocean", in: "kitchen", on: model, bridge)
        let second = try XCTUnwrap(bridge.ownScenes(of: "kitchen").first)
        XCTAssertNotEqual(second.appdata, first.appdata, "each start has its own mark")
        XCTAssertEqual(second.speed, 0.708)
        XCTAssertEqual(bridge.sceneWrites.map(\.method), ["PUT", "PUT"], "one request for each start")
        XCTAssertEqual(bridge.now.scenes.first { $0.id == "relax" }?.appdata, nil)
        model.stopAll()
    }

    func testOfSeveralScenesOfTheAppTheOneWithTheLowestIdIsKept() async throws {
        let bridge = Bridge()
        bridge.change {
            $0.scenes = ["s5", "s2", "s9"].map { Bridge.Scene(id: $0, group: "kitchen", name: "Light of Huedot", appdata: "lohd.aaaaaaaaaaa") } + [
                Bridge.Scene(id: "s1", group: "kitchen", name: "Relax"),
                Bridge.Scene(id: "s0", group: "living", name: "Light of Huedot", appdata: "lohd.bbbbbbbbbbb"),
            ]
        }
        let model = await model(on: bridge)
        await play("campfire", in: "kitchen", on: model, bridge)
        XCTAssertEqual(Set(bridge.now.scenes.map(\.id)), ["s2", "s1", "s0"], "the others of the room are deleted, and nothing else")
        XCTAssertEqual(Set(bridge.sceneRequests.filter { $0.method == "DELETE" }.map(\.target)), ["s5", "s9"])
        XCTAssertEqual(bridge.ownScenes(of: "kitchen").map(\.lights), [["l4", "l5", "l6"]], "the show is in the one that is kept")
        XCTAssertEqual(bridge.now.scenes.first { $0.id == "s0" }?.appdata, "lohd.bbbbbbbbbbb", "the scene of another room is left alone")
        model.stopAll()
    }

    func testAZoneHasASceneOfItsOwn() async throws {
        let bridge = Bridge()
        let model = await model(on: bridge)
        await play("zen", in: "corner", on: model, bridge)
        let scene = try XCTUnwrap(bridge.ownScenes(of: "corner").first)
        XCTAssertEqual(scene.kind, "zone")
        XCTAssertEqual(scene.lights, ["l3", "l4"])
        model.stopAll()
    }

    func testTheShowsOwnSettingsGoIntoTheScene() async throws {
        let bridge = Bridge()
        let model = await model(on: bridge)
        model.setTuning(ShowTuning(speed: 0.5, brightness: 0.5), for: "campfire")
        await play("campfire", in: "kitchen", on: model, bridge)
        XCTAssertEqual(try XCTUnwrap(bridge.ownScenes(of: "kitchen").first?.speed), 0.722, accuracy: 0.001)

        // Changed while the show plays: it is written again when the place is handed over.
        model.setTuning(ShowTuning(speed: 1, brightness: 0.5), for: "campfire")
        await leave(model)
        XCTAssertEqual(try XCTUnwrap(bridge.ownScenes(of: "kitchen").first?.speed), 0.855, accuracy: 0.001)
        XCTAssertEqual(model.sessions.map(\.isOnBridge), [true])
        await model.stopAndSettle()
    }

    func testDisconnectingTheBridgeDeletesTheAppsScenesAndNoOther() async {
        let bridge = Bridge()
        bridge.change { $0.scenes = [Bridge.Scene(id: "relax", group: "kitchen", name: "Relax")] }
        let model = await model(on: bridge)
        await play("campfire", in: "kitchen", on: model, bridge)
        await play("zen", in: "living", on: model, bridge)
        XCTAssertEqual(bridge.now.scenes.count, 3)

        model.disconnectBridge(Self.paired.id)
        await wait("the app's scenes are gone") { bridge.now.scenes.count == 1 }
        XCTAssertEqual(bridge.now.scenes.map(\.id), ["relax"])
        XCTAssertEqual(model.bridges, [])
    }

    // MARK: - Handing over (section 4)

    func testLeavingTheScreenHandsEveryPlaceOverWithOneRecallEach() async throws {
        let bridge = Bridge()
        let storage = storage()
        let model = await model(on: bridge, storage: storage)
        await play("campfire", in: "kitchen", on: model, bridge)
        await play("zen", in: "living", on: model, bridge)
        let started = model.sessions.map(\.startedAt)

        await leave(model)
        let recalls = bridge.recalls
        XCTAssertEqual(recalls.count, 2, "one recall for each place")
        for recall in recalls {
            XCTAssertEqual(recall.method, "PUT")
            XCTAssertEqual(
                recall.body as NSDictionary, ["recall": ["action": "dynamic_palette", "duration": 2_000]] as NSDictionary,
                "the recall and nothing else"
            )
        }
        XCTAssertEqual(Set(recalls.map(\.target)), Set(bridge.now.scenes.map(\.id)))
        XCTAssertEqual(bridge.now.scenes.map(\.active), ["dynamic_palette", "dynamic_palette"])
        XCTAssertEqual(bridge.now.lamps.values.filter(\.drifts).count, 6, "the lights drift by themselves now")

        XCTAssertEqual(model.sessions.map(\.place.localID), ["kitchen", "living"])
        XCTAssertEqual(model.sessions.map(\.isOnBridge), [true, true])
        XCTAssertEqual(model.sessions.map(\.isPaused), [false, false], "a place the bridge has is not paused")
        XCTAssertEqual(model.sessions.map(\.stateWord), ["On the bridge", "On the bridge"])
        XCTAssertEqual(model.sessions.map(\.startedAt), started)
        XCTAssertEqual(model.playback.map(\.isOnBridge), [true, true], "the Lock Screen says so")
        XCTAssertEqual(model.playback.map(\.isPaused), [false, false])
        XCTAssertTrue(model.isPlaying, "a carried place counts as playing")
        XCTAssertEqual(model.carryOnRefusals, [])

        // What the app remembers of them, for a later run.
        let records = storage.handOvers
        XCTAssertEqual(records.map(\.place.localID), ["kitchen", "living"])
        XCTAssertEqual(records.map(\.showID), ["campfire", "zen"])
        XCTAssertEqual(records.map(\.bridgeID), ["test-bridge", "test-bridge"])
        XCTAssertEqual(records.map(\.startedAt), started)
        XCTAssertEqual(records.map(\.mark), [mark(of: bridge.ownScenes(of: "kitchen").first), mark(of: bridge.ownScenes(of: "living").first)])
        XCTAssertEqual(records.map { $0.lights.map(\.id) }, [["l4", "l5", "l6"], ["l1", "l2", "l3"]], "what the lights were before the show")

        // Nothing of the app's reaches the lights any more: a command to a light would end its drift.
        let commands = bridge.lightCommands
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertEqual(bridge.lightCommands, commands)
        XCTAssertEqual(bridge.now.lamps.values.filter(\.drifts).count, 6)
        await model.stopAndSettle()
    }

    func testRequestsAboutScenesKeepToOneASecond() async throws {
        let bridge = Bridge()
        let model = await model(on: bridge, groupInterval: 1)
        await model.start(show("campfire"), in: "kitchen", announce: false)
        await model.start(show("zen"), in: "living", announce: false)
        await leave(model)
        let requests = bridge.sceneRequests
        XCTAssertEqual(requests.first?.method, "GET", "read once")
        XCTAssertEqual(requests.map(\.method).sorted(), ["GET", "POST", "POST", "PUT", "PUT"], "a scene made for each room, a recall for each")
        XCTAssertEqual(requests.filter(\.isRecall).count, 2)
        // A room is handed over as soon as its show is in its scene, whatever the other room waits for.
        for recall in requests.filter(\.isRecall) {
            let scene = try XCTUnwrap(bridge.now.scenes.first { $0.id == recall.target })
            XCTAssertEqual(scene.lights.count, 3, "recalled with the show in it")
        }
        for (earlier, later) in zip(requests, requests.dropFirst()) {
            // Seen where the requests arrive: on a busy machine one can be some hundredths late and the next not.
            XCTAssertGreaterThanOrEqual(later.at - earlier.at, 0.9, "\(earlier.method) and \(later.method) a second apart")
        }
        XCTAssertEqual(model.sessions.map(\.isOnBridge), [true, true])
        await model.stopAndSettle()
    }

    func testAllLightsAreHandedOverAsTheRoomsAndAreTheRoomsFromThenOn() async throws {
        let bridge = Bridge()
        bridge.change { $0.hasStrayLight = true }
        let storage = storage()
        let model = await model(on: bridge, storage: storage)
        XCTAssertEqual(model.groups.first?.localID, "home")
        XCTAssertEqual(model.groups.first?.lightIDs.count, 7)
        await play("rainbow", in: "home", on: model, bridge)
        let started = try XCTUnwrap(model.sessions.first?.startedAt)
        XCTAssertEqual(bridge.now.scenes.map(\.group).sorted(), ["kitchen", "living"], "all lights have no scene of their own: the rooms' are used")
        XCTAssertEqual(Set(bridge.now.scenes.compactMap(\.appdata)).count, 1, "with one mark")
        let before = bridge.commands(to: "l7").count

        await leave(model)
        XCTAssertEqual(bridge.recalls.count, 2, "a recall for each room")
        XCTAssertEqual(model.sessions.map(\.place.localID).sorted(), ["kitchen", "living"], "the place is its rooms now")
        XCTAssertEqual(model.sessions.map(\.show.id), ["rainbow", "rainbow"])
        XCTAssertEqual(model.sessions.map(\.isOnBridge), [true, true])
        XCTAssertEqual(model.sessions.map(\.startedAt), [started, started])
        XCTAssertNil(model.session(in: "home"))
        XCTAssertEqual(storage.handOvers.map(\.place.localID).sorted(), ["kitchen", "living"])
        XCTAssertEqual(Set(storage.handOvers.map(\.mark)).count, 1)
        XCTAssertEqual(storage.handOvers.flatMap { $0.lights.map(\.id) }.sorted(), ["l1", "l2", "l3", "l4", "l5", "l6"])

        // The light that is in no room: nothing would carry it, so it is put back.
        await wait("the light in no room is put back") { bridge.commands(to: "l7").count > before }
        let back = try XCTUnwrap(bridge.commands(to: "l7").last)
        XCTAssertEqual((back["on"] as? [String: Bool])?["on"], true)
        XCTAssertEqual((back["dimming"] as? [String: Double])?["brightness"], 40)

        // Each room stops by itself from now on.
        await model.stopAndSettle(placeID: "kitchen")
        XCTAssertEqual(model.sessions.map(\.place.localID), ["living"])
        XCTAssertEqual(storage.handOvers.map(\.place.localID), ["living"])
        await model.stopAndSettle()
    }

    func testAShowStartedWhileTheAppCannotPlayIsHandedOverAtOnce() async throws {
        let bridge = Bridge()
        let model = await model(on: bridge, offScreen: true)
        XCTAssertFalse(model.playsHere)
        XCTAssertTrue(model.startsWithoutTheApp(showID: "campfire"))
        XCTAssertFalse(model.startsWithoutTheApp(showID: "sound"), "nothing but the app can play the show that listens")

        // As Siri, a shortcut or the watch asks for it.
        let outcome = await model.play(showID: "campfire", placeID: "kitchen")
        XCTAssertEqual(outcome, .started(show: "Campfire", place: "Kitchen", lights: 3))
        XCTAssertEqual(bridge.sceneWrites.map(\.method), ["POST", "PUT"], "put into the scene and recalled before the answer goes out")
        XCTAssertEqual(bridge.recalls.count, 1)
        XCTAssertEqual(model.sessions.map(\.isOnBridge), [true])
        XCTAssertFalse(model.waitsForTheApp(placeID: "kitchen"))
        XCTAssertEqual(bridge.lightCommands, 0, "the app itself sent the lights nothing")
        XCTAssertEqual(bridge.now.lamps.filter { ["l4", "l5", "l6"].contains($0.key) }.values.filter(\.drifts).count, 3)

        // Another show in the same place, still off screen: a new mark, the scene written again.
        let first = bridge.ownScenes(of: "kitchen").first?.appdata
        _ = await model.play(showID: "ocean", placeID: "kitchen")
        XCTAssertNotEqual(bridge.ownScenes(of: "kitchen").first?.appdata, first)
        XCTAssertEqual(bridge.ownScenes(of: "kitchen").first?.speed, 0.708)
        XCTAssertEqual(bridge.recalls.count, 2)
        XCTAssertEqual(model.sessions.map(\.show.id), ["ocean"])
        XCTAssertEqual(model.sessions.map(\.isOnBridge), [true])
        await model.stopAndSettle()
    }

    func testWithTheSwitchOffNothingIsHandedOverAndNoSceneIsTouched() async throws {
        let bridge = Bridge()
        bridge.change { $0.scenes = [Bridge.Scene(id: "old", group: "kitchen", name: "Light of Huedot", appdata: "lohd.aaaaaaaaaaa")] }
        let storage = storage()
        let model = await model(on: bridge, storage: storage)
        XCTAssertTrue(model.carriesOn, "on until the person turns it off")
        model.setCarriesOn(false)
        XCTAssertFalse(storage.carriesOn)
        XCTAssertFalse(model.startsWithoutTheApp)

        await model.start(show("campfire"), in: "kitchen", announce: false)
        await wait("the show plays") { bridge.lightCommands >= 3 }
        let engine = model.session(in: "kitchen")?.engine
        await leave(model)
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(bridge.sceneWrites.count, 0, "no scene is made, written or recalled")
        XCTAssertEqual(model.sessions.map(\.isOnBridge), [false])
        XCTAssertEqual(model.sessions.map(\.isPaused), [true], "the show pauses, as it did before")
        XCTAssertEqual(model.playback.map(\.isPaused), [true])
        XCTAssertEqual(storage.handOvers, [])
        XCTAssertEqual(model.carryOnRefusals, [], "nothing was refused: nothing was asked")

        await comeBack(model)
        await wait("it carries on once the app has looked") { model.sessions.map(\.isPaused) == [false] }
        XCTAssertTrue(model.session(in: "kitchen")?.engine === engine, "and carries on where it was")
        XCTAssertEqual(bridge.now.scenes.map(\.appdata), ["lohd.aaaaaaaaaaa"], "a scene that was made earlier stays as it is")
        model.stopAll()
    }

    func testABridgeThatRefusesKeepsTheShowWithTheAppAndSettingsSaysSo() async throws {
        let bridge = Bridge()
        bridge.change { $0.refusesScenes = true }
        let storage = storage()
        let model = await model(on: bridge, storage: storage)
        await model.start(show("campfire"), in: "kitchen", announce: false)
        await leave(model)
        XCTAssertEqual(bridge.recalls.count, 0)
        XCTAssertEqual(model.sessions.map(\.isOnBridge), [false])
        XCTAssertEqual(model.sessions.map(\.isPaused), [true], "it pauses, as it did before shows went on without the app")
        XCTAssertEqual(model.playback.map(\.isOnBridge), [false], "what was said when the bridge was asked is taken back")
        XCTAssertEqual(model.carryOnRefusals, ["Test"], "Settings names the bridge")
        XCTAssertEqual(storage.refusedBridges, ["test-bridge"])
        XCTAssertEqual(storage.handOvers, [])

        // Back on screen the show carries on where it was; the next time the bridge takes it.
        let engine = model.session(in: "kitchen")?.engine
        await comeBack(model)
        await wait("it carries on once the app has looked") { model.sessions.map(\.isPaused) == [false] }
        XCTAssertTrue(model.session(in: "kitchen")?.engine === engine)
        bridge.change { $0.refusesScenes = false }
        await leave(model)
        XCTAssertEqual(model.sessions.map(\.isOnBridge), [true])
        XCTAssertEqual(model.carryOnRefusals, [], "and Settings no longer says it could not")
        XCTAssertEqual(storage.refusedBridges, [])
        await model.stopAndSettle()
    }

    func testABridgeThatDoesNotAnswerIsNotAskedForEveryPlace() async throws {
        let bridge = Bridge()
        let model = await model(on: bridge)
        await play("campfire", in: "kitchen", on: model, bridge)
        await play("zen", in: "living", on: model, bridge)
        bridge.change { $0.isSilent = true }
        await leave(model)
        XCTAssertEqual(model.sessions.map(\.isOnBridge), [false, false])
        XCTAssertEqual(model.sessions.map(\.isPaused), [true, true])
        XCTAssertEqual(model.carryOnRefusals, ["Test"])
        bridge.change { $0.isSilent = false }
        XCTAssertEqual(bridge.recalls.count, 0)
        model.stopAll()
    }

    func testABridgeThatTakesNoMarkIntoASceneThatExistsStillCarriesTheShow() async throws {
        let bridge = Bridge()
        bridge.change {
            $0.scenes = [Bridge.Scene(id: "old", group: "kitchen", name: "Light of Huedot", appdata: "lohd.aaaaaaaaaaa")]
            $0.refusesMarks = true
        }
        let storage = storage()
        let model = await model(on: bridge, storage: storage)
        await play("campfire", in: "kitchen", on: model, bridge)
        let scene = try XCTUnwrap(bridge.ownScenes(of: "kitchen").first)
        XCTAssertEqual(scene.appdata, "lohd.aaaaaaaaaaa", "the scene keeps the mark it has")
        XCTAssertEqual(scene.speed, 0.855, "and has the show all the same")

        await leave(model)
        XCTAssertEqual(model.sessions.map(\.isOnBridge), [true])
        XCTAssertEqual(storage.handOvers.map(\.mark), ["aaaaaaaaaaa"], "the app remembers the mark the scene really carries")
        await comeBack(model)
        XCTAssertEqual(model.sessions.map(\.isOnBridge), [false], "and so finds its show again")
        XCTAssertEqual(model.sessions.map(\.show.id), ["campfire"])
        model.stopAll()
    }

    // MARK: - A sound that is heard (spec/show-sound.md, section 5)

    private func audioFile() throws -> URL {
        let file = folder.appendingPathComponent("Rain on the roof.wav")
        try SoundLibrary.testTone(seconds: 0.2).write(to: file)
        return file
    }

    func testASoundThatIsHeardKeepsTheAppPlayingAndOneTurnedDownToNothingDoesNot() async throws {
        let bridge = Bridge()
        let output = FakeSoundOutput()
        let model = await model(on: bridge, sound: output)
        _ = await model.setSound(from: try audioFile(), for: "campfire")
        await play("campfire", in: "kitchen", on: model, bridge)
        XCTAssertTrue(output.isSounding)

        await leave(model)
        XCTAssertEqual(bridge.recalls.count, 0, "the sound keeps the app running, so the app plays on itself")
        XCTAssertEqual(model.sessions.map(\.isOnBridge), [false])
        XCTAssertEqual(model.sessions.map(\.isPaused), [false])
        XCTAssertTrue(model.playsHere)
        let commands = bridge.lightCommands
        await wait("the app goes on sending the show") { bridge.lightCommands > commands }

        // Turned down to nothing, still off screen: nothing keeps the app running, and the bridge has it.
        model.setSoundVolume(0, for: "campfire")
        await model.bridgeSettled()
        XCTAssertFalse(output.isSounding)
        XCTAssertEqual(bridge.recalls.count, 1)
        XCTAssertEqual(model.sessions.map(\.isOnBridge), [true])
        await model.stopAndSettle()
    }

    func testAShowWhoseSoundIsAtNothingIsHandedOverLikeAShowWithoutASound() async throws {
        let bridge = Bridge()
        let output = FakeSoundOutput()
        let model = await model(on: bridge, sound: output)
        _ = await model.setSound(from: try audioFile(), for: "campfire")
        model.setSoundVolume(0, for: "campfire")
        await play("campfire", in: "kitchen", on: model, bridge)
        XCTAssertFalse(output.isSounding)

        await leave(model)
        XCTAssertEqual(bridge.recalls.count, 1)
        XCTAssertEqual(model.sessions.map(\.isOnBridge), [true])
        await model.stopAndSettle()
    }

    /// Nearly every show has a sound since the built-in ones come with one: with it heard the app plays
    /// on by itself with the screen locked, and with it silenced the bridge has the show.
    func testABuiltInShowPlaysOnWithItsSoundAndIsTheBridgesWithoutIt() async throws {
        typealias Silencing = (what: String, silence: (AppModel) -> Void, sound: (AppModel) -> Void)
        let ways: [Silencing] = [
            ("the show's switch", { $0.setSoundOn(false, for: "campfire") }, { $0.setSoundOn(true, for: "campfire") }),
            ("the volume", { $0.setSoundVolume(0, for: "campfire") }, { $0.setSoundVolume(0.5, for: "campfire") }),
            ("the switch in Settings", { $0.setPlaysSounds(false) }, { $0.setPlaysSounds(true) }),
        ]
        for way in ways {
            let bridge = Bridge()
            let output = FakeSoundOutput()
            let model = await model(on: bridge, sound: output)
            await play("campfire", in: "kitchen", on: model, bridge)
            XCTAssertEqual(output.played, ["campfire.mp3"], way.what)

            // Heard: the app plays on.
            await leave(model)
            XCTAssertEqual(bridge.recalls.count, 0, way.what)
            XCTAssertEqual(model.sessions.map(\.isOnBridge), [false], way.what)
            XCTAssertTrue(model.playsHere, way.what)

            // Silenced while the app is off screen: the bridge has it from then on.
            way.silence(model)
            await model.bridgeSettled()
            XCTAssertEqual(output.calls.last, .stop, way.what)
            XCTAssertEqual(bridge.recalls.count, 1, way.what)
            XCTAssertEqual(model.sessions.map(\.isOnBridge), [true], way.what)
            // With its sound on again it is still the bridge's: no sound begins off screen.
            way.sound(model)
            await model.bridgeSettled()
            XCTAssertEqual(output.calls.last, .stop, way.what)
            XCTAssertEqual(model.sessions.map(\.isOnBridge), [true], way.what)

            // Taken over, the show plays from its beginning, and so does its sound.
            await comeBack(model)
            XCTAssertEqual(model.sessions.map(\.isOnBridge), [false], way.what)
            XCTAssertEqual(output.played, ["campfire.mp3", "campfire.mp3"], way.what)

            // Silenced on screen, before the app is left.
            way.silence(model)
            XCTAssertEqual(output.calls.last, .stop, way.what)
            XCTAssertEqual(model.sessions.map(\.isPaused), [false], way.what)
            await leave(model)
            XCTAssertEqual(bridge.recalls.count, 2, way.what)
            XCTAssertEqual(model.sessions.map(\.isOnBridge), [true], way.what)

            // And heard again on screen, the app plays on once more when it is left.
            await comeBack(model)
            way.sound(model)
            XCTAssertTrue(output.isSounding, way.what)
            await leave(model)
            XCTAssertEqual(bridge.recalls.count, 2, way.what)
            XCTAssertEqual(model.sessions.map(\.isOnBridge), [false], way.what)
            await model.stopAndSettle()
        }
    }

    func testASoundThatIsHeardInOnePlaceKeepsTheSilentShowsOfTheOthersWithTheApp() async throws {
        let bridge = Bridge()
        let output = FakeSoundOutput()
        let model = await model(on: bridge, sound: output)
        model.setSoundOn(false, for: "zen")
        await play("campfire", in: "kitchen", on: model, bridge)
        await play("zen", in: "living", on: model, bridge)
        await leave(model)
        XCTAssertEqual(bridge.recalls.count, 0)
        // The show that is heard stops: the other one is the bridge's.
        model.stop(placeID: "kitchen")
        await model.bridgeSettled()
        XCTAssertEqual(bridge.recalls.count, 1)
        XCTAssertEqual(model.sessions.map(\.isOnBridge), [true])
        await model.stopAndSettle()
    }

    /// From the watch or Siri, with the app off screen and nothing heard: its sound may not begin there,
    /// so the show is the bridge's at once although it has a sound.
    func testAShowWithASoundThatIsStartedOffScreenIsHandedOverAtOnce() async throws {
        let bridge = Bridge()
        let output = FakeSoundOutput()
        let model = await model(on: bridge, offScreen: true, sound: output)
        XCTAssertFalse(model.playsHere)
        await model.start(show("campfire"), in: "kitchen")
        XCTAssertEqual(output.calls, [])
        XCTAssertEqual(bridge.recalls.count, 1)
        XCTAssertEqual(model.sessions.map(\.isOnBridge), [true])
        await comeBack(model)
        XCTAssertEqual(output.played, ["campfire.mp3"], "on screen the app plays it, with its sound")
        await model.stopAndSettle()
    }

    func testAShowThePersonPausedIsNotHandedOver() async throws {
        let bridge = Bridge()
        let output = FakeSoundOutput()
        let model = await model(on: bridge, sound: output)
        _ = await model.setSound(from: try audioFile(), for: "campfire")
        model.setSoundOn(false, for: "zen")
        await play("campfire", in: "kitchen", on: model, bridge)
        await play("zen", in: "living", on: model, bridge)
        // Paused from the system's controls, which a show with a sound has.
        model.pause(placeID: "kitchen")
        XCTAssertEqual(model.session(in: "kitchen")?.isPaused, true)

        await leave(model)
        XCTAssertEqual(bridge.recalls.map(\.target), [bridge.ownScenes(of: "living").first?.id], "only the place that plays")
        XCTAssertEqual(model.session(in: "kitchen")?.isOnBridge, false)
        XCTAssertEqual(model.session(in: "kitchen")?.isPaused, true, "it stays paused")
        XCTAssertEqual(model.session(in: "living")?.isOnBridge, true)
        await model.stopAndSettle()
    }

    // MARK: - Taking over (section 5)

    /// A show in the kitchen that the bridge carries, with the app off screen.
    private func carriedKitchen(_ bridge: Bridge, storage: Storage? = nil) async -> AppModel {
        let model = await model(on: bridge, storage: storage)
        await play("campfire", in: "kitchen", on: model, bridge)
        await leave(model)
        XCTAssertEqual(model.sessions.map(\.isOnBridge), [true])
        return model
    }

    func testBackOnScreenTheAppAsksTwiceAndPlaysTheShowAgainFromItsBeginning() async throws {
        let bridge = Bridge()
        let storage = storage()
        let model = await carriedKitchen(bridge, storage: storage)
        let started = try XCTUnwrap(model.sessions.first?.startedAt)
        let asked = bridge.requests.count
        let commands = bridge.lightCommands

        await comeBack(model)
        let questions = bridge.requests.dropFirst(asked).filter { $0.method == "GET" }
        XCTAssertEqual(questions.map(\.path), ["/clip/v2/resource/scene", "/clip/v2/resource/light"], "two requests, whatever the number of places")
        let session = try XCTUnwrap(model.session(in: "kitchen"))
        XCTAssertFalse(session.isOnBridge)
        XCTAssertFalse(session.isPaused)
        XCTAssertEqual(session.show.id, "campfire")
        XCTAssertEqual(session.startedAt, started, "it counts as having played all along")
        XCTAssertEqual(session.engine?.isRunning, true)
        XCTAssertEqual(storage.handOvers, [], "the bridge no longer has it")
        await wait("the app sends the show again") { bridge.lightCommands >= commands + 3 }
        XCTAssertEqual(bridge.now.lamps.filter { ["l4", "l5", "l6"].contains($0.key) }.values.filter(\.drifts).count, 0, "each light was told by itself, which ends its drift")

        // The lights are put back to what they were before the show, not to the drift.
        await model.stopAndSettle()
        XCTAssertEqual((bridge.commands(to: "l4").last?["dimming"] as? [String: Double])?["brightness"], 40)
    }

    func testAShowAnotherDevicePutThereEndsTheRecordAndTouchesNothing() async throws {
        let bridge = Bridge()
        let storage = storage()
        let model = await carriedKitchen(bridge, storage: storage)
        bridge.change { $0.scenes[0].appdata = "lohd.zzzzzzzzzzz" }
        let commands = bridge.lightCommands
        let scenes = bridge.sceneRequests.count

        await comeBack(model)
        XCTAssertEqual(model.sessions.count, 0, "the show is over here")
        XCTAssertFalse(model.isPlaying)
        XCTAssertEqual(storage.handOvers, [])
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(bridge.lightCommands, commands, "the lights are the other device's")
        XCTAssertEqual(bridge.sceneRequests.count, scenes + 1, "the scene is read and stays")
        XCTAssertEqual(bridge.now.scenes.count, 1)
    }

    func testARoomThatWasSwitchedOffIsStilledAndStaysOff() async throws {
        let bridge = Bridge()
        let model = await carriedKitchen(bridge)
        bridge.change {
            $0.scenes[0].active = "inactive"
            for light in ["l4", "l5", "l6"] {
                $0.lamps[light]?.isOn = false
            }
        }
        let before = ["l4", "l5", "l6"].map { bridge.commands(to: $0).count }

        await comeBack(model)
        XCTAssertEqual(model.sessions.count, 0)
        await wait("every light that drifts is stilled") {
            ["l4", "l5", "l6"].map { bridge.commands(to: $0).count } == before.map { $0 + 1 }
        }
        for light in ["l4", "l5", "l6"] {
            let still = try XCTUnwrap(bridge.commands(to: light).last)
            XCTAssertNil(still["on"], "\(light) is not switched on or off")
            XCTAssertEqual((still["dimming"] as? [String: Double])?["brightness"], 40, "the brightness it had before the show")
            XCTAssertNotNil(still["color"], "and its colour")
            XCTAssertEqual(bridge.now.lamps[light]?.isOn, false, "it stays off")
            XCTAssertEqual(bridge.now.lamps[light]?.drifts, false, "and would not drift again when it is switched on")
        }
    }

    func testWhenSomeoneChangedOneLightTheOthersAreStilledAndThatOneIsLeft() async throws {
        let bridge = Bridge()
        let model = await carriedKitchen(bridge)
        bridge.change {
            $0.scenes[0].active = "inactive"
            $0.lamps["l5"]?.drifts = false
        }
        let untouched = bridge.commands(to: "l5").count
        let before = ["l4", "l6"].map { bridge.commands(to: $0).count }

        await comeBack(model)
        XCTAssertEqual(model.sessions.count, 0)
        await wait("the lights that still drift are stilled") {
            ["l4", "l6"].map { bridge.commands(to: $0).count } == before.map { $0 + 1 }
        }
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(bridge.commands(to: "l5").count, untouched, "what someone chose is left as it is")
        XCTAssertNil(bridge.commands(to: "l4").last?["on"])
    }

    func testARoomSwitchedOffAndOnAgainStillPlays() async throws {
        let bridge = Bridge()
        let model = await carriedKitchen(bridge)
        // The scene no longer says that it plays, and every light is on and drifts.
        bridge.change { $0.scenes[0].active = "inactive" }
        await comeBack(model)
        XCTAssertEqual(model.sessions.map(\.isOnBridge), [false])
        XCTAssertEqual(model.sessions.map(\.show.id), ["campfire"])
        model.stopAll()
    }

    func testAnotherSceneOfTheRoomThatWasChosenEndsTheShowWithoutACommand() async throws {
        let bridge = Bridge()
        let model = await carriedKitchen(bridge)
        bridge.change {
            $0.scenes[0].active = "inactive"
            for light in ["l4", "l5", "l6"] {
                $0.lamps[light]?.drifts = false
            }
        }
        let commands = bridge.lightCommands
        await comeBack(model)
        XCTAssertEqual(model.sessions.count, 0)
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(bridge.lightCommands, commands)
    }

    func testABridgeThatCannotBeReachedKeepsThePlaceOnTheBridgeAndIsAskedAgain() async throws {
        let bridge = Bridge()
        let storage = storage()
        let model = await carriedKitchen(bridge, storage: storage)
        bridge.change { $0.isSilent = true }
        await comeBack(model)
        XCTAssertEqual(model.sessions.map(\.isOnBridge), [true], "shown as playing on the bridge")
        XCTAssertEqual(storage.handOvers.count, 1, "and still remembered")

        // It answers again: the next time the lights are read, the place is asked about.
        bridge.change { $0.isSilent = false }
        await model.refresh()
        await model.bridgeSettled()
        XCTAssertEqual(model.sessions.map(\.isOnBridge), [false])
        XCTAssertEqual(model.sessions.map(\.show.id), ["campfire"])
        XCTAssertEqual(storage.handOvers, [])
        model.stopAll()
    }

    func testTheNextRunOfTheAppFindsWhatTheBridgeCarriesAndTakesItOver() async throws {
        let bridge = Bridge()
        let storage = storage()
        let first = await carriedKitchen(bridge, storage: storage)
        let started = try XCTUnwrap(first.sessions.first?.startedAt)

        // The system closed the app. Its next run starts off screen, as for the watch or a widget.
        let second = await model(on: bridge, storage: self.storage(), offScreen: true)
        XCTAssertEqual(second.sessions.map(\.place.localID), ["kitchen"])
        XCTAssertEqual(second.sessions.map(\.show.id), ["campfire"])
        XCTAssertEqual(second.sessions.map(\.isOnBridge), [true])
        XCTAssertEqual(second.sessions.map(\.startedAt), [started])
        XCTAssertEqual(second.playback.map(\.isOnBridge), [true])
        XCTAssertNil(second.sessions.first?.engine)
        XCTAssertEqual(bridge.recalls.count, 1, "nothing is handed over twice")

        await comeBack(second)
        XCTAssertEqual(second.sessions.map(\.isOnBridge), [false])
        XCTAssertEqual(second.sessions.map(\.startedAt), [started])
        XCTAssertEqual(second.sessions.first?.engine?.isRunning, true)
        XCTAssertEqual(self.storage().handOvers, [])
        second.stopAll()
    }

    // MARK: - Stop (section 6)

    func testStopOfACarriedPlaceWritesEveryLightAndOnlyThenSwitchesOffTheOneThatWasOff() async throws {
        let bridge = Bridge()
        bridge.change { $0.lamps["l5"]?.isOn = false }
        let storage = storage()
        let model = await carriedKitchen(bridge, storage: storage)
        XCTAssertEqual(bridge.now.lamps["l5"]?.isOn, true, "the show switched it on")
        let before = ["l4", "l5", "l6"].map { bridge.commands(to: $0).count }
        let scenes = bridge.sceneRequests.count

        // As the Stop button of the Lock Screen does it: the answer comes when the lights are back.
        let stopped = await model.stopAndSettle(placeID: "kitchen")
        XCTAssertEqual(stopped, ["Campfire"])
        XCTAssertEqual(model.sessions.count, 0)
        XCTAssertEqual(storage.handOvers, [])
        XCTAssertEqual(["l4", "l5", "l6"].map { bridge.commands(to: $0).count }, [before[0] + 1, before[1] + 2, before[2] + 1])

        for light in ["l4", "l6"] {
            let back = try XCTUnwrap(bridge.commands(to: light).last)
            XCTAssertEqual((back["on"] as? [String: Bool])?["on"], true)
            XCTAssertEqual((back["dimming"] as? [String: Double])?["brightness"], 40)
            XCTAssertNotNil(back["color"])
        }
        let off = bridge.commands(to: "l5").suffix(2)
        let written = try XCTUnwrap(off.first)
        XCTAssertNil(written["on"], "first its colour and brightness, which is what ends the drift")
        XCTAssertEqual((written["dimming"] as? [String: Double])?["brightness"], 40)
        XCTAssertNotNil(written["color"])
        XCTAssertEqual(off.last as NSDictionary?, ["on": ["on": false]] as NSDictionary, "and only then is it switched off")
        XCTAssertEqual(bridge.now.lamps["l5"]?.isOn, false)
        XCTAssertEqual(bridge.now.lamps.values.filter(\.drifts).count, 0, "no light drifts on")
        XCTAssertEqual(bridge.sceneRequests.count, scenes, "nothing is asked of the scene")
    }

    func testStopOfACarriedPlaceWithoutPuttingBackLetsTheSceneStand() async throws {
        let bridge = Bridge()
        let model = await carriedKitchen(bridge)
        model.setRestoreOnStop(false)
        let commands = bridge.lightCommands

        await model.stopAndSettle(placeID: "kitchen")
        XCTAssertEqual(model.sessions.count, 0)
        let last = try XCTUnwrap(bridge.sceneRequests.last)
        XCTAssertEqual(last.body as NSDictionary, ["recall": ["action": "static"]] as NSDictionary)
        XCTAssertEqual(last.target, bridge.ownScenes(of: "kitchen").first?.id)
        XCTAssertEqual(bridge.now.scenes.map(\.active), ["static"])
        XCTAssertEqual(bridge.now.lamps.values.filter(\.drifts).count, 0, "the drift ends and the lights keep the show's colours")
        XCTAssertEqual(bridge.lightCommands, commands, "no light is told anything")
    }

    func testTheStopButtonOfTheLockScreenStopsWhatAnEarlierRunHandedOver() async throws {
        let bridge = Bridge()
        bridge.change { $0.lamps["l6"]?.isOn = false }
        let storage = storage()
        _ = await carriedKitchen(bridge, storage: storage)

        // The system starts the app in the background for the button; nothing is on its screen.
        let second = await model(on: bridge, storage: self.storage(), offScreen: true)
        XCTAssertEqual(second.sessions.map(\.isOnBridge), [true])
        let stopped = await second.stopAndSettle()
        XCTAssertEqual(stopped, ["Campfire"])
        XCTAssertEqual(second.sessions.count, 0)
        XCTAssertEqual(self.storage().handOvers, [])
        XCTAssertEqual(bridge.now.lamps.values.filter(\.drifts).count, 0)
        XCTAssertEqual(bridge.now.lamps["l6"]?.isOn, false, "what it remembered of the lights is what it puts back")
        XCTAssertEqual(bridge.now.lamps["l4"]?.isOn, true)
        XCTAssertEqual(bridge.commands(to: "l6").last as NSDictionary?, ["on": ["on": false]] as NSDictionary)
    }

    func testAnotherShowInACarriedPlaceTakesTheLightsFromTheDrift() async throws {
        let bridge = Bridge()
        let model = await carriedKitchen(bridge)
        await comeBackWithoutAsking(model, bridge)
        // The corner shares l4 with the kitchen: the kitchen's show stops, l5 and l6 are put back.
        await model.start(show("zen"), in: "corner", announce: false)
        await model.bridgeSettled()
        await wait("the lights are told") { bridge.now.lamps.values.filter(\.drifts).count == 0 }
        XCTAssertEqual(model.sessions.map(\.place.localID), ["corner"])
        XCTAssertEqual(model.sessions.map(\.isOnBridge), [false])
        model.stopAll()
    }

    /// The app is on screen again while the bridge does not answer, so the place stays carried.
    private func comeBackWithoutAsking(_ model: AppModel, _ bridge: Bridge) async {
        bridge.change { $0.isSilent = true }
        await comeBack(model)
        bridge.change { $0.isSilent = false }
        XCTAssertEqual(model.sessions.map(\.isOnBridge), [true])
    }

    // MARK: - A Mac (section 4)

    func testQuittingHandsOverWhatTheBridgeCanCarryAndWaitsForIt() async throws {
        let bridge = Bridge()
        let storage = storage()
        let model = await model(on: bridge, storage: storage)
        await play("campfire", in: "kitchen", on: model, bridge)
        await play("zen", in: "living", on: model, bridge)
        let commands = bridge.lightCommands

        await model.quit()
        XCTAssertEqual(bridge.recalls.count, 2)
        XCTAssertEqual(model.sessions.map(\.isOnBridge), [true, true])
        XCTAssertEqual(storage.handOvers.count, 2, "the next start of the app takes them over")
        XCTAssertEqual(bridge.lightCommands, commands, "no light is put back: the shows go on")
        XCTAssertEqual(bridge.now.lamps.values.filter(\.drifts).count, 6)
    }

    func testQuittingWithTheSwitchOffStopsTheShowsAndPutsTheLightsBack() async throws {
        let bridge = Bridge()
        let model = await model(on: bridge)
        model.setCarriesOn(false)
        await model.start(show("campfire"), in: "kitchen", announce: false)
        await wait("the show plays") { bridge.lightCommands >= 3 }

        await model.quit()
        XCTAssertEqual(model.sessions.count, 0)
        XCTAssertEqual(bridge.sceneWrites.count, 0)
        for light in ["l4", "l5", "l6"] {
            let back = try XCTUnwrap(bridge.commands(to: light).last)
            XCTAssertEqual((back["dimming"] as? [String: Double])?["brightness"], 40, "\(light) is as it was before the show")
            XCTAssertEqual((back["dynamics"] as? [String: Int])?["duration"], 400)
        }
    }

    func testQuittingStopsAShowTheBridgeDoesNotTake() async throws {
        let bridge = Bridge()
        bridge.change { $0.refusesScenes = true }
        let model = await model(on: bridge)
        await model.start(show("campfire"), in: "kitchen", announce: false)
        await wait("the show plays") { bridge.lightCommands >= 3 }
        await model.quit()
        XCTAssertEqual(model.sessions.count, 0, "it stops, as quitting always stopped it")
        XCTAssertEqual((bridge.commands(to: "l4").last?["dimming"] as? [String: Double])?["brightness"], 40)
        XCTAssertEqual(model.carryOnRefusals, ["Test"])
    }

    func testQuittingNeverWaitsLongerThanItsBound() {
        XCTAssertEqual(AppModel.quitBound(places: 0), 3)
        XCTAssertEqual(AppModel.quitBound(places: 1), 4)
        XCTAssertEqual(AppModel.quitBound(places: 3), 6)
        XCTAssertEqual(AppModel.quitBound(places: 40), 8)
    }

    func testAMacThatSleepsHandsOverAndTakesOverWhenItWakes() async throws {
        let bridge = Bridge()
        let model = await model(on: bridge)
        await play("campfire", in: "kitchen", on: model, bridge)
        model.setAsleep(true)
        await model.bridgeSettled()
        XCTAssertEqual(bridge.recalls.count, 1)
        XCTAssertEqual(model.sessions.map(\.isOnBridge), [true])

        model.setAsleep(false)
        await model.bridgeSettled()
        XCTAssertEqual(model.sessions.map(\.isOnBridge), [false])
        XCTAssertEqual(model.sessions.first?.engine?.isRunning, true)
        model.stopAll()
    }

    // MARK: - Demo mode (section 6)

    func testInDemoModeAShowThatPlayedWhenTheAppWasLeftPlaysAgainWhenItIsBack() async throws {
        let first = AppModel(storage: storage())
        first.enterDemo()
        await first.start(show("campfire"), in: DemoPlace.kitchen.groupID, announce: false)
        let engine = first.sessions.first?.engine
        first.setForeground(false)
        XCTAssertEqual(first.sessions.map(\.isOnBridge), [false], "no bridge carries anything there")
        XCTAssertEqual(first.sessions.map(\.isPaused), [true])
        XCTAssertEqual(storage().handOvers.map(\.bridgeID), [HandOver.demo])
        XCTAssertEqual(storage().handOvers.map(\.showID), ["campfire"])

        // Back in the same run: from its beginning.
        first.setForeground(true)
        await first.bridgeSettled()
        XCTAssertEqual(first.sessions.map(\.isPaused), [false])
        XCTAssertFalse(first.sessions.first?.engine === engine, "it plays again from its beginning")
        XCTAssertEqual(storage().handOvers, [])

        // And in the next run of the app.
        first.setForeground(false)
        let second = AppModel(storage: storage())
        await second.bootstrap()
        await second.bridgeSettled()
        XCTAssertTrue(second.isDemo)
        XCTAssertEqual(second.sessions.map(\.show.id), ["campfire"])
        XCTAssertEqual(second.sessions.map(\.place.localID), [DemoPlace.kitchen.groupID])
        XCTAssertEqual(second.sessions.map(\.isOnBridge), [false])
        XCTAssertEqual(second.sessions.first?.engine?.isRunning, true)
        second.stopAll()
        XCTAssertEqual(storage().handOvers, [])
    }

    func testInDemoModeWithTheSwitchOffAShowPausesAndCarriesOnWhereItWas() async {
        let model = AppModel(storage: storage())
        model.enterDemo()
        model.setCarriesOn(false)
        await model.start(show("campfire"), announce: false)
        let engine = model.sessions.first?.engine
        model.setForeground(false)
        XCTAssertEqual(model.sessions.map(\.isPaused), [true])
        XCTAssertEqual(storage().handOvers, [])
        model.setForeground(true)
        await model.bridgeSettled()
        XCTAssertTrue(model.sessions.first?.engine === engine)
        model.stopAll()
    }

    #if DEBUG
    func testACarriedPlaceAndARefusalCanBeShownInDemoModeForTheAppsPictures() async {
        let model = AppModel(storage: storage())
        model.enterDemo()
        await model.start(show("aurora"), announce: false)
        model.showAsCarried(showID: "campfire", in: DemoPlace.kitchen.groupID)
        XCTAssertEqual(model.sessions.map(\.isOnBridge), [false, true])
        XCTAssertEqual(model.session(in: DemoPlace.kitchen.groupID)?.stateWord, "On the bridge")
        XCTAssertEqual(model.playback.map(\.isOnBridge), [false, true])
        XCTAssertEqual(model.playingWord(showID: "campfire"), "On the bridge")
        XCTAssertEqual(model.playingWord(showID: "aurora"), "Playing")
        XCTAssertNil(model.playingWord(showID: "zen"))
        model.setForeground(false)
        model.setForeground(true)
        await model.bridgeSettled()
        XCTAssertEqual(model.session(in: DemoPlace.kitchen.groupID)?.isOnBridge, true, "it stays as it is shown")
        XCTAssertEqual(storage().handOvers.filter { $0.place.id == DemoPlace.kitchen.groupID }, [], "and is not remembered")

        XCTAssertEqual(model.carryOnRefusals, [])
        model.showCarryOnRefused()
        XCTAssertEqual(model.carryOnRefusals, [L10n.hueBridge])
        model.stop(placeID: DemoPlace.kitchen.groupID)
        XCTAssertNil(model.session(in: DemoPlace.kitchen.groupID))
        model.stopAll()
    }
    #endif
}
