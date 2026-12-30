import XCTest
@testable import LightOfDot

/// Two devices that play in one room (spec/on-the-bridge.md, section 9): the show that was started last has
/// the lights, and the other device gives way. The bridge is the stand-in of `CarryOnTests`.
@MainActor
final class TwoDevicesTests: XCTestCase {
    private typealias Bridge = CarryOnTests.Bridge

    private var suites: [String] = []
    private var folder: URL!

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("two-devices-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        suites.forEach { UserDefaults.standard.removePersistentDomain(forName: $0) }
        try? FileManager.default.removeItem(at: folder)
    }

    /// One device: the app with its own memory, connected to `bridge`. It looks at the scenes far more often
    /// than the real one, so that no test waits for seconds.
    private func device(_ bridge: CarryOnTests.Bridge, sound: FakeSoundOutput? = nil, prepare: (AppModel) -> Void = { _ in }) async -> AppModel {
        let suite = "two-devices-\(UUID().uuidString)"
        suites.append(suite)
        let library = SoundLibrary(directory: folder.appendingPathComponent(suite, isDirectory: true))
        let model = AppModel(storage: Storage(defaults: UserDefaults(suiteName: suite)!), transport: { _ in bridge }, sounds: sound == nil ? nil : library)
        model.soundOutput = sound
        model.groupInterval = 0.03
        model.lookInterval = 0.05
        model.repeatAfter = 600
        prepare(model)
        await model.adopt(PairedBridge(id: "test-bridge", host: "bridge.invalid", name: "Test", fingerprint: ""))
        return model
    }

    private func wait(_ what: String, for condition: () -> Bool) async {
        for _ in 0..<400 where !condition() {
            try? await Task.sleep(for: .milliseconds(25))
        }
        XCTAssertTrue(condition(), what)
    }

    /// Several looks have been made since.
    private func looks(_ bridge: CarryOnTests.Bridge, _ count: Int = 3) async {
        let before = reads(bridge)
        await wait("the app keeps looking") { reads(bridge) >= before + count }
    }

    private func reads(_ bridge: CarryOnTests.Bridge) -> Int {
        bridge.sceneRequests.filter { $0.method == "GET" }.count
    }

    private func play(_ showID: String, in placeID: String, on model: AppModel) async {
        await model.start(ShowCatalog.show(id: showID)!, in: placeID, announce: false)
        await wait("the first look at \(placeID)") { model.isLookedAfter(placeID: placeID) }
    }

    // MARK: - The decision

    func testEveryCaseIsDecidedAsEveryAppDecidesIt() throws {
        #if os(Linux)
        let url = SpecFile.url("two-devices-vectors.json")
        #else
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "two-devices-vectors", withExtension: "json"))
        #endif
        let file = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let cases = try XCTUnwrap(file["cases"] as? [[String: Any]])
        XCTAssertGreaterThanOrEqual(cases.count, 15)
        for entry in cases {
            let name = try XCTUnwrap(entry["name"] as? String)
            let scenes = try XCTUnwrap(entry["scenes"] as? [[String: Any]]).map {
                HueScene(id: try XCTUnwrap($0["id"] as? String), groupID: "", appdata: $0["appdata"] as? String ?? "", active: "", lightIDs: $0["lights"] as? [String] ?? [])
            }
            let decision = TwoDevices.decide(
                written: try XCTUnwrap(entry["written"] as? [String: String]),
                marksOfThisRun: Set(try XCTUnwrap(entry["marksOfThisRun"] as? [String])),
                remembered: entry["remembered"] as? [String: String], scenes: scenes,
                lights: Set(try XCTUnwrap(entry["lights"] as? [String])), ownScenes: Set(try XCTUnwrap(entry["ownScenes"] as? [String]))
            )
            XCTAssertEqual(decision.givesWay, try XCTUnwrap(entry["givesWay"] as? Bool), name)
        }
    }

    // MARK: - Two devices

    func testTheShowThatWasStartedLastHasTheRoom() async throws {
        let bridge = Bridge()
        let sound = FakeSoundOutput()
        let first = await device(bridge, sound: sound)
        let second = await device(bridge)
        await play("campfire", in: "kitchen", on: first)
        await looks(bridge)
        XCTAssertEqual(first.sessions.count, 1, "alone it plays on")
        XCTAssertEqual(sound.played.count, 1)

        await play("ocean", in: "kitchen", on: second)
        await wait("the first device gives way") { first.sessions.isEmpty }
        XCTAssertEqual(first.linkNotice, "Another device started a show in Kitchen, so this one stopped.")
        XCTAssertEqual(sound.calls.last, .stop, "its sound ends with it")
        await looks(bridge, 5)
        XCTAssertEqual(second.sessions.map(\.show.id), ["ocean"], "the other one plays on")
        XCTAssertNil(second.linkNotice)

        // And back again: whoever starts last has the lights.
        first.linkNotice = nil
        await play("zen", in: "kitchen", on: first)
        await wait("now the second gives way") { second.sessions.isEmpty }
        await looks(bridge)
        XCTAssertEqual(first.sessions.map(\.show.id), ["zen"])
        first.stopAll()
    }

    /// The room has the app's scene from an earlier evening, and the bridge says "done" to the new mark but
    /// goes on showing the old one, for a while or for good. Nobody else is there: the show plays on, is
    /// handed over when the app leaves the screen, and is taken over again.
    func testAMarkTheBridgeKeepsOrShowsLateIsNotAnotherDevice() async throws {
        for (name, ignores, stale) in [("late", false, 4), ("never", true, 0)] {
            let bridge = Bridge()
            bridge.change {
                $0.scenes = [.init(id: "old", group: "kitchen", appdata: "lohd.earlierrun0", lights: ["l4", "l5", "l6"])]
                $0.ignoresMarks = ignores
                $0.staleReadings = stale
            }
            let model = await device(bridge)
            await model.start(ShowCatalog.show(id: "campfire")!, in: "kitchen", announce: false)
            await model.sceneSettled(placeID: "kitchen")
            await looks(bridge, 8)
            XCTAssertEqual(model.sessions.map(\.show.id), ["campfire"], "\(name): it plays on")
            XCTAssertNil(model.linkNotice, name)

            model.setForeground(false)
            await model.bridgeSettled()
            XCTAssertEqual(model.sessions.map(\.isOnBridge), [true], "\(name): the bridge carries it")
            XCTAssertEqual(bridge.recalls.count, 1, name)
            model.setForeground(true)
            await model.bridgeSettled()
            await looks(bridge, 6)
            XCTAssertEqual(model.sessions.map(\.isOnBridge), [false], "\(name): the app has it again")

            // Another device is still seen.
            bridge.change { $0.ignoresMarks = false; $0.stale = [:]; $0.scenes[0].appdata = "lohd.anotherone0" }
            await wait("\(name): it gives way to another device") { model.sessions.isEmpty }
        }
    }

    /// The same after the system closed the app: the next run knows which marks the last one had replaced.
    func testTheNextRunKnowsAnOldMarkTheBridgeStillShows() async throws {
        let bridge = Bridge()
        bridge.change {
            $0.scenes = [.init(id: "old", group: "kitchen", appdata: "lohd.earlierrun0", lights: ["l4", "l5", "l6"])]
            $0.ignoresMarks = true
        }
        let first = await device(bridge)
        await play("campfire", in: "kitchen", on: first)
        first.setForeground(false)
        await first.bridgeSettled()
        XCTAssertEqual(first.sessions.map(\.isOnBridge), [true])

        let second = AppModel(storage: Storage(defaults: UserDefaults(suiteName: suites[0])!), transport: { _ in bridge }, sounds: nil)
        second.groupInterval = 0.03
        second.lookInterval = 0.05
        second.repeatAfter = 600
        second.beginsOffScreen()
        await second.adopt(PairedBridge(id: "test-bridge", host: "bridge.invalid", name: "Test", fingerprint: ""))
        second.setForeground(true)
        await second.bridgeSettled()
        await looks(bridge)
        XCTAssertEqual(second.sessions.map(\.show.id), ["campfire"])
        XCTAssertEqual(second.sessions.map(\.isOnBridge), [false], "the app has it again")
        second.stopAll()
    }

    /// The bridge is found at another address while a show plays: the marks it replaced are still known.
    func testABridgeAtAnotherAddressStillShowsAnOldMark() async throws {
        let bridge = Bridge()
        bridge.change {
            $0.scenes = [.init(id: "old", group: "kitchen", appdata: "lohd.earlierrun0", lights: ["l4", "l5", "l6"])]
            $0.ignoresMarks = true
        }
        let model = await device(bridge)
        await play("campfire", in: "kitchen", on: model)
        // It no longer answers where it was, and is found by its id.
        bridge.change { $0.isSilent = true }
        model.findBridge = { _ in
            bridge.change { $0.isSilent = false }
            return "elsewhere.invalid"
        }
        await model.refresh(bridgeID: "test-bridge")
        XCTAssertEqual(model.links.map(\.bridge.host), ["elsewhere.invalid"])
        await looks(bridge, 8)
        XCTAssertEqual(model.sessions.map(\.show.id), ["campfire"], "it plays on")
        XCTAssertNil(model.linkNotice)
        model.stopAll()
    }

    func testGivingWaySendsNothingMore() async throws {
        let bridge = Bridge()
        let model = await device(bridge)
        await play("disco", in: "kitchen", on: model)
        await looks(bridge)
        bridge.change { $0.scenes[0].appdata = "lohd.zzzzzzzzzzz" }
        await wait("it gives way") { model.sessions.isEmpty }
        // One command may be on its way at that moment.
        try await Task.sleep(for: .milliseconds(150))
        let commands = bridge.lightCommands
        let writes = bridge.sceneWrites.count
        try await Task.sleep(for: .milliseconds(500))
        XCTAssertEqual(bridge.lightCommands, commands, "no light is put back")
        XCTAssertEqual(bridge.sceneWrites.count, writes, "and no scene is touched")
        XCTAssertEqual(bridge.now.scenes.first?.appdata, "lohd.zzzzzzzzzzz")
        let after = reads(bridge)
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(reads(bridge), after, "nothing plays, so nothing is looked at")
    }

    func testAPlaceThatSharesALightGivesWayAndOneThatDoesNotPlaysOn() async throws {
        let bridge = Bridge()
        let first = await device(bridge)
        let second = await device(bridge)
        await play("campfire", in: "living", on: first)
        await play("ocean", in: "kitchen", on: first)
        await looks(bridge)
        XCTAssertEqual(first.sessions.count, 2, "its own second show drives neither away")

        // The zone has one light of each room.
        bridge.change { $0.scenes.append(Bridge.Scene(id: "z", group: "elsewhere", kind: "zone", appdata: "lohd.zzzzzzzzzzz", lights: ["l4"])) }
        await wait("the kitchen gives way") { first.sessions.count == 1 }
        XCTAssertEqual(first.sessions.map(\.place.id).map { $0.hasSuffix("living") }, [true])

        await play("zen", in: "kitchen", on: second)
        await looks(bridge, 5)
        XCTAssertEqual(first.sessions.count, 1, "the kitchen has none of its lights")
        first.stopAll()
        second.stopAll()
    }

    func testAShowIsNotHandedOverIntoAnotherDevicesScene() async throws {
        let bridge = Bridge()
        let model = await device(bridge) { $0.lookInterval = 600 }
        await play("campfire", in: "kitchen", on: model)
        bridge.change { $0.scenes[0].appdata = "lohd.zzzzzzzzzzz" }
        model.setForeground(false)
        await model.bridgeSettled()
        XCTAssertEqual(bridge.recalls.count, 0, "the recall would start the wrong show")
        XCTAssertEqual(model.sessions.count, 0)
        XCTAssertNotNil(model.linkNotice)
    }

    func testAPausedPlaceLooksBeforeItCarriesOn() async throws {
        let bridge = Bridge()
        let model = await device(bridge) { $0.lookInterval = 600 }
        await play("disco", in: "kitchen", on: model)
        let place = try XCTUnwrap(model.sessions.first?.place.id)
        model.pause(placeID: place)
        try await Task.sleep(for: .milliseconds(200))
        bridge.change { $0.scenes[0].appdata = "lohd.zzzzzzzzzzz" }
        let commands = bridge.lightCommands
        model.carryOn(placeID: place)
        await wait("it gives way") { model.sessions.isEmpty }
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(bridge.lightCommands, commands, "nothing is sent before the app has looked")

        // With nobody else there it carries on.
        await play("disco", in: "living", on: model)
        let other = try XCTUnwrap(model.sessions.first?.place.id)
        model.pause(placeID: other)
        model.carryOn(placeID: other)
        await wait("it carries on") { model.sessions.first?.isPaused == false }
        model.stopAll()
    }

    func testABridgeThatDoesNotAnswerChangesNothing() async throws {
        let bridge = Bridge()
        let model = await device(bridge)
        await play("zen", in: "kitchen", on: model)
        await looks(bridge)
        bridge.change { $0.isSilent = true }
        try await Task.sleep(for: .milliseconds(200))
        bridge.change { $0.isSilent = false }
        await looks(bridge)
        XCTAssertEqual(model.sessions.count, 1)
        model.stopAll()
    }

    func testWithTheSwitchOffTheAppStillGivesWay() async throws {
        let bridge = Bridge()
        bridge.change { $0.scenes = [Bridge.Scene(id: "old", group: "kitchen", appdata: "lohd.aaaaaaaaaaa", lights: ["l4", "l5", "l6"])] }
        let model = await device(bridge)
        model.setCarriesOn(false)
        await play("campfire", in: "kitchen", on: model)
        await looks(bridge)
        XCTAssertEqual(model.sessions.count, 1, "a mark that was there before is an old show's")
        bridge.change { $0.scenes[0].appdata = "lohd.zzzzzzzzzzz" }
        await wait("it gives way") { model.sessions.isEmpty }
        XCTAssertEqual(bridge.sceneWrites.count, 0)
    }

    // MARK: - The show that listens

    private final class Microphone: SoundInput, @unchecked Sendable {
        func requestAccess() async -> Bool { true }
        func start() {}
        func stop() {}
        func reading() -> SoundReading { .silent }
    }

    func testTheShowThatListensSaysThatItStartedInASceneThatIsThere() async throws {
        let bridge = Bridge()
        bridge.change { $0.scenes = [Bridge.Scene(id: "old", group: "kitchen", name: "Light of Huedot", appdata: "lohd.aaaaaaaaaaa", lights: ["l4", "l5", "l6"], colours: 3, speed: 0.4)] }
        let model = await device(bridge) { $0.microphone = Microphone() }
        await play("sound", in: "kitchen", on: model)
        let write = try XCTUnwrap(bridge.sceneWrites.first)
        XCTAssertEqual(Array(write.body.keys), ["metadata"], "a new mark and nothing else")
        XCTAssertNotEqual(bridge.now.scenes.first?.appdata, "lohd.aaaaaaaaaaa")
        XCTAssertEqual(bridge.now.scenes.first?.colours, 3)
        await looks(bridge)
        XCTAssertEqual(model.sessions.count, 1)
        model.stopAll()

        await play("sound", in: "living", on: model)
        await looks(bridge)
        XCTAssertEqual(bridge.now.scenes.count, 1, "no scene is made for it")
        model.stopAll()
    }

    // MARK: - Telling the lights again

    func testEveryLightIsToldAgainOnceAfterAStart() async throws {
        let bridge = Bridge()
        // Its first change lasts for minutes, so nothing else is sent meanwhile.
        let still = CustomShow(id: CustomShow.idPrefix + "still", name: "Still", steps: Array(CustomShow.starterSteps.prefix(1)))
        let model = await device(bridge) { $0.repeatAfter = 1 }
        let own = model.save(still)
        await model.start(try XCTUnwrap(model.show(id: own.id)), in: "kitchen", announce: false)
        await wait("the lights are told") { ["l4", "l5", "l6"].allSatisfy { !bridge.commands(to: $0).isEmpty } }
        let before = ["l4", "l5", "l6"].map { bridge.commands(to: $0).count }
        await wait("and told again") { zip(["l4", "l5", "l6"], before).allSatisfy { bridge.commands(to: $0).count > $1 } }
        let again = try XCTUnwrap(bridge.commands(to: "l4").last)
        XCTAssertNotNil(again["on"], "complete")
        XCTAssertNotNil(again["dimming"])
        XCTAssertNotNil(again["color"])
        model.stopAll()
    }

    func testWhatIsToldAgainIsTheLastStateOverWhatIsLeftOfItsFade() {
        var commands: [HueCommand] = []
        var now = 100.0
        let light = HueLight(id: "l1", name: "l1", deviceID: "d1", supportsDimming: true, supportsColor: true, supportsColorTemperature: true)
        let output = HueShowOutput(lights: [light], groupedLightID: nil, clock: { now }) { commands.append($0) }
        let red = RGB(hex: 0xFF0000)
        output.apply(RenderedFrame(dots: [0: DotCommand(red, 0.5, transitionMs: 5_000)], holdMs: 5_000))
        now = 102
        output.tellAgain()
        XCTAssertEqual(commands.last?.update, LightUpdate(on: true, brightness: 50, xy: red.xy, durationMs: 3_000))
        now = 110
        output.tellAgain()
        XCTAssertEqual(commands.last?.update, LightUpdate(on: true, brightness: 50, xy: red.xy, durationMs: 400))
    }
}
