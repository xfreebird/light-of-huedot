import XCTest
@testable import LightOfDot

/// Several places playing at once, as the app does it (spec/rooms.md): in demo mode, and against a bridge
/// that is not there.
@MainActor
final class PlacesTests: XCTestCase {
    /// A bridge with two rooms of three lights each, a zone that has one light of each, and the whole
    /// home. No place has a group, so every command is for one light and shows up under its id.
    private final class FakeBridge: HueHTTP, @unchecked Sendable {
        private let lock = NSLock()
        private var reads = 0
        private var sent: [(path: String, body: [String: Any])] = []
        private var failing = false

        /// How bright the bridge says every light is. Each read of the lights says ten more than the one
        /// before, so that a record can be told from a later reading.
        static func brightness(atRead read: Int) -> Double { Double(read * 10) }

        var lightReads: Int { lock.withLock { reads } }

        /// The lights that were sent a command, in order.
        var commanded: [String] {
            lock.withLock { sent.map { String($0.path.split(separator: "/").last ?? "") } }
        }

        /// The brightness each light was last sent.
        var lastBrightness: [String: Double] {
            lock.withLock {
                var result: [String: Double] = [:]
                for entry in sent {
                    if let level = (entry.body["dimming"] as? [String: Any])?["brightness"] as? Double {
                        result[String(entry.path.split(separator: "/").last ?? "")] = level
                    }
                }
                return result
            }
        }

        func fail(_ value: Bool) { lock.withLock { failing = value } }

        func send(method: String, path: String, headers: [String: String], body: Data?, timeout: TimeInterval) async throws -> (status: Int, data: Data) {
            try lock.withLock {
                if method == "PUT" {
                    if failing { throw URLError(.timedOut) }
                    let json = body.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]
                    sent.append((path, json ?? [:]))
                    return (200, Data())
                }
                switch path {
                case "/clip/v2/resource/light":
                    reads += 1
                    return (200, Data(Self.lights(brightness: Self.brightness(atRead: reads)).utf8))
                case "/clip/v2/resource/room":
                    return (200, Data(Self.rooms.utf8))
                case "/clip/v2/resource/zone":
                    return (200, Data(Self.zones.utf8))
                default:
                    return (404, Data())
                }
            }
        }

        private static func lights(brightness: Double) -> String {
            let items = (1...6).map { number in
                """
                {"id":"l\(number)","owner":{"rid":"d\(number)","rtype":"device"},"metadata":{"name":"Light \(number)"},
                 "on":{"on":true},"dimming":{"brightness":\(brightness)},"color":{"xy":{"x":0.4,"y":0.4}}}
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

    private func storage() -> Storage {
        Storage(defaults: UserDefaults(suiteName: "places-\(UUID().uuidString)")!)
    }

    private func demoModel() -> AppModel {
        let model = AppModel(storage: storage())
        model.enterDemo()
        return model
    }

    /// A model that is connected to `bridge`.
    private func model(on bridge: FakeBridge) async -> AppModel {
        let model = AppModel(storage: storage(), transport: { _ in bridge })
        await model.adopt(PairedBridge(id: "test-bridge", host: "bridge.invalid", name: "Test", fingerprint: ""))
        return model
    }

    private func show(_ id: String) -> ShowConfig {
        ShowCatalog.show(id: id)!
    }

    private func keys(_ lights: [String]) -> Set<String> {
        Set(lights.map { "light/" + $0 })
    }

    /// Waits until `condition` holds, for as long as a loaded machine may need.
    private func wait(_ what: String, for condition: () -> Bool) async {
        for _ in 0..<400 where !condition() {
            try? await Task.sleep(for: .milliseconds(25))
        }
        XCTAssertTrue(condition(), what)
    }

    // MARK: - Demo mode

    func testDemoModeHasThreePlacesThatShareNoDot() {
        let model = demoModel()
        XCTAssertEqual(model.groups.map(\.localID), ["demo", "demo-kitchen", "demo-bedroom"])
        XCTAssertEqual(model.groups.map(\.name), ["Demo room", "Demo kitchen", "Demo bedroom"])
        XCTAssertEqual(model.groups.map(\.lightIDs.count), [6, 4, 3])
        let dots = model.groups.flatMap(\.lightIDs)
        XCTAssertEqual(Set(dots).count, 13, "they share no dots")
        XCTAssertEqual(model.lights.count, 13)
        XCTAssertEqual(model.selectedGroup?.localID, "demo", "the demo room, as before")
        XCTAssertEqual(model.targetLights.count, AppModel.demoDotCount)
        XCTAssertTrue(model.hasSeveralPlaces)
    }

    func testWhatADemoArgumentSaysPlaysWhere() {
        let plays = DemoPlace.plays(from: "kitchen=campfire, Bedroom = ocean,hall=zen,room=,=aurora,nonsense")
        XCTAssertEqual(plays.map(\.place), [.kitchen, .bedroom])
        XCTAssertEqual(plays.map(\.showID), ["campfire", "ocean"])
        XCTAssertEqual(DemoPlace.plays(from: "").count, 0)
        XCTAssertEqual(DemoPlace.allCases.map(\.groupID), ["demo", "demo-kitchen", "demo-bedroom"])
    }

    func testEachPlaceHasItsOwnShowItsOwnStartAndItsOwnStage() async {
        let model = demoModel()
        await model.start(show("aurora"))
        await model.start(show("ocean"), in: DemoPlace.kitchen.groupID)
        await model.start(show("campfire"), in: DemoPlace.bedroom.groupID)

        XCTAssertEqual(model.sessions.map(\.place.localID), ["demo", "demo-kitchen", "demo-bedroom"])
        XCTAssertEqual(model.sessions.map(\.show.id), ["aurora", "ocean", "campfire"])
        XCTAssertEqual(model.sessions.map { $0.engine?.dots.count }, [6, 4, 3])
        XCTAssertTrue(model.isPlaying(showID: "ocean"))
        XCTAssertFalse(model.isPlaying(showID: "zen"))
        let starts = model.sessions.map(\.startedAt)
        XCTAssertEqual(starts, starts.sorted())

        // The screens act on the current place.
        XCTAssertEqual(model.activeShowID, "aurora")
        model.select(groupID: DemoPlace.bedroom.groupID)
        XCTAssertEqual(model.activeShowID, "campfire")
        XCTAssertEqual(model.engine?.dots.count, 3)
        XCTAssertEqual(model.sessions.count, 3, "choosing another place never stops anything")
        model.stopAll()
    }

    func testStartingWhereAShowPlaysReplacesItThere() async {
        let model = demoModel()
        await model.start(show("aurora"))
        await model.start(show("ocean"), in: DemoPlace.kitchen.groupID)
        let first = model.session(in: "demo")?.engine
        await model.start(show("zen"))
        XCTAssertEqual(model.sessions.map(\.show.id), ["ocean", "zen"])
        XCTAssertEqual(first?.isRunning, false, "the show that played there has ended")
        XCTAssertEqual(model.session(in: "demo")?.engine?.isRunning, true)
        model.stopAll()
    }

    func testStopEndsOnePlaceAndStopAllEndsEveryOne() async {
        let model = demoModel()
        await model.start(show("aurora"))
        await model.start(show("ocean"), in: DemoPlace.kitchen.groupID)
        let kitchen = model.session(in: DemoPlace.kitchen.groupID)?.engine

        model.stop(placeID: "demo")
        XCTAssertEqual(model.sessions.map(\.place.localID), ["demo-kitchen"])
        XCTAssertEqual(kitchen?.isRunning, true)
        XCTAssertNil(model.activeShowID)
        model.stop(placeID: "demo")
        XCTAssertEqual(model.sessions.count, 1)

        await model.start(show("zen"), in: DemoPlace.bedroom.groupID)
        model.stopAll()
        XCTAssertFalse(model.isPlaying)
        XCTAssertEqual(kitchen?.isRunning, false)
    }

    func testAShowPlaysWithTheSameSpeedAndBrightnessInEveryPlace() async {
        let model = demoModel()
        await model.start(show("aurora"))
        await model.start(show("aurora"), in: DemoPlace.kitchen.groupID)
        await model.start(show("ocean"), in: DemoPlace.bedroom.groupID)
        model.setTuning(ShowTuning(speed: 1.5, brightness: 0.4), for: "aurora")
        XCTAssertEqual(model.sessions.map { $0.engine?.speed }, [1.5, 1.5, 1])
        XCTAssertEqual(model.sessions.map { $0.engine?.brightness }, [0.4, 0.4, 1])
        model.stopAll()
    }

    func testEveryShowPacesItselfByTheLightsOfAllPlayingPlaces() async {
        let model = demoModel()
        await model.start(show("aurora"))
        XCTAssertEqual(model.sessions.map { $0.engine?.drivenLights }, [6])
        await model.start(show("ocean"), in: DemoPlace.kitchen.groupID)
        XCTAssertEqual(model.sessions.map { $0.engine?.drivenLights }, [10, 10])
        await model.start(show("zen"), in: DemoPlace.bedroom.groupID)
        XCTAssertEqual(model.sessions.map { $0.engine?.drivenLights }, [13, 13, 13])
        model.stop(placeID: "demo")
        XCTAssertEqual(model.sessions.map { $0.engine?.drivenLights }, [7, 7], "the others are reached more often again")
        model.stopAll()
    }

    func testEveryPlaceIsHeldWhileTheAppIsNotInFrontAndCarriesOnAfterwards() async {
        let model = demoModel()
        await model.start(show("aurora"))
        await model.start(show("ocean"), in: DemoPlace.kitchen.groupID)
        model.setForeground(false)
        XCTAssertEqual(model.sessions.map(\.isPaused), [true, true])
        // A show that is started while the app is not in front waits too.
        await model.start(show("zen"), in: DemoPlace.bedroom.groupID)
        XCTAssertEqual(model.sessions.map(\.isPaused), [true, true, true])
        model.setForeground(true)
        XCTAssertEqual(model.sessions.map(\.isPaused), [false, false, false])
        model.stopAll()
    }

    func testAChangedOrDeletedShowStopsWhereverItPlays() async {
        let model = demoModel()
        let own = model.save(CustomShow(id: CustomShow.idPrefix + "evening", name: "Evening", steps: CustomShow.starterSteps))
        await model.start(own.config)
        await model.start(own.config, in: DemoPlace.kitchen.groupID)
        await model.start(show("ocean"), in: DemoPlace.bedroom.groupID)
        model.deleteCustomShow(id: own.id)
        XCTAssertEqual(model.sessions.map(\.show.id), ["ocean"])
        model.stopAll()
    }

    func testLeavingDemoModeStopsAll() async {
        let model = demoModel()
        await model.start(show("aurora"))
        await model.start(show("ocean"), in: DemoPlace.kitchen.groupID)
        model.leaveDemo()
        XCTAssertFalse(model.isPlaying)
        XCTAssertEqual(model.playback, [])
    }

    func testAPlaceThatIsNotThereStartsNothing() async {
        let model = demoModel()
        await model.start(show("aurora"), in: "elsewhere")
        XCTAssertFalse(model.isPlaying)
    }

    // MARK: - One room

    func testWithOneRoomThereIsNothingToTellApart() async {
        let model = AppModel(storage: storage(), transport: { _ in OneRoom() })
        await model.adopt(PairedBridge(id: "test-bridge", host: "bridge.invalid", name: "Test", fingerprint: ""))
        XCTAssertEqual(model.groups.map(\.localID), ["home", "den"], "the whole home repeats the one room")
        XCTAssertFalse(model.hasSeveralPlaces)
    }

    private final class OneRoom: HueHTTP, @unchecked Sendable {
        func send(method: String, path: String, headers: [String: String], body: Data?, timeout: TimeInterval) async throws -> (status: Int, data: Data) {
            switch path {
            case "/clip/v2/resource/light":
                return (200, Data(#"{"errors":[],"data":[{"id":"l1","owner":{"rid":"d1","rtype":"device"},"metadata":{"name":"Lamp"},"on":{"on":true},"dimming":{"brightness":50}}]}"#.utf8))
            case "/clip/v2/resource/room":
                return (200, Data(#"{"errors":[],"data":[{"id":"den","metadata":{"name":"Den"},"children":[{"rid":"d1","rtype":"device"}]}]}"#.utf8))
            case "/clip/v2/resource/zone":
                return (200, Data(#"{"errors":[],"data":[]}"#.utf8))
            default:
                return (method == "PUT" ? 200 : 404, Data())
            }
        }
    }

    // MARK: - On a bridge

    func testTheBridgesPlacesAreToldApart() async {
        let bridge = FakeBridge()
        let model = await model(on: bridge)
        XCTAssertEqual(model.groups.map(\.localID), ["home", "kitchen", "living", "corner"])
        XCTAssertTrue(model.hasSeveralPlaces)
        XCTAssertEqual(model.selectedGroup?.localID, "kitchen", "the first room")
    }

    func testTwoRoomsPlayAtOnceAndEachIsPutBackAsItWas() async {
        let bridge = FakeBridge()
        let model = await model(on: bridge)
        let readsBefore = bridge.lightReads

        await model.start(show("aurora"), in: "living")
        await model.start(show("ocean"), in: "kitchen")
        XCTAssertEqual(model.sessions.map(\.place.localID), ["living", "kitchen"])
        XCTAssertEqual(bridge.lightReads, readsBefore + 2, "each place's lights are recorded when its first show starts")
        XCTAssertEqual(Set(model.board.records.keys.map(PlaceID.local)), ["l1", "l2", "l3", "l4", "l5", "l6"])

        // Replacing the show keeps the record: the lights are not read again.
        await model.start(show("zen"), in: "living")
        XCTAssertEqual(bridge.lightReads, readsBefore + 2)

        let living = FakeBridge.brightness(atRead: readsBefore + 1), kitchen = FakeBridge.brightness(atRead: readsBefore + 2)
        _ = await model.stopAndSettle(placeID: "living")
        XCTAssertEqual(model.sessions.map(\.place.localID), ["kitchen"], "the kitchen plays on")
        for id in ["l1", "l2", "l3"] {
            XCTAssertEqual(bridge.lastBrightness[id], living, "\(id) is back as it was before its show")
        }
        _ = await model.stopAndSettle()
        for id in ["l4", "l5", "l6"] {
            XCTAssertEqual(bridge.lastBrightness[id], kitchen, "\(id) is back as it was before its show")
        }
        XCTAssertTrue(model.board.records.isEmpty)
    }

    func testAPlaceThatSharesALightStopsTheOthersFirstAndTheRecordMoves() async {
        let bridge = FakeBridge()
        let model = await model(on: bridge)
        let readsBefore = bridge.lightReads
        await model.start(show("aurora"), in: "living")
        await model.start(show("ocean"), in: "kitchen")
        let living = FakeBridge.brightness(atRead: readsBefore + 1), kitchen = FakeBridge.brightness(atRead: readsBefore + 2)

        // The corner has l3 of the living room and l4 of the kitchen: both rooms stop.
        await model.start(show("campfire"), in: "corner")
        XCTAssertEqual(model.sessions.map(\.place.localID), ["corner"])
        XCTAssertEqual(model.sessions.first?.place.lightIDs, ["l3", "l4"])
        XCTAssertEqual(bridge.lightReads, readsBefore + 2, "the lights it took have their record already")
        XCTAssertEqual(Set(model.board.records.keys.map(PlaceID.local)), ["l3", "l4"], "the record moved to the new place")

        // The lights the corner did not take are put back, while the corner plays.
        await wait("the other lights were not put back") {
            ["l1", "l2"].allSatisfy { bridge.lastBrightness[$0] == living } && ["l5", "l6"].allSatisfy { bridge.lastBrightness[$0] == kitchen }
        }
        XCTAssertTrue(model.isPlaying)

        // Stopping there puts the lights it took back to what they were before any show.
        _ = await model.stopAndSettle()
        XCTAssertEqual(bridge.lastBrightness["l3"], living)
        XCTAssertEqual(bridge.lastBrightness["l4"], kitchen)
    }

    func testStoppingAPlaceDropsOnlyItsWaitingCommands() async {
        let bridge = FakeBridge()
        let model = await model(on: bridge)
        model.setRestoreOnStop(false)
        await model.start(show("aurora"), in: "living")
        await model.start(show("ocean"), in: "kitchen")
        let living = keys(["l1", "l2", "l3"]), kitchen = keys(["l4", "l5", "l6"])
        await wait("commands of both places never waited at the same time") {
            let waiting = Set(model.waitingCommandKeys)
            return !waiting.isDisjoint(with: living) && !waiting.isDisjoint(with: kitchen)
        }

        let before = model.waitingCommandKeys
        model.stop(placeID: "living")
        let after = model.waitingCommandKeys
        XCTAssertEqual(after, before.filter { !living.contains($0) }, "the kitchen's commands stay in line, in their order")
        XCTAssertFalse(after.isEmpty)
        model.stopAll()
        XCTAssertEqual(model.waitingCommandKeys, [], "nothing is put back, so nothing waits")
    }

    func testStartingInAPlaceDropsOnlyItsWaitingCommands() async {
        let bridge = FakeBridge()
        let model = await model(on: bridge)
        await model.start(show("aurora"), in: "living")
        await model.start(show("ocean"), in: "kitchen")
        let living = keys(["l1", "l2", "l3"]), kitchen = keys(["l4", "l5", "l6"])
        await wait("commands of both places never waited at the same time") {
            let waiting = Set(model.waitingCommandKeys)
            return !waiting.isDisjoint(with: living) && !waiting.isDisjoint(with: kitchen)
        }

        // Another show in the living room: what waited for its lights is for a show that is gone.
        let before = model.waitingCommandKeys
        await model.start(show("zen"), in: "living")
        let after = model.waitingCommandKeys
        XCTAssertEqual(after.filter { kitchen.contains($0) }, before.filter { kitchen.contains($0) }, "the kitchen's commands stay in line, in their order")
        XCTAssertEqual(Array(after.prefix(before.filter { kitchen.contains($0) }.count)), before.filter { kitchen.contains($0) }, "and ahead of the new show's")
        XCTAssertEqual(model.sessions.map(\.show.id), ["ocean", "zen"])
        _ = await model.stopAndSettle()
        XCTAssertEqual(model.waitingCommandKeys, [])
    }

    func testStoppingOnePlaceQueuesItsLightsBehindWhatWaitsForTheOthers() async {
        let bridge = FakeBridge()
        let model = await model(on: bridge)
        await model.start(show("aurora"), in: "living")
        await model.start(show("ocean"), in: "kitchen")
        let kitchen = keys(["l4", "l5", "l6"])
        await wait("no command of the kitchen ever waited") {
            !Set(model.waitingCommandKeys).isDisjoint(with: kitchen)
        }
        let before = model.waitingCommandKeys.filter { kitchen.contains($0) }
        model.stop(placeID: "living")
        let after = model.waitingCommandKeys
        // Stopping also sends what has become due by then, from the front of the line; the rest waits in its order.
        let stillWaiting = after.filter { kitchen.contains($0) }
        XCTAssertEqual(stillWaiting, Array(before.suffix(stillWaiting.count)), "the kitchen keeps its turn")
        XCTAssertEqual(Array(after.prefix(stillWaiting.count)), stillWaiting, "ahead of the living room")
        let putBack = ["light/l1", "light/l2", "light/l3"]
        let living = Array(after.dropFirst(stillWaiting.count))
        XCTAssertEqual(living, Array(putBack.suffix(living.count)), "then the living room is put back")
        XCTAssertTrue(stillWaiting.isEmpty || living == putBack, "none of it before the kitchen's are through")
        _ = await model.stopAndSettle()
    }

    func testWhenTheBridgeCannotBeReachedEveryShowStops() async {
        let bridge = FakeBridge()
        let model = await model(on: bridge)
        await model.start(show("aurora"), in: "living")
        await model.start(show("ocean"), in: "kitchen")
        XCTAssertEqual(model.sessions.count, 2)
        bridge.fail(true)
        await wait("the shows went on although the bridge was gone") { !model.isPlaying }
        XCTAssertEqual(model.connectionError, L10n.errorBridgeLost)
        XCTAssertEqual(model.playback, [])
        XCTAssertEqual(model.waitingCommandKeys, [])
        XCTAssertTrue(model.board.records.isEmpty)
    }

    func testARequestNamesAPlaceOfTheBridgeOrIsRefused() async {
        let bridge = FakeBridge()
        let model = await model(on: bridge)
        let started = await model.play(showID: "aurora", placeID: "living")
        XCTAssertEqual(started, .started(show: "Aurora", place: "Living room", lights: 3))
        XCTAssertEqual(model.selectedGroup?.localID, "living")
        let refused = await model.play(showID: "ocean", placeID: "attic")
        XCTAssertEqual(refused, .unknownPlace)
        XCTAssertEqual(model.sessions.map(\.show.id), ["aurora"], "nothing started anywhere else, nothing stopped")
        XCTAssertEqual(model.playback.map(\.place), ["Living room"])
        XCTAssertEqual(model.playback.map(\.isOnScreenOnly), [false])
        XCTAssertEqual(model.playback.map(\.lightCount), [3])
        _ = await model.stopAndSettle()
    }
}
