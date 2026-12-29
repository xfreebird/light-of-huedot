import XCTest
@testable import LightOfDot

/// The form of what the iPhone app and the watch app say to each other (Shared/WatchMessage.swift).
final class WatchMessageTests: XCTestCase {
    private let state = WatchState(
        shows: [
            .init(id: "aurora", name: "Aurora", colors: [0x00E5A0, 0x00B8D9, 0x7C4DFF], isCustom: false),
            .init(id: "custom-1", name: "Movie night", colors: [0x102030], isCustom: true),
        ],
        link: .ready,
        isOnScreen: true,
        playingID: "aurora",
        isPaused: false,
        brightness: 60,
        speed: 150,
        place: "Living room",
        lights: 4,
        sessions: [
            .init(placeID: "r-kitchen", place: "Kitchen", showID: "custom-1", isPaused: true, brightness: 35, speed: 75),
            .init(placeID: "r-living", place: "Living room", showID: "aurora", brightness: 60, speed: 150),
        ]
    )

    func testAStateComesBackAsItWent() {
        XCTAssertEqual(WatchState(dictionary: state.dictionary), state)
        var idle = state
        idle.playingID = nil
        idle.sessions = []
        idle.place = nil
        idle.link = .demo
        XCTAssertEqual(WatchState(dictionary: idle.dictionary), idle)
        XCTAssertNil(idle.dictionary["playing"])
        XCTAssertNil(idle.dictionary["place"])
    }

    func testAStateHoldsOnlyWhatWatchConnectivityCarries() {
        XCTAssertTrue(PropertyListSerialization.propertyList(state.dictionary, isValidFor: .binary))
        XCTAssertTrue(PropertyListSerialization.propertyList(WatchReply.refused(.notOnScreen, state).dictionary, isValidFor: .binary))
        for command in commands {
            XCTAssertTrue(PropertyListSerialization.propertyList(command.dictionary, isValidFor: .binary))
        }
    }

    private let commands: [WatchCommand] = [
        .state, .play("custom-1"), .stop(), .stop(place: "r-kitchen"), .brightness(40), .brightness(40, show: "aurora"),
        .speed(125), .speed(125, show: "custom-1"),
    ]

    func testCommandsComeBackAsTheyWent() {
        for command in commands {
            XCTAssertEqual(WatchCommand(dictionary: command.dictionary), command)
        }
    }

    // MARK: - Several places

    func testStopWithoutAPlaceMeansAllAndIsWhatAnEarlierWatchSends() {
        XCTAssertEqual(WatchCommand(dictionary: ["v": 1, "do": "stop"]), .stop(place: nil))
        XCTAssertNil(WatchCommand.stop().dictionary["place"])
        XCTAssertEqual(WatchCommand.stop(place: "r-kitchen").dictionary["place"] as? String, "r-kitchen")
    }

    func testAPlaceThatCannotBeReadDoesNotTurnStopThisOneIntoStopAll() {
        XCTAssertNil(WatchCommand(dictionary: ["v": 1, "do": "stop", "place": 7]))
        XCTAssertNil(WatchCommand(dictionary: ["v": 1, "do": "stop", "place": ""]))
        XCTAssertNil(WatchCommand(dictionary: ["v": 1, "do": "stop", "place": String(repeating: "x", count: 500)]))
    }

    func testBrightnessAndSpeedWithoutAShowAreWhatAnEarlierWatchSends() {
        XCTAssertEqual(WatchCommand(dictionary: ["v": 1, "do": "brightness", "percent": 40]), .brightness(40, show: nil))
        XCTAssertEqual(WatchCommand(dictionary: ["v": 1, "do": "speed", "percent": 125]), .speed(125, show: nil))
    }

    func testPlacesOfSeveralBridgesAreGroupedAsOnTheIPhone() throws {
        func playing(_ id: String, on bridge: String?) -> WatchState.Playing {
            WatchState.Playing(placeID: id, place: id, showID: "zen", bridge: bridge)
        }
        var state = WatchState(
            shows: [WatchState.Show(id: "zen", name: "Zen", colors: [], isCustom: false)], link: .ready,
            sessions: [playing("a/1", on: "Upstairs"), playing("b/1", on: "Downstairs"), playing("a/2", on: "Upstairs")],
            bridges: ["Upstairs", "Attic", "Downstairs"]
        )
        let read = try XCTUnwrap(WatchState(dictionary: state.dictionary))
        XCTAssertEqual(read, state)
        XCTAssertEqual(read.groups.map(\.bridge), ["Upstairs", "Downstairs"], "in the iPhone's order, without a bridge where nothing plays")
        XCTAssertEqual(read.groups.map { $0.sessions.map(\.placeID) }, [["a/2", "a/1"], ["b/1"]], "the one started last first")

        // With one bridge, and from an iPhone app that knew one, nothing names it.
        state.bridges = []
        state.sessions = [playing("1", on: nil), playing("2", on: nil)]
        XCTAssertNil(state.dictionary["bridges"])
        XCTAssertEqual(state.groups.map(\.bridge), [nil])
        XCTAssertEqual(state.groups.first?.sessions.map(\.placeID), ["2", "1"])
    }

    func testThePlayingPlacesTravelInTheOrderTheyWereStarted() {
        let read = WatchState(dictionary: state.dictionary)
        XCTAssertEqual(read?.sessions.map(\.placeID), ["r-kitchen", "r-living"])
        XCTAssertEqual(read?.sessions.map(\.place), ["Kitchen", "Living room"])
        XCTAssertEqual(read?.sessions.first, state.sessions.first)
        XCTAssertEqual(read?.playing?.name, "Aurora", "where there is room for one")
    }

    func testAnEarlierWatchStillReadsTheOneShow() {
        // It knows nothing of "places" and reads what it always read.
        let sent = state.dictionary
        XCTAssertEqual(sent["playing"] as? String, "aurora")
        XCTAssertEqual(sent["brightness"] as? Int, 60)
        XCTAssertEqual(sent["speed"] as? Int, 150)
        XCTAssertEqual(sent["paused"] as? Bool, false)
    }

    func testAnEarlierIPhoneAppsOneShowIsTheOneSession() {
        var sent = state.dictionary
        sent["places"] = nil
        let read = WatchState(dictionary: sent)
        XCTAssertEqual(read?.sessions, [.init(placeID: "", place: "Living room", showID: "aurora", isPaused: false, brightness: 60, speed: 150)])
        sent["playing"] = nil
        XCTAssertEqual(WatchState(dictionary: sent)?.sessions, [])
    }

    func testPlayingPlacesAreBroughtIntoRangeWhenRead() {
        var raw = state.dictionary
        raw["places"] = [
            ["id": "r1", "name": String(repeating: "K", count: 400), "show": "aurora", "brightness": 900, "speed": -4],
            ["id": "r1", "name": "Twice", "show": "custom-1"],
            ["id": "r2", "name": "No such show", "show": "gone"],
            ["id": "", "name": "No id", "show": "aurora"],
            ["name": "No id at all", "show": "aurora"],
            ["id": "r3", "show": "custom-1"],
        ] as [[String: Any]]
        let read = WatchState(dictionary: raw)
        XCTAssertEqual(read?.sessions.map(\.placeID), ["r1", "r3"])
        XCTAssertEqual(read?.sessions.first?.place.count, WatchWire.nameLimit)
        XCTAssertEqual(read?.sessions.first?.brightness, 100)
        XCTAssertEqual(read?.sessions.first?.speed, 25)
        XCTAssertEqual(read?.sessions.last, .init(placeID: "r3", place: "", showID: "custom-1"))
    }

    func testALongListOfPlacesIsCut() {
        var many = state
        many.sessions = (0..<40).map { .init(placeID: "r\($0)", place: "Room \($0)", showID: "aurora") }
        XCTAssertEqual((many.dictionary["places"] as? [[String: Any]])?.count, WatchWire.placeLimit)
        XCTAssertEqual(WatchState(dictionary: many.dictionary)?.sessions.count, WatchWire.placeLimit)
    }

    func testRepliesComeBackAsTheyWent() {
        XCTAssertEqual(WatchReply(dictionary: WatchReply.done(state).dictionary), .done(state))
        for why in [WatchReply.Refusal.notOnScreen, .notConnected, .unknownShow, .noLights, .unreachable, .microphoneDenied, .notPlaying, .unknownCommand] {
            XCTAssertEqual(WatchReply(dictionary: WatchReply.refused(why, state).dictionary), .refused(why, state))
        }
    }

    func testWhatIsNotACommandIsNotRead() {
        XCTAssertNil(WatchCommand(dictionary: [:]))
        XCTAssertNil(WatchCommand(dictionary: ["do": "play", "show": "aurora"]), "No version")
        XCTAssertNil(WatchCommand(dictionary: ["v": 1, "do": "play"]), "No show")
        XCTAssertNil(WatchCommand(dictionary: ["v": 1, "do": "play", "show": ""]))
        XCTAssertNil(WatchCommand(dictionary: ["v": 1, "do": "play", "show": 7]))
        XCTAssertNil(WatchCommand(dictionary: ["v": 1, "do": "play", "show": String(repeating: "x", count: 500)]))
        XCTAssertNil(WatchCommand(dictionary: ["v": 1, "do": "brightness", "percent": "all"]))
        XCTAssertNil(WatchCommand(dictionary: ["v": 1, "do": "pair"]))
        XCTAssertNil(WatchCommand(dictionary: ["v": 0, "do": "stop"]))
    }

    func testALaterVersionIsReadForWhatIsKnown() {
        var later = WatchCommand.play("aurora").dictionary
        later["v"] = 3
        later["fade"] = 2
        XCTAssertEqual(WatchCommand(dictionary: later), .play("aurora"))

        var laterState = state.dictionary
        laterState["v"] = 2
        laterState["weather"] = "fine"
        XCTAssertEqual(WatchState(dictionary: laterState), state)
    }

    func testAStateIsBroughtIntoRangeWhenRead() {
        var raw = state.dictionary
        raw["brightness"] = 900
        raw["speed"] = -4
        raw["lights"] = -2
        raw["playing"] = "not-in-the-list"
        raw["shows"] = [
            ["id": "aurora", "name": String(repeating: "A", count: 400), "colors": [0x1FFFFFF, -5, 1, 2, 3, 4, 5, 6, 7], "custom": false],
            ["id": "aurora", "name": "Twice", "colors": [], "custom": false],
            ["id": "", "name": "No id"],
            ["name": "No id at all"],
            ["id": "plain", "name": "Plain"],
        ] as [[String: Any]]
        let read = WatchState(dictionary: raw)
        XCTAssertEqual(read?.brightness, 100)
        XCTAssertEqual(read?.speed, 25)
        XCTAssertEqual(read?.lights, 0)
        XCTAssertNil(read?.playingID)
        XCTAssertEqual(read?.shows.map(\.id), ["aurora", "plain"])
        XCTAssertEqual(read?.shows.first?.name.count, WatchWire.nameLimit)
        XCTAssertEqual(read?.shows.first?.colors, [0xFFFFFF, 0, 1, 2, 3, 4])
        XCTAssertEqual(read?.shows.last?.isCustom, false)
    }

    func testWhatIsNotAStateIsNotRead() {
        XCTAssertNil(WatchState(dictionary: [:]))
        XCTAssertNil(WatchState(dictionary: ["v": 1, "shows": "many", "link": "ready"]))
        XCTAssertNil(WatchState(dictionary: ["v": 1, "shows": [[String: Any]](), "link": "elsewhere"]))
        XCTAssertNil(WatchReply(dictionary: ["ok": true]))
    }

    func testALongListIsCut() {
        var long = state
        long.shows = (0..<500).map { .init(id: "custom-\($0)", name: "Show \($0)", colors: [0xFFFFFF], isCustom: true) }
        long.playingID = nil
        long.sessions = []
        XCTAssertEqual((long.dictionary["shows"] as? [[String: Any]])?.count, WatchWire.showLimit)
        XCTAssertEqual(WatchState(dictionary: long.dictionary)?.shows.count, WatchWire.showLimit)
    }

    func testAnUnknownRefusalIsStillARefusal() {
        var raw = WatchReply.refused(.noLights, state).dictionary
        raw["why"] = "moonPhase"
        XCTAssertEqual(WatchReply(dictionary: raw), .refused(.unknownCommand, state))
    }

    func testShowsCanBeAskedForOnlyWithTheAppOnScreenAndSomethingToPlayOn() {
        XCTAssertTrue(state.canPlay)
        var away = state
        away.isOnScreen = false
        XCTAssertFalse(away.canPlay)
        var bare = state
        bare.link = .noBridge
        XCTAssertFalse(bare.canPlay)
        var demo = state
        demo.link = .demo
        XCTAssertTrue(demo.canPlay)
    }

    // MARK: - A show the Hue Bridge carries on (spec/on-the-bridge.md)

    func testAStateSaysWhatTheBridgeCarriesAndWhetherAShowCanStartOffScreen() {
        var carried = state
        carried.isOnScreen = false
        carried.startsOffScreen = true
        carried.isOnBridge = true
        carried.sessions[1].isOnBridge = true
        let read = WatchState(dictionary: carried.dictionary)
        XCTAssertEqual(read, carried)
        XCTAssertEqual(read?.sessions.map(\.isOnBridge), [false, true])
        XCTAssertEqual(read?.canPlay, true, "the bridge carries a show from the start, so one can be asked for")
        XCTAssertTrue(PropertyListSerialization.propertyList(carried.dictionary, isValidFor: .binary))

        var bare = carried
        bare.link = .noBridge
        XCTAssertFalse(bare.canPlay)
    }

    func testAnIPhoneAppFromBeforeSaysNothingOfTheBridge() {
        var raw = state.dictionary
        raw["offScreen"] = nil
        raw["bridge"] = nil
        raw["onScreen"] = false
        raw["places"] = (raw["places"] as? [[String: Any]])?.map { place in
            var old = place
            old["bridge"] = nil
            return old
        }
        let read = WatchState(dictionary: raw)
        XCTAssertEqual(read?.startsOffScreen, false)
        XCTAssertEqual(read?.isOnBridge, false)
        XCTAssertEqual(read?.sessions.map(\.isOnBridge), [false, false])
        XCTAssertEqual(read?.canPlay, false, "as it was: only with the app on the iPhone's screen")
    }

    func testTheRangesAreTheAppsOwn() {
        XCTAssertEqual(Double(WatchWire.brightnessRange.lowerBound) / 100, ShowTuning.brightnessRange.lowerBound)
        XCTAssertEqual(Double(WatchWire.brightnessRange.upperBound) / 100, ShowTuning.brightnessRange.upperBound)
        XCTAssertEqual(Double(WatchWire.speedRange.lowerBound) / 100, ShowTuning.speedRange.lowerBound)
        XCTAssertEqual(Double(WatchWire.speedRange.upperBound) / 100, ShowTuning.speedRange.upperBound)
    }
}
