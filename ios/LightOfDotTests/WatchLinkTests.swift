#if os(iOS)
import XCTest
@testable import LightOfDot

/// How the iPhone app answers the watch (Watch/WatchLink.swift), against a session that is not there.
@MainActor
final class WatchLinkTests: XCTestCase {
    private final class FakeSession: WatchSession {
        var canSend = true
        var contexts: [[String: Any]] = []

        func updateApplicationContext(_ applicationContext: [String: Any]) throws {
            contexts.append(applicationContext)
        }

        var last: WatchState? {
            contexts.last.flatMap(WatchState.init(dictionary:))
        }
    }

    /// Whether UIKit counts the app as active, as the test says.
    private final class Screen {
        var isActive = true
    }

    private func model(demo: Bool = true) -> AppModel {
        let model = AppModel(storage: Storage(defaults: UserDefaults(suiteName: "watch-\(UUID().uuidString)")!))
        if demo {
            model.enterDemo()
        }
        return model
    }

    private func link(_ model: AppModel, session: FakeSession? = nil, screen: Screen = Screen()) -> WatchLink {
        WatchLink(model: model, session: session, isOnScreen: true) { screen.isActive }
    }

    // MARK: - What the watch is told

    func testTheStateListsEveryShowWithItsColours() {
        let model = model()
        model.save(CustomShow(id: CustomShow.idPrefix + "movie", name: "Movie night", steps: [
            TimelineStep(durationMs: 2_000, fadeMs: 500, colors: [StepColor(hue: 0, saturation: 1, brightness: 1)]),
        ]))
        let state = link(model).state
        XCTAssertEqual(state.shows.count, ShowCatalog.all.count + 1)
        XCTAssertEqual(state.shows.first, .init(id: "aurora", name: "Aurora", colors: [0x00E5A0, 0x00B8D9, 0x7C4DFF, 0x1DE9B6, 0xB388FF], isCustom: false))
        XCTAssertEqual(state.shows.first { $0.id == "rainbow" }?.colors.count, WatchWire.colorLimit, "Eight colours are cut to what travels")
        XCTAssertEqual(state.shows.last?.name, "Movie night")
        XCTAssertEqual(state.shows.last?.isCustom, true)
        XCTAssertEqual(state.link, .demo)
        XCTAssertTrue(state.isOnScreen)
        XCTAssertNil(state.playingID)
        XCTAssertNil(state.place, "Demo mode plays on the screen, in no room")
        XCTAssertEqual(state.lights, AppModel.demoDotCount)
        XCTAssertEqual(WatchState(dictionary: state.dictionary), state)
    }

    /// iCloud's key-value store, as far as the app uses it.
    private final class FakeCloud: CloudStore {
        var values: [String: Data] = [:]

        func data(forKey key: String) -> Data? {
            values[key]
        }

        func set(_ data: Data, forKey key: String) {
            values[key] = data
        }
    }

    func testAShowThatArrivesThroughICloudIsToldToTheWatchAndStartsFromIt() async {
        let cloud = FakeCloud()
        func device() -> AppModel {
            AppModel(storage: Storage(defaults: UserDefaults(suiteName: "watch-\(UUID().uuidString)")!), cloud: cloud, cloudAccount: { true })
        }
        let mac = device(), phone = device()
        phone.enterDemo()
        let session = FakeSession()
        let link = link(phone, session: session)
        link.publish()
        XCTAssertEqual(session.last?.shows.count, ShowCatalog.all.count)

        let made = mac.save(CustomShow(id: CustomShow.idPrefix + "movie", name: "Movie night", steps: [
            TimelineStep(durationMs: 2_000, fadeMs: 500, colors: [StepColor(hue: 0.6, saturation: 1, brightness: 1)]),
        ]))
        // iCloud says the store changed.
        phone.syncShows()
        link.publish()
        XCTAssertEqual(session.last?.shows.last, .init(id: made.id, name: "Movie night", colors: link.state.shows.last?.colors ?? [], isCustom: true))
        XCTAssertEqual(session.last?.shows.count, ShowCatalog.all.count + 1)

        let reply = await link.handle(.play(made.id))
        guard case .done(let state) = reply else { return XCTFail("\(reply)") }
        XCTAssertEqual(state.playingID, made.id)
        XCTAssertEqual(phone.activeShowID, made.id)

        // Deleted on the Mac: the watch no longer lists it, and it no longer plays.
        mac.deleteCustomShow(id: made.id)
        phone.syncShows()
        link.publish()
        XCTAssertEqual(session.last?.shows.count, ShowCatalog.all.count)
        XCTAssertNil(session.last?.playingID)
        let gone = await link.handle(.play(made.id))
        guard case .refused(.unknownShow, _) = gone else { return XCTFail("\(gone)") }
    }

    func testAShowAddedFromALinkIsToldToTheWatchAndStartsFromIt() async throws {
        let model = model()
        let session = FakeSession()
        let link = link(model, session: session)
        link.publish()
        let sent = CustomShow(id: CustomShow.idPrefix + "theirs", name: "From a friend", steps: [
            TimelineStep(durationMs: 3_000, fadeMs: 1_000, colors: [StepColor(hue: 0.3, saturation: 0.9, brightness: 0.9)]),
        ])
        let text = try XCTUnwrap(ShowLink.webLink(for: sent))
        guard case .offer(let offered, _) = model.read(link: text) else { return XCTFail("The link was not read") }
        XCTAssertEqual(session.last?.shows.count, ShowCatalog.all.count, "Reading a link adds nothing")

        let added = model.add(shared: offered)
        link.publish()
        XCTAssertEqual(session.last?.shows.last?.id, added.id)
        XCTAssertEqual(session.last?.shows.last?.name, "From a friend")
        XCTAssertNil(session.last?.playingID, "Nothing plays because a link arrived")

        let reply = await link.handle(.play(added.id))
        guard case .done(let state) = reply else { return XCTFail("\(reply)") }
        XCTAssertEqual(state.playingID, added.id)
    }

    func testALinkStartsAsNotOnScreen() async {
        // As the app makes it when it starts: nothing has said yet that the app is on screen.
        let model = model()
        let link = WatchLink(model: model, session: nil) { true }
        XCTAssertFalse(link.state.isOnScreen)
        let reply = await link.handle(.play("ocean"))
        guard case .refused(.notOnScreen, _) = reply else { return XCTFail("\(reply)") }
        XCTAssertNil(model.activeShowID)
    }

    // MARK: - While the iPhone app is off screen (spec/on-the-bridge.md, section 4)

    /// A model on a bridge that is not there, off screen as the app is when the watch wakes it.
    private func offScreenModel(on bridge: CarryOnTests.Bridge) async -> AppModel {
        let model = AppModel(
            storage: Storage(defaults: UserDefaults(suiteName: "watch-\(UUID().uuidString)")!), transport: { _ in bridge }
        )
        model.groupInterval = 0.03
        model.beginsOffScreen()
        await model.adopt(PairedBridge(id: "test-bridge", host: "bridge.invalid", name: "Test", fingerprint: ""))
        model.select(groupID: "kitchen")
        return model
    }

    func testOffScreenTheWatchStartsAShowThatTheBridgeCarriesFromTheStart() async {
        let bridge = CarryOnTests.Bridge()
        let model = await offScreenModel(on: bridge)
        let link = WatchLink(model: model, session: nil) { false }
        XCTAssertFalse(link.state.isOnScreen)
        XCTAssertTrue(link.state.startsOffScreen)
        XCTAssertTrue(link.state.canPlay)

        let reply = await link.handle(.play("campfire"))
        guard case .done(let state) = reply else { return XCTFail("\(reply)") }
        XCTAssertEqual(state.sessions.map(\.showID), ["campfire"])
        XCTAssertEqual(state.sessions.map(\.isOnBridge), [true], "the answer says that the bridge has it")
        XCTAssertEqual(state.sessions.map(\.isPaused), [false])
        XCTAssertTrue(state.isOnBridge)
        XCTAssertEqual(bridge.recalls.count, 1, "handed over before the answer went out")
        XCTAssertEqual(bridge.lightCommands, 0)

        // The show that listens needs the app on screen.
        let listening = await link.handle(.play("sound"))
        guard case .refused(.notOnScreen, _) = listening else { return XCTFail("\(listening)") }

        // Stop from the watch ends it and puts the lights back before the answer goes out.
        let stopped = await link.handle(.stop(place: "kitchen"))
        guard case .done(let after) = stopped else { return XCTFail("\(stopped)") }
        XCTAssertEqual(after.sessions.count, 0)
        XCTAssertEqual(bridge.now.lamps.values.filter(\.drifts).count, 0)
        XCTAssertGreaterThanOrEqual(bridge.lightCommands, 3)
    }

    func testOffScreenAShowTheBridgeDoesNotTakeIsStoppedAgain() async {
        let bridge = CarryOnTests.Bridge()
        let model = await offScreenModel(on: bridge)
        bridge.change { $0.refusesScenes = true }
        let link = WatchLink(model: model, session: nil) { false }
        let reply = await link.handle(.play("campfire"))
        guard case .refused(.unreachable, let state) = reply else { return XCTFail("\(reply)") }
        XCTAssertEqual(state.sessions.count, 0, "nothing is left waiting, unseen, for the app to be opened")
        XCTAssertEqual(bridge.recalls.count, 0)
        XCTAssertEqual(bridge.now.lamps.values.filter(\.drifts).count, 0)
        let back = bridge.commands(to: "l4").last
        XCTAssertEqual((back?["dimming"] as? [String: Double])?["brightness"], 40, "the lights are as they were")
    }

    func testOffScreenWithTheSwitchOffTheWatchIsToldToOpenTheApp() async {
        let bridge = CarryOnTests.Bridge()
        let model = await offScreenModel(on: bridge)
        model.setCarriesOn(false)
        let link = WatchLink(model: model, session: nil) { false }
        XCTAssertFalse(link.state.startsOffScreen)
        XCTAssertFalse(link.state.canPlay)
        let reply = await link.handle(.play("campfire"))
        guard case .refused(.notOnScreen, _) = reply else { return XCTFail("\(reply)") }
        XCTAssertEqual(model.sessions.count, 0, "nothing is left waiting for the app")
        XCTAssertEqual(bridge.sceneRequests.count, 0)
    }

    func testTheWatchIsToldWhichPlaceTheBridgeCarries() async {
        let model = model()
        await model.start(ShowCatalog.show(id: "aurora")!, announce: false)
        model.showAsCarried(showID: "campfire", in: DemoPlace.kitchen.groupID)
        let state = link(model).state
        XCTAssertEqual(state.sessions.map(\.isOnBridge), [false, true])
        XCTAssertFalse(state.startsOffScreen, "demo mode has no bridge that could carry a show")
        XCTAssertEqual(WatchState(dictionary: state.dictionary), state)
        model.stopAll()
    }

    func testWithoutABridgeTheStateSaysSo() {
        let state = link(model(demo: false)).state
        XCTAssertEqual(state.link, .noBridge)
        XCTAssertFalse(state.canPlay)
    }

    // MARK: - Play

    func testPlayStartsTheShowWhileTheAppIsOnScreen() async {
        let model = model()
        let reply = await link(model).handle(.play("ocean"))
        XCTAssertEqual(model.activeShowID, "ocean")
        XCTAssertEqual(model.path, [.show("ocean")], "The iPhone shows what it plays")
        guard case .done(let state) = reply else { return XCTFail("\(reply)") }
        XCTAssertEqual(state.playingID, "ocean")
        XCTAssertEqual(state.playing?.name, "Ocean Tide")
        model.stopAll()
    }

    func testPlayIsRefusedWhileTheAppIsInTheBackground() async {
        let model = model()
        let screen = Screen()
        let link = link(model, screen: screen)
        link.setOnScreen(false)
        screen.isActive = false
        let reply = await link.handle(.play("ocean"))
        XCTAssertNil(model.activeShowID, "Nothing may start to play because a message arrived")
        guard case .refused(.notOnScreen, let state) = reply else { return XCTFail("\(reply)") }
        XCTAssertFalse(state.isOnScreen)
        XCTAssertNil(state.playingID)
    }

    func testPlayIsRefusedWhenOnlyOneOfTheTwoSignsSaysOnScreen() async {
        let model = model()
        // The app said it came on screen, UIKit does not count it as active yet.
        let screen = Screen()
        screen.isActive = false
        let early = link(model, screen: screen)
        early.setOnScreen(true)
        var reply = await early.handle(.play("ocean"))
        guard case .refused(.notOnScreen, _) = reply else { return XCTFail("\(reply)") }
        // UIKit still counts it as active, the app has said it is leaving.
        let late = link(model)
        late.setOnScreen(false)
        reply = await late.handle(.play("ocean"))
        guard case .refused(.notOnScreen, _) = reply else { return XCTFail("\(reply)") }
        XCTAssertNil(model.activeShowID)
    }

    func testPlayIsRefusedWithoutABridge() async {
        let model = model(demo: false)
        let reply = await link(model).handle(.play("ocean"))
        XCTAssertNil(model.activeShowID)
        guard case .refused(.notConnected, let state) = reply else { return XCTFail("\(reply)") }
        XCTAssertEqual(state.link, .noBridge)
    }

    func testAShowTheAppDoesNotHaveIsRefused() async {
        let model = model()
        for id in ["custom-gone", "../../etc", "AURORA"] {
            let reply = await link(model).handle(.play(id))
            guard case .refused(.unknownShow, _) = reply else { return XCTFail("\(id): \(reply)") }
        }
        XCTAssertNil(model.activeShowID)
        XCTAssertEqual(model.path, [])
    }

    // MARK: - Stop, brightness, speed

    func testStopIsHonouredEvenInTheBackground() async {
        let model = model()
        let screen = Screen()
        let link = link(model, screen: screen)
        _ = await link.handle(.play("ocean"))
        XCTAssertEqual(model.activeShowID, "ocean")
        link.setOnScreen(false)
        screen.isActive = false
        let reply = await link.handle(.stop())
        XCTAssertNil(model.activeShowID)
        guard case .done(let state) = reply else { return XCTFail("\(reply)") }
        XCTAssertNil(state.playingID)
    }

    func testBrightnessAndSpeedAreBroughtIntoRange() async {
        let model = model()
        let link = link(model)
        _ = await link.handle(.play("ocean"))
        var reply = await link.handle(.brightness(40))
        XCTAssertEqual(reply.state.brightness, 40)
        XCTAssertEqual(model.tuning(for: "ocean").brightness, 0.4, accuracy: 0.001)
        reply = await link.handle(.brightness(5_000))
        XCTAssertEqual(reply.state.brightness, 100)
        reply = await link.handle(.brightness(-3))
        XCTAssertEqual(reply.state.brightness, 10, "A show is never switched off by turning it down")
        reply = await link.handle(.speed(125))
        XCTAssertEqual(reply.state.speed, 125)
        XCTAssertEqual(model.tuning(for: "ocean").speed, 1.25, accuracy: 0.001)
        reply = await link.handle(.speed(100_000))
        XCTAssertEqual(reply.state.speed, 200)
        reply = await link.handle(.speed(0))
        XCTAssertEqual(reply.state.speed, 25)
        XCTAssertEqual(model.activeShowID, "ocean")
        model.stopAll()
    }

    func testBrightnessAndSpeedBelongToTheShowThatPlays() async {
        let model = model()
        let link = link(model)
        var reply = await link.handle(.brightness(40))
        guard case .refused(.notPlaying, _) = reply else { return XCTFail("\(reply)") }
        reply = await link.handle(.speed(40))
        guard case .refused(.notPlaying, _) = reply else { return XCTFail("\(reply)") }
        XCTAssertEqual(model.tunings, [:])
    }

    // MARK: - Several places (spec/rooms.md, section 4)

    func testTheWatchIsToldEveryPlaceThatPlaysInTheOrderTheyWereStarted() async {
        let model = model()
        let session = FakeSession()
        let link = link(model, session: session)
        await model.start(ShowCatalog.show(id: "campfire")!, in: DemoPlace.kitchen.groupID)
        model.setTuning(ShowTuning(speed: 1.5, brightness: 0.6), for: "campfire")
        _ = await link.handle(.play("ocean"))
        link.publish()

        let state = session.last
        XCTAssertEqual(state?.sessions.map(\.placeID), [DemoPlace.kitchen.groupID, DemoPlace.room.groupID])
        XCTAssertEqual(state?.sessions.map(\.place), ["Demo kitchen", "Demo room"])
        XCTAssertEqual(state?.sessions.map(\.showID), ["campfire", "ocean"])
        XCTAssertEqual(state?.sessions.first?.brightness, 60)
        XCTAssertEqual(state?.sessions.first?.speed, 150)
        XCTAssertEqual(state?.playingID, "ocean", "where there is room for one: the show of the current place")
        XCTAssertEqual(state?.brightness, 100)
        model.stopAll()
    }

    func testWithNothingInTheCurrentPlaceTheOneShowIsTheOneStartedLast() async {
        let model = model()
        let link = link(model)
        await model.start(ShowCatalog.show(id: "campfire")!, in: DemoPlace.kitchen.groupID)
        await model.start(ShowCatalog.show(id: "zen")!, in: DemoPlace.bedroom.groupID)
        XCTAssertEqual(link.state.playingID, "zen")
        model.stopAll()
    }

    func testAShowAskedForFromTheWatchPlaysInTheCurrentPlaceBesideTheOthers() async {
        let model = model()
        let link = link(model)
        await model.start(ShowCatalog.show(id: "campfire")!, in: DemoPlace.kitchen.groupID)
        let reply = await link.handle(.play("ocean"))
        XCTAssertEqual(reply.state.sessions.map(\.showID), ["campfire", "ocean"])
        XCTAssertEqual(model.session(in: DemoPlace.room.groupID)?.show.id, "ocean")
        model.stopAll()
    }

    func testStopWithAPlaceStopsThatPlaceAndWithoutOneStopsAll() async {
        let model = model()
        let link = link(model)
        await model.start(ShowCatalog.show(id: "campfire")!, in: DemoPlace.kitchen.groupID)
        await model.start(ShowCatalog.show(id: "zen")!, in: DemoPlace.bedroom.groupID)
        _ = await link.handle(.play("ocean"))

        var reply = await link.handle(.stop(place: DemoPlace.kitchen.groupID))
        XCTAssertEqual(reply.state.sessions.map(\.showID), ["zen", "ocean"])
        reply = await link.handle(.stop(place: "no-such-place"))
        guard case .done(let state) = reply else { return XCTFail("\(reply)") }
        XCTAssertEqual(state.sessions.count, 2, "a place where nothing plays stops nothing")
        reply = await link.handle(.stop())
        XCTAssertEqual(reply.state.sessions, [])
        XCTAssertFalse(model.isPlaying)
    }

    func testBrightnessAndSpeedGoToTheNamedShowIfItPlays() async {
        let model = model()
        let link = link(model)
        await model.start(ShowCatalog.show(id: "campfire")!, in: DemoPlace.kitchen.groupID)
        _ = await link.handle(.play("ocean"))

        var reply = await link.handle(.brightness(40, show: "campfire"))
        XCTAssertEqual(reply.state.sessions.map(\.brightness), [40, 100])
        XCTAssertEqual(model.tuning(for: "campfire").brightness, 0.4, accuracy: 0.001)
        reply = await link.handle(.speed(175, show: "campfire"))
        XCTAssertEqual(reply.state.sessions.map(\.speed), [175, 100])
        reply = await link.handle(.brightness(70))
        XCTAssertEqual(reply.state.sessions.map(\.brightness), [40, 70], "without a name: the show of the current place")

        reply = await link.handle(.brightness(40, show: "zen"))
        guard case .refused(.notPlaying, _) = reply else { return XCTFail("\(reply)") }
        XCTAssertEqual(model.tunings["zen"], nil, "a show that does not play is not changed from the watch")
        model.stopAll()
    }

    // MARK: - Messages as they arrive

    func testAMessageIsAnsweredInTheWatchesForm() async {
        let model = model()
        let session = FakeSession()
        let link = link(model, session: session)
        let answer = await link.answer(WatchCommand.play("aurora").dictionary)
        guard case .done(let state) = WatchReply(dictionary: answer) else { return XCTFail("\(answer)") }
        XCTAssertEqual(state.playingID, "aurora")
        XCTAssertEqual(session.last?.playingID, "aurora", "The application context follows")
        model.stopAll()
    }

    func testNonsenseIsRefusedAndChangesNothing() async {
        let model = model()
        let link = link(model)
        let messages: [[String: Any]] = [
            [:],
            ["do": "play"],
            ["v": 1, "do": "pair", "host": "192.0.2.1"],
            ["v": 1, "do": "play", "show": ["aurora"]],
            ["v": "1", "do": "stop"],
        ]
        for message in messages {
            let answer = await link.answer(message)
            guard case .refused(.unknownCommand, _) = WatchReply(dictionary: answer) else { return XCTFail("\(message): \(answer)") }
        }
        XCTAssertNil(model.activeShowID)
    }

    // MARK: - The application context

    func testTheStateIsSentOncePerChange() async {
        let model = model()
        let session = FakeSession()
        let link = link(model, session: session)
        link.publish()
        link.publish()
        XCTAssertEqual(session.contexts.count, 1)
        _ = await link.answer(WatchCommand.play("ocean").dictionary)
        XCTAssertEqual(session.contexts.count, 2)
        XCTAssertEqual(session.last?.playingID, "ocean")
        _ = await link.answer(WatchCommand.state.dictionary)
        XCTAssertEqual(session.contexts.count, 2)
        _ = await link.answer(WatchCommand.stop().dictionary)
        XCTAssertEqual(session.contexts.count, 3)
        XCTAssertNil(session.last?.playingID)
    }

    func testLeavingTheScreenIsTold() {
        let session = FakeSession()
        let link = link(model(), session: session)
        link.publish()
        XCTAssertEqual(session.last?.isOnScreen, true)
        link.setOnScreen(false)
        XCTAssertEqual(session.last?.isOnScreen, false)
        XCTAssertEqual(session.last?.canPlay, false)
        link.setOnScreen(true)
        XCTAssertEqual(session.last?.isOnScreen, true)
    }

    func testNothingIsSentWhileThereIsNoWatch() {
        let session = FakeSession()
        session.canSend = false
        let link = link(model(), session: session)
        link.publish()
        XCTAssertTrue(session.contexts.isEmpty)
        // The watch app was installed: it is told from the start.
        session.canSend = true
        link.sessionChanged()
        XCTAssertEqual(session.contexts.count, 1)
    }
}
#endif
