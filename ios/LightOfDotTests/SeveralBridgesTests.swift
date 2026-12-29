import XCTest
@testable import LightOfDot

/// Several Hue Bridges (spec/bridges.md): what an updated app takes over, how places are named and found,
/// and two bridges side by side that are not there, each with its own connection, budget and state.
@MainActor
final class SeveralBridgesTests: XCTestCase {
    private typealias Bridge = CarryOnTests.Bridge

    private static let upstairs = PairedBridge(id: "ecb5fafffe111111", host: "up.invalid", name: "Upstairs", fingerprint: "a")
    private static let downstairs = PairedBridge(id: "ecb5fafffe222222", host: "down.invalid", name: "Downstairs", fingerprint: "b")

    private var suite = ""

    override func setUp() async throws {
        suite = "bridges-\(UUID().uuidString)"
    }

    override func tearDown() async throws {
        UserDefaults.standard.removePersistentDomain(forName: suite)
    }

    private var defaults: UserDefaults { UserDefaults(suiteName: suite)! }
    private func storage() -> Storage { Storage(defaults: defaults) }

    private func model(_ up: Bridge, _ down: Bridge, storage: Storage? = nil) async -> AppModel {
        let model = AppModel(storage: storage ?? self.storage(), transport: { $0.id == Self.upstairs.id ? up : down })
        model.groupInterval = 0.03
        await model.adopt(Self.upstairs)
        await model.adopt(Self.downstairs)
        return model
    }

    private func up(_ place: String) -> String { PlaceID.of(place, on: Self.upstairs.id) }
    private func down(_ place: String) -> String { PlaceID.of(place, on: Self.downstairs.id) }
    private func show(_ id: String) -> ShowConfig { ShowCatalog.show(id: id)! }

    private func wait(_ what: String, for condition: () -> Bool) async {
        for _ in 0..<400 where !condition() {
            try? await Task.sleep(for: .milliseconds(25))
        }
        XCTAssertTrue(condition(), what)
    }

    // MARK: - What an earlier version kept (section 1)

    func testABridgeKeptByAnEarlierVersionIsTheFirstOfTheListWithItsPlace() throws {
        defaults.set(try JSONEncoder().encode(Self.upstairs), forKey: "bridge")
        defaults.set("kitchen", forKey: "selectedGroup")
        let storage = storage()
        storage.takeInFormerBridge()
        XCTAssertEqual(storage.bridges, [Self.upstairs])
        XCTAssertEqual(storage.selectedGroupID, up("kitchen"))
        XCTAssertEqual(storage.formerBridgeID, Self.upstairs.id)
        XCTAssertNil(defaults.data(forKey: "bridge"))

        // The next start changes nothing, whatever was added since.
        storage.bridges.append(Self.downstairs)
        storage.takeInFormerBridge()
        XCTAssertEqual(storage.bridges, [Self.upstairs, Self.downstairs])
        XCTAssertEqual(storage.selectedGroupID, up("kitchen"))
    }

    func testAPlaceOfDemoModeIsNotTakenForOneOfTheBridge() throws {
        defaults.set(try JSONEncoder().encode(Self.upstairs), forKey: "bridge")
        defaults.set(DemoPlace.kitchen.groupID, forKey: "selectedGroup")
        let storage = storage()
        storage.takeInFormerBridge()
        XCTAssertEqual(storage.selectedGroupID, DemoPlace.kitchen.groupID)
    }

    func testAHandOverKeptByAnEarlierVersionIsAPlaceOfItsBridge() throws {
        // Written without a bridge on the place, as it was.
        let old = #"{"id":"kitchen","name":"Kitchen","kind":\#(HueGroup.Kind.room.rawValue),"lightIDs":["l4"]}"#
        let place = try JSONDecoder().decode(HueGroup.self, from: Data(old.utf8))
        XCTAssertEqual(place.bridgeID, "")
        let record = HandOver(bridgeID: Self.upstairs.id, place: place, showID: "zen", mark: "aaaaaaaaaaa", startedAt: Date(), lights: [])
        XCTAssertEqual(record.marked.place.id, up("kitchen"))
        XCTAssertEqual(record.marked.place.bridgeID, Self.upstairs.id)
        XCTAssertEqual(record.marked.marked, record.marked)
    }

    func testAnIdentifierFromBeforeMeansThePlaceOnTheFirstBridge() async {
        let model = await model(Bridge(), Bridge())
        XCTAssertTrue(model.knows(placeID: "living"))
        XCTAssertEqual(model.place(withID: "living")?.id, up("living"))
        model.select(groupID: down("living"))
        let started = await model.play(showID: "aurora", placeID: "living")
        XCTAssertEqual(started, .started(show: "Aurora", place: "Living room (Upstairs)", lights: 3))
        XCTAssertEqual(model.sessions.map(\.place.id), [up("living")])
        await model.stopAndSettle(placeID: "living")
        XCTAssertFalse(model.isPlaying)
    }

    // MARK: - Names (sections 1, 2 and 5)

    private func room(_ id: String, _ name: String, on bridge: String, kind: HueGroup.Kind = .room) -> HueGroup {
        HueGroup(id: id, name: name, kind: kind, lightIDs: ["l1"]).on(bridge: bridge)
    }

    func testWithOneBridgeNothingNamesIt() {
        let list = PlaceList([BridgePlaces(id: "a", name: "Upstairs", places: [room("home", "All lights", on: "a", kind: .home), room("k", "Kitchen", on: "a")])])
        XCTAssertFalse(list.several)
        XCTAssertNil(list.bridgeName("a"))
        XCTAssertEqual(list.all.map(\.name), ["All lights", "Kitchen"])
        XCTAssertEqual(list.all.map(list.nameAlone), ["All lights", "Kitchen"])
    }

    func testWithSeveralBridgesPlacesAreNamedByTheirBridgeWhereNamesMeet() {
        let list = PlaceList([
            BridgePlaces(id: "a", name: "Upstairs", places: [room("home", "All lights", on: "a", kind: .home), room("k", "Kitchen", on: "a"), room("b", "Bath", on: "a")]),
            BridgePlaces(id: "b", name: "Downstairs", places: [room("home", "All lights", on: "b", kind: .home), room("k", "kitchen", on: "b")]),
        ])
        XCTAssertEqual(list.all.map(\.name), ["Upstairs", "Kitchen", "Bath", "Downstairs", "kitchen"], "all the lights of a bridge are named after it")
        XCTAssertEqual(list.all.map(list.nameAlone), ["Upstairs", "Kitchen (Upstairs)", "Bath", "Downstairs", "kitchen (Downstairs)"])
        XCTAssertEqual(Set(list.all.map(\.id)).count, 5, "the same id on two bridges is two places")
    }

    func testBridgesOfTheSameNameHaveTheEndOfTheirIdWithIt() {
        XCTAssertEqual(
            PlaceList.names(of: [("ecb5fafffe1a2b3c", "Hue Bridge"), ("ecb5fafffe4d5e6f", "hue bridge "), ("ecb5fafffe000000", "Attic")]),
            ["Hue Bridge · 1A2B3C", "hue bridge · 4D5E6F", "Attic"]
        )
    }

    func testANameMeansThePlaceOfThatNameAndNeverAnother() {
        let list = PlaceList([
            BridgePlaces(id: "a", name: "Upstairs", places: [room("k", "Kitchen", on: "a"), room("b", "Bath", on: "a")]),
            BridgePlaces(id: "b", name: "Downstairs", places: [room("k", "Kitchen", on: "b")]),
            BridgePlaces(id: "c", name: "Attic", places: [room("s", "Study", on: "c")]),
        ])
        func meant(_ name: String, from bridge: String?) -> String? {
            if case .one(let place) = list.named(name, currentBridge: bridge) { return place.id }
            return nil
        }
        XCTAssertEqual(meant("bath", from: "b"), "a/b", "one bridge has it")
        XCTAssertEqual(meant("Kitchen", from: "b"), "b/k", "the one on the current place's bridge")
        XCTAssertEqual(list.named("Kitchen", currentBridge: "c"), .onSeveralBridges)
        XCTAssertEqual(meant("Kitchen (Upstairs)", from: "c"), "a/k", "said with its bridge")
        XCTAssertEqual(list.named("Garden", currentBridge: "a"), .none)

        // An Apple TV has no Siri requests and no Shortcuts, and Linux has neither.
        #if !os(tvOS) && !os(Linux)
        XCTAssertEqual(PlaceEntityQuery.matching("kitchen", in: list, currentBridge: "b").map(\.id), ["b/k"])
        XCTAssertEqual(PlaceEntityQuery.matching("kitchen", in: list, currentBridge: "c").map(\.id), ["a/k", "b/k"], "the system asks which one")
        XCTAssertEqual(PlaceEntity(list.all[0], in: list).bridge, "Upstairs")
        #endif
    }

    // MARK: - Two bridges side by side (section 3)

    func testThePlacesOfTwoBridgesAreListedBridgeByBridge() async {
        let model = await model(Bridge(), Bridge())
        XCTAssertEqual(model.bridges.map(\.name), ["Upstairs", "Downstairs"])
        XCTAssertEqual(model.bridges.map(\.state), [.reachable, .reachable])
        XCTAssertEqual(model.placeList.sections.map { $0.places.map(\.localID) }, [["home", "kitchen", "living", "corner"], ["home", "kitchen", "living", "corner"]])
        XCTAssertEqual(model.selectedGroup?.id, up("kitchen"), "the first room of the first bridge")
        XCTAssertEqual(model.selectedPlaceName, "Kitchen (Upstairs)")
        XCTAssertEqual(storage().bridges.map(\.id), [Self.upstairs.id, Self.downstairs.id])
        XCTAssertTrue(model.troubles.isEmpty)
    }

    func testShowsOnTwoBridgesPlaySideBySideAndEachIsPutBack() async {
        let first = Bridge(), second = Bridge()
        second.change { state in state.lamps.keys.forEach { state.lamps[$0]?.brightness = 70 } }
        let model = await model(first, second)
        await model.start(show("aurora"), in: up("living"), announce: false)
        // The lights have the same ids there: they are other lights all the same.
        await model.start(show("ocean"), in: down("living"), announce: false)
        await model.start(show("zen"), in: down("home"), announce: false)
        XCTAssertEqual(model.sessions.map(\.place.id), [up("living"), down("home")], "a place stops only what shares its lights on its own bridge")
        XCTAssertEqual(model.sessions.map(\.place.name), ["Living room (Upstairs)", "Downstairs"])
        await wait("both bridges are sent commands") { first.lightCommands > 0 && second.lightCommands > 0 }
        XCTAssertEqual(first.commands(to: "l4").count, 0, "nothing of the other bridge's show goes here")

        // Each show paces itself by the lights that are driven on its own bridge.
        XCTAssertEqual(model.board.lightCount(on: Self.upstairs.id), 3)
        XCTAssertEqual(model.board.lightCount(on: Self.downstairs.id), 6)

        await model.stopAndSettle(placeID: up("living"))
        XCTAssertEqual(model.sessions.map(\.place.id), [down("home")])
        XCTAssertEqual((first.commands(to: "l1").last?["dimming"] as? [String: Double])?["brightness"], 40)
        await model.stopAndSettle()
        XCTAssertEqual((second.commands(to: "l1").last?["dimming"] as? [String: Double])?["brightness"], 70)
        XCTAssertFalse(model.isPlaying)
    }

    func testABridgeThatFailsStopsItsOwnShowsOnly() async {
        let first = Bridge(), second = Bridge()
        let model = await model(first, second)
        await model.start(show("aurora"), in: up("living"), announce: false)
        await model.start(show("aurora"), in: down("living"), announce: false)
        first.change { $0.isSilent = true }
        await wait("the shows of the silent bridge stop") { model.sessions.map(\.place.id) == [self.down("living")] }
        XCTAssertEqual(model.troubles.map(\.message), [L10n.bridgeNamedMessage(bridge: "Upstairs", message: L10n.errorBridgeLost)])
        XCTAssertEqual(model.bridges.map(\.state), [.unreachable, .reachable])
        XCTAssertEqual(model.groups.map(\.bridgeID), Array(repeating: Self.downstairs.id, count: 4), "it has no places for as long as that lasts")
        XCTAssertFalse(model.needsPairing)

        // The other one plays on, and more can be started there.
        let sent = second.lightCommands
        await wait("the other bridge is still sent commands") { second.lightCommands > sent }

        // It answers again: its places are back.
        first.change { $0.isSilent = false }
        await model.refresh(bridgeID: Self.upstairs.id)
        XCTAssertEqual(model.groups.count, 8)
        XCTAssertTrue(model.troubles.isEmpty)
        await model.stopAndSettle()
    }

    func testABridgeThatIsNotThereAtTheStartLeavesTheOtherUsable() async {
        let first = Bridge(), second = Bridge()
        first.change { $0.isSilent = true }
        let model = await model(first, second)
        XCTAssertEqual(model.bridges.map(\.state), [.unreachable, .reachable])
        XCTAssertEqual(model.selectedGroup?.id, down("kitchen"))
        let played = await model.play(showID: "zen", placeID: up("living"))
        XCTAssertEqual(played, .unreachable, "a place of a bridge out of reach is never another place")
        XCTAssertFalse(model.isPlaying)
    }

    /// The screen a bridge is paired on closes the moment that is done, and what it had begun is cancelled
    /// with it. The lights are read all the same.
    func testWhatIsAskedIsReadAlthoughTheScreenThatAskedIsGone() async {
        let first = Bridge(), second = Bridge()
        first.change { $0.isSilent = true }
        let model = await model(first, second)
        XCTAssertEqual(model.bridges.map(\.state), [.unreachable, .reachable])
        first.change { $0.isSilent = false }
        let screen = Task { await model.refresh() }
        screen.cancel()
        await screen.value
        await wait("the lights are read") { model.bridges.map(\.state) == [.reachable, .reachable] }
        XCTAssertEqual(model.groups.count, 8)
    }

    // MARK: - Disconnecting (section 1)

    func testDisconnectingOneBridgeStopsItsShowsAndLeavesTheOther() async {
        let first = Bridge(), second = Bridge()
        let model = await model(first, second)
        model.select(groupID: up("living"))
        await model.start(show("aurora"), in: up("living"), announce: false)
        await model.start(show("ocean"), in: down("living"), announce: false)
        model.disconnectBridge(Self.upstairs.id)
        XCTAssertEqual(model.sessions.map(\.place.id), [down("living")])
        XCTAssertEqual(model.bridges.map(\.id), [Self.downstairs.id])
        XCTAssertEqual(model.selectedGroup?.id, down("kitchen"), "the first place of the bridge that is left")
        XCTAssertEqual(model.sessions.first?.place.name, "Living room", "with one bridge nothing names it")
        XCTAssertEqual(storage().bridges.map(\.id), [Self.downstairs.id])
        XCTAssertEqual(model.phase, .ready)
        await wait("the lights of the bridge that left are put back") {
            (first.commands(to: "l1").last?["dimming"] as? [String: Double])?["brightness"] == 40
        }
        model.disconnectBridge(Self.downstairs.id)
        XCTAssertEqual(model.phase, .onboarding)
        XCTAssertFalse(model.isPlaying)
    }

    // MARK: - Shows on the bridge

    func testEachBridgeIsGivenItsOwnPlacesAndGivesThemBack() async throws {
        let first = Bridge(), second = Bridge()
        let storage = storage()
        let model = await model(first, second, storage: storage)
        await model.start(show("campfire"), in: up("kitchen"), announce: false)
        await model.start(show("zen"), in: down("kitchen"), announce: false)
        model.setForeground(false)
        await model.bridgeSettled()
        XCTAssertEqual(model.sessions.map(\.isOnBridge), [true, true])
        XCTAssertEqual(first.recalls.count, 1)
        XCTAssertEqual(second.recalls.count, 1)
        XCTAssertEqual(storage.handOvers.map(\.bridgeID), [Self.upstairs.id, Self.downstairs.id])
        XCTAssertEqual(storage.handOvers.map(\.place.id), [up("kitchen"), down("kitchen")])

        // One of them does not answer when the app is back: the other's place is taken over all the same.
        first.change { $0.isSilent = true }
        model.setForeground(true)
        await model.bridgeSettled()
        XCTAssertEqual(model.sessions.map(\.isOnBridge), [true, false])
        first.change { $0.isSilent = false }
        await model.refresh()
        await wait("the first is taken over when its bridge answers") { model.sessions.map(\.isOnBridge) == [false, false] }
        await model.stopAndSettle()
        XCTAssertEqual(storage.handOvers, [])
    }

    func testABridgeThatCannotCarryAShowOnIsNamedAndTheOtherDoes() async {
        let first = Bridge(), second = Bridge()
        first.change { $0.refusesScenes = true }
        let model = await model(first, second)
        await model.start(show("campfire"), in: up("kitchen"), announce: false)
        await model.start(show("zen"), in: down("kitchen"), announce: false)
        model.setForeground(false)
        await model.bridgeSettled()
        XCTAssertEqual(model.sessions.map(\.isOnBridge), [false, true])
        XCTAssertEqual(model.sessions.map(\.isPaused), [true, false])
        XCTAssertEqual(model.carryOnRefusals, ["Upstairs"])
        model.setForeground(true)
        await model.stopAndSettle()
    }

    // MARK: - Demo mode (section 6)

    func testDemoModeWithTwoBridges() async {
        defaults.set(2, forKey: "demoBridges")
        let model = AppModel(storage: storage())
        model.enterDemo()
        XCTAssertEqual(model.placeList.sections.map(\.name), [L10n.demoBridgeFirst, L10n.demoBridgeSecond])
        XCTAssertEqual(model.placeList.sections.map { $0.places.map(\.id) }, [["demo", "demo-kitchen"], ["demo-bedroom"]])
        XCTAssertTrue(model.listsBridges)
        XCTAssertEqual(model.bridges.map(\.lightCount), [10, 3])

        await model.start(show("zen"), in: DemoPlace.bedroom.groupID, announce: false)
        await model.start(show("aurora"), in: DemoPlace.room.groupID, announce: false)
        model.select(groupID: DemoPlace.bedroom.groupID)
        model.disconnectBridge(DemoBridge.second.rawValue)
        XCTAssertEqual(model.sessions.map(\.place.id), ["demo"])
        XCTAssertEqual(model.selectedGroup?.id, "demo")
        model.addDemoBridge(DemoBridge.second.rawValue)
        XCTAssertEqual(model.groups.map(\.id), ["demo", "demo-kitchen", "demo-bedroom"])
        model.stopAll()
    }

    func testDemoModeAsPeopleSeeItNamesNoBridge() {
        let model = AppModel(storage: storage())
        model.enterDemo()
        XCTAssertFalse(model.placeList.several)
        XCTAssertFalse(model.listsBridges)
        XCTAssertEqual(model.groups.count, 3)
    }
}
