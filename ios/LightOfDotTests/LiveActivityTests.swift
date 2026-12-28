import XCTest
@testable import LightOfDot

final class LiveActivityTests: XCTestCase {
    #if os(iOS)
    func testColoursAreSentAsHex() {
        XCTAssertEqual(ShowActivityController.hex(RGB(r: 1, g: 0, b: 0)), 0xFF0000)
        XCTAssertEqual(ShowActivityController.hex(RGB(r: 0, g: 0.5, b: 1)), 0x0080FF)
        XCTAssertEqual(ShowActivityController.hex(RGB(r: 2, g: -1, b: 0)), 0xFF0000, "values outside 0...1 are brought inside")
    }

    private func status(
        _ show: String, in place: String, paused: Bool = false, onBridge: Bool = false, at seconds: TimeInterval = 1_000
    ) -> PlaybackStatus {
        PlaybackStatus(
            placeID: "id-" + place,
            showID: show,
            showName: show.capitalized,
            colors: [RGB(hex: 0x00E5A0), RGB(hex: 0x7C4DFF)],
            place: place,
            isOnScreenOnly: false,
            lightCount: 3,
            isPaused: paused,
            isOnBridge: onBridge,
            startedAt: Date(timeIntervalSince1970: seconds)
        )
    }

    func testStateCarriesWhatIsPlaying() {
        let state = ShowActivityController.state(for: [status("aurora", in: "Office", paused: true)])
        XCTAssertEqual(state.placeCount, 1)
        XCTAssertEqual(state.others, 0)
        XCTAssertEqual(state.places.count, 1)
        let place = state.latest
        XCTAssertEqual(place?.id, "id-Office")
        XCTAssertEqual(place?.showID, "aurora")
        XCTAssertEqual(place?.showName, "Aurora")
        XCTAssertEqual(place?.colors, [0x00E5A0, 0x7C4DFF])
        XCTAssertEqual(place?.place, "Office")
        XCTAssertEqual(place?.lightCount, 3)
        XCTAssertEqual(place?.startedAt, Date(timeIntervalSince1970: 1_000))
        XCTAssertTrue(state.isPaused)
    }

    func testStateListsThePlacesInTheOrderTheyWereStarted() {
        let state = ShowActivityController.state(for: [
            status("aurora", in: "Office", at: 1), status("ocean", in: "Kitchen", at: 2),
        ])
        XCTAssertEqual(state.places.map(\.place), ["Office", "Kitchen"])
        XCTAssertEqual(state.placeCount, 2)
        XCTAssertEqual(state.latest?.showID, "ocean", "where there is room for one, the one started last")
        XCTAssertEqual(state.others, 1, "with the number of the others")
        XCTAssertFalse(state.isPaused)
    }

    func testMorePlacesThanRowsKeepsTheOnesStartedLastAndTheirNumber() {
        let playback = (1...5).map { status("show\($0)", in: "Place \($0)", at: TimeInterval($0)) }
        let state = ShowActivityController.state(for: playback)
        XCTAssertEqual(state.places.map(\.place), ["Place 3", "Place 4", "Place 5"])
        XCTAssertEqual(state.placeCount, 5)
        XCTAssertEqual(state.latest?.place, "Place 5")
        XCTAssertEqual(state.others, 4)
    }

    func testTheActivityIsPausedOnlyWhenEveryPlaceIs() {
        let mixed = ShowActivityController.state(for: [status("aurora", in: "Office", paused: true), status("ocean", in: "Kitchen")])
        XCTAssertFalse(mixed.isPaused)
        let all = ShowActivityController.state(for: [status("aurora", in: "Office", paused: true), status("ocean", in: "Kitchen", paused: true)])
        XCTAssertTrue(all.isPaused)
    }

    // MARK: - A show the Hue Bridge carries on (spec/on-the-bridge.md)

    func testACarriedPlaceIsOnTheBridgeAndNotPaused() {
        let state = ShowActivityController.state(for: [status("aurora", in: "Office", onBridge: true)])
        XCTAssertEqual(state.latest?.isOnBridge, true)
        XCTAssertFalse(state.isPaused)
        XCTAssertTrue(state.isOnBridge)
        XCTAssertEqual(state.statusLine, "Office · On the bridge", "where it said Paused before shows went on without the app")
        XCTAssertEqual(state.stateWord, "On the bridge")
        XCTAssertEqual(state.latest?.startedAt, Date(timeIntervalSince1970: 1_000), "its clock runs on: the show plays")
    }

    func testTheLinesSayWhatPlaysWhatIsPausedAndWhatTheBridgeHas() {
        let playing = ShowActivityController.state(for: [status("aurora", in: "Office")])
        XCTAssertEqual(playing.statusLine, "Office · 3 lights")
        XCTAssertEqual(playing.stateWord, "Playing")
        XCTAssertFalse(playing.isOnBridge)

        let paused = ShowActivityController.state(for: [status("aurora", in: "Office", paused: true)])
        XCTAssertEqual(paused.statusLine, L10n.livePausedOpenApp)
        XCTAssertEqual(paused.stateWord, "Paused")

        let several = ShowActivityController.state(for: [
            status("aurora", in: "Office", onBridge: true, at: 1), status("ocean", in: "Kitchen", onBridge: true, at: 2),
        ])
        XCTAssertTrue(several.isOnBridge)
        XCTAssertEqual(several.headline, L10n.commonTwoParts(first: L10n.playingInPlaces(2), second: "On the bridge"))
        XCTAssertEqual(
            several.statusLine, L10n.commonTwoParts(first: L10n.playingPlaceAndOthers(place: "Kitchen", count: 1), second: "On the bridge")
        )

        // One place is the bridge's and one waits for the app (the show that listens, say).
        let mixed = ShowActivityController.state(for: [
            status("aurora", in: "Office", onBridge: true, at: 1), status("sound", in: "Kitchen", paused: true, at: 2),
        ])
        XCTAssertFalse(mixed.isPaused)
        XCTAssertTrue(mixed.isOnBridge, "what plays, the bridge plays")
        XCTAssertEqual(mixed.headline, L10n.commonTwoParts(first: L10n.playingInPlaces(2), second: "On the bridge"))

        let app = ShowActivityController.state(for: [status("aurora", in: "Office", at: 1), status("ocean", in: "Kitchen", at: 2)])
        XCTAssertEqual(app.headline, L10n.playingInPlaces(2))
        XCTAssertEqual(app.statusLine, L10n.playingPlaceAndOthers(place: "Kitchen", count: 1))
    }

    func testAnActivityOfAnEarlierVersionIsStillRead() throws {
        let place = ShowActivityAttributes.ContentState.Place(
            id: "id-Office", showID: "aurora", showName: "Aurora", colors: [0x00E5A0], place: "Office", isOnScreenOnly: false,
            lightCount: 3, isPaused: false, isOnBridge: true, startedAt: Date(timeIntervalSince1970: 1_000)
        )
        let data = try JSONEncoder().encode(place)
        XCTAssertEqual(try JSONDecoder().decode(ShowActivityAttributes.ContentState.Place.self, from: data), place)
        // Without a word about the bridge, as the app wrote it before.
        var old = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        old["isOnBridge"] = nil
        let read = try JSONDecoder().decode(ShowActivityAttributes.ContentState.Place.self, from: JSONSerialization.data(withJSONObject: old))
        XCTAssertFalse(read.isOnBridge)
        XCTAssertEqual(read.showName, "Aurora")
    }

    @MainActor
    func testTheModelSaysOnTheBridgeFromTheMomentTheBridgeIsAsked() async {
        let model = AppModel(storage: Storage(defaults: UserDefaults(suiteName: "live-\(UUID().uuidString)")!))
        model.enterDemo()
        var reported: [[PlaybackStatus]] = []
        model.onPlaybackChanged = { reported.append($0) }
        model.showAsCarried(showID: "campfire", in: DemoPlace.kitchen.groupID)
        XCTAssertEqual(reported.last?.map(\.isOnBridge), [true])
        XCTAssertEqual(reported.last?.map(\.isPaused), [false])
        XCTAssertEqual(ShowActivityController.state(for: reported.last ?? []).statusLine, "Demo kitchen · On the bridge")
        model.stop(placeID: DemoPlace.kitchen.groupID)
        XCTAssertEqual(reported.last?.count, 0, "its Stop button ends it")
    }

    func testTheStopButtonNamesItsPlaceOrNone() {
        XCTAssertNil(StopShowActivityIntent().placeID, "stops the shows of every place")
        XCTAssertEqual(StopShowActivityIntent(placeID: "id-Office").placeID, "id-Office")
    }
    #endif

    func testShowLinksRoundTrip() throws {
        let url = try XCTUnwrap(DeepLink.show(id: "custom-1a2b"))
        XCTAssertEqual(url.absoluteString, "lightofhuedot://show/custom-1a2b")
        XCTAssertEqual(DeepLink.showID(from: url), "custom-1a2b")
        XCTAssertNil(DeepLink.placeID(from: url))
    }

    func testAShowLinkCanNameThePlaceItPlaysIn() throws {
        let url = try XCTUnwrap(DeepLink.show(id: "aurora", placeID: "demo-kitchen"))
        XCTAssertEqual(url.absoluteString, "lightofhuedot://show/aurora?place=demo-kitchen")
        XCTAssertEqual(DeepLink.showID(from: url), "aurora")
        XCTAssertEqual(DeepLink.placeID(from: url), "demo-kitchen")
        XCTAssertNil(DeepLink.placeID(from: try XCTUnwrap(URL(string: "lightofhuedot://show/aurora?place="))))
        XCTAssertNil(DeepLink.placeID(from: try XCTUnwrap(URL(string: "https://example.com/show/aurora?place=x"))))
    }

    @MainActor
    func testOpeningAShowLinkWithAPlaceMakesItTheCurrentPlaceAndStartsNothing() async {
        let model = AppModel(storage: Storage(defaults: UserDefaults(suiteName: "live-\(UUID().uuidString)")!))
        model.enterDemo()
        let opened = await model.reveal(showID: "aurora", placeID: DemoPlace.bedroom.groupID)
        XCTAssertTrue(opened)
        XCTAssertEqual(model.selectedGroup?.id, DemoPlace.bedroom.groupID)
        XCTAssertFalse(model.isPlaying)
        _ = await model.reveal(showID: "aurora", placeID: "gone")
        XCTAssertEqual(model.selectedGroup?.id, DemoPlace.bedroom.groupID, "a place that is not there changes nothing")
    }

    func testOtherLinksAreNotShows() throws {
        XCTAssertNil(DeepLink.showID(from: try XCTUnwrap(URL(string: "lightofhuedot://play/aurora"))), "a link never starts a show")
        XCTAssertNil(DeepLink.showID(from: try XCTUnwrap(URL(string: "lightofhuedot://show/"))))
        XCTAssertNil(DeepLink.showID(from: try XCTUnwrap(URL(string: "https://example.com/show/aurora"))))
        XCTAssertEqual(DeepLink.showID(from: try XCTUnwrap(URL(string: "LIGHTOFHUEDOT://SHOW/aurora"))), "aurora")
    }

    @MainActor
    func testModelReportsPlaybackFromStartToStop() async {
        let model = AppModel(storage: Storage(defaults: UserDefaults(suiteName: "live-\(UUID().uuidString)")!))
        model.enterDemo()
        var reports: [[PlaybackStatus]] = []
        model.onPlaybackChanged = { reports.append($0) }

        XCTAssertEqual(model.playback, [])
        _ = await model.play(showID: "aurora")
        XCTAssertEqual(reports.count, 1)
        XCTAssertEqual(reports.last?.map(\.showID), ["aurora"])
        XCTAssertEqual(reports.last?.first?.isPaused, false)
        XCTAssertEqual(reports.last?.first?.isOnScreenOnly, true, "demo mode plays on no light")
        XCTAssertEqual(reports.last?.first?.placeID, DemoPlace.room.groupID)
        XCTAssertEqual(reports.last?.first?.lightCount, AppModel.demoDotCount)

        model.setForeground(false)
        XCTAssertEqual(reports.last?.first?.isPaused, true)
        model.setForeground(true)
        XCTAssertEqual(reports.last?.first?.isPaused, false)

        model.stopAll()
        XCTAssertEqual(reports.count, 4)
        XCTAssertEqual(reports.last, [])
        model.stopAll()
        XCTAssertEqual(reports.count, 4, "stopping when nothing plays reports nothing")
    }

    @MainActor
    func testModelReportsEveryPlaceInTheOrderItWasStarted() async {
        let model = AppModel(storage: Storage(defaults: UserDefaults(suiteName: "live-\(UUID().uuidString)")!))
        model.enterDemo()
        var reports: [[PlaybackStatus]] = []
        model.onPlaybackChanged = { reports.append($0) }

        await model.start(ShowCatalog.show(id: "aurora")!, in: DemoPlace.kitchen.groupID)
        await model.start(ShowCatalog.show(id: "ocean")!, in: DemoPlace.room.groupID)
        XCTAssertEqual(reports.last?.map(\.placeID), [DemoPlace.kitchen.groupID, DemoPlace.room.groupID])
        XCTAssertEqual(reports.last?.map(\.lightCount), [DemoPlace.kitchen.dotCount, DemoPlace.room.dotCount])
        XCTAssertEqual(reports.last?.latest?.showID, "ocean")
        XCTAssertEqual(reports.last?.others, 1)

        // Starting again in a place that plays moves it to the end: it is the one started last.
        await model.start(ShowCatalog.show(id: "campfire")!, in: DemoPlace.kitchen.groupID)
        XCTAssertEqual(reports.last?.map(\.showID), ["ocean", "campfire"])

        model.stop(placeID: DemoPlace.room.groupID)
        XCTAssertEqual(reports.last?.map(\.showID), ["campfire"])
        model.stop(placeID: DemoPlace.room.groupID)
        XCTAssertEqual(reports.last?.map(\.showID), ["campfire"], "a place where nothing plays stops nothing")
        model.stopAll()
        XCTAssertEqual(reports.last, [])
    }
}
