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
        lights: 4
    )

    func testAStateComesBackAsItWent() {
        XCTAssertEqual(WatchState(dictionary: state.dictionary), state)
        var idle = state
        idle.playingID = nil
        idle.place = nil
        idle.link = .demo
        XCTAssertEqual(WatchState(dictionary: idle.dictionary), idle)
        XCTAssertNil(idle.dictionary["playing"])
        XCTAssertNil(idle.dictionary["place"])
    }

    func testAStateHoldsOnlyWhatWatchConnectivityCarries() {
        XCTAssertTrue(PropertyListSerialization.propertyList(state.dictionary, isValidFor: .binary))
        XCTAssertTrue(PropertyListSerialization.propertyList(WatchReply.refused(.notOnScreen, state).dictionary, isValidFor: .binary))
        for command in [WatchCommand.state, .play("aurora"), .stop, .brightness(40), .speed(125)] {
            XCTAssertTrue(PropertyListSerialization.propertyList(command.dictionary, isValidFor: .binary))
        }
    }

    func testCommandsComeBackAsTheyWent() {
        for command in [WatchCommand.state, .play("custom-1"), .stop, .brightness(40), .speed(125)] {
            XCTAssertEqual(WatchCommand(dictionary: command.dictionary), command)
        }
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

    func testTheRangesAreTheAppsOwn() {
        XCTAssertEqual(Double(WatchWire.brightnessRange.lowerBound) / 100, ShowTuning.brightnessRange.lowerBound)
        XCTAssertEqual(Double(WatchWire.brightnessRange.upperBound) / 100, ShowTuning.brightnessRange.upperBound)
        XCTAssertEqual(Double(WatchWire.speedRange.lowerBound) / 100, ShowTuning.speedRange.lowerBound)
        XCTAssertEqual(Double(WatchWire.speedRange.upperBound) / 100, ShowTuning.speedRange.upperBound)
    }
}
