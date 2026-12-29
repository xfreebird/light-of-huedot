import XCTest
@testable import LightOfDot

/// Which places play which shows and whose record of a light it is (Shows/PlaceBoard.swift), by the rules
/// of spec/rooms.md, sections 1 and 3.
final class PlaceBoardTests: XCTestCase {
    private func place(_ id: String, _ lights: [String], group: String? = nil) -> HueGroup {
        HueGroup(id: id, name: id.capitalized, kind: .room, lightIDs: lights, groupedLightID: group)
    }

    /// A light as the bridge reported it before any show, told apart by its brightness.
    private func light(_ id: String, brightness: Double = 40) -> HueLight {
        var light = HueLight(id: id, name: id, deviceID: "d-" + id, supportsDimming: true, supportsColor: true, supportsColorTemperature: false)
        light.isOn = true
        light.brightness = brightness
        return light
    }

    private func time(_ seconds: TimeInterval) -> Date {
        Date(timeIntervalSince1970: seconds)
    }

    // MARK: - Places and their shows

    func testPlacesThatShareNoLightPlayAtTheSameTimeInTheOrderTheyWereStarted() {
        var board = PlaceBoard()
        XCTAssertTrue(board.isEmpty)
        let first = board.start(showID: "aurora", in: place("living", ["a", "b"]), at: time(1))
        let second = board.start(showID: "ocean", in: place("kitchen", ["c"]), at: time(2))

        XCTAssertNil(first.replaced)
        XCTAssertEqual(first.stopped, [])
        XCTAssertEqual(first.unrecorded, ["a", "b"])
        XCTAssertEqual(second.stopped, [], "the first place plays on")
        XCTAssertEqual(second.unrecorded, ["c"])
        XCTAssertEqual(board.playing.map(\.id), ["living", "kitchen"])
        XCTAssertEqual(board.playing.map(\.showID), ["aurora", "ocean"])
        XCTAssertEqual(board.playing.map(\.startedAt), [time(1), time(2)], "each place has its own start time")
        XCTAssertEqual(board.playing(in: "kitchen")?.showID, "ocean")
        XCTAssertNil(board.playing(in: "hall"))
    }

    func testAtMostOneShowPlaysInAPlaceAndReplacingKeepsTheRecord() {
        var board = PlaceBoard()
        _ = board.start(showID: "aurora", in: place("living", ["a", "b"]), at: time(1))
        board.record([light("a", brightness: 11), light("b", brightness: 22)])
        _ = board.start(showID: "campfire", in: place("kitchen", ["c"]), at: time(2))

        let again = board.start(showID: "ocean", in: place("living", ["a", "b"]), at: time(3))
        XCTAssertEqual(again.replaced?.showID, "aurora")
        XCTAssertEqual(again.stopped, [])
        XCTAssertEqual(again.putBack, [], "the lights are not put back in between")
        XCTAssertEqual(again.unrecorded, [], "the record is the one from before the first show")
        XCTAssertEqual(board.playing.map(\.showID), ["campfire", "ocean"], "it is now the one started last")

        // What the bridge says the lights look like in the middle of a show is not taken for a record.
        board.record([light("a", brightness: 99), light("b", brightness: 99)])
        XCTAssertEqual(board.stop(placeID: "living")?.putBack.map(\.brightness), [11, 22])
    }

    func testALightIsDrivenByOneShowAtMost() {
        var board = PlaceBoard()
        _ = board.start(showID: "aurora", in: place("living", ["a", "b"]), at: time(1))
        _ = board.start(showID: "ocean", in: place("kitchen", ["c", "d"]), at: time(2))
        _ = board.start(showID: "zen", in: place("bedroom", ["e"]), at: time(3))

        // A zone with a light of the living room and one of the kitchen: both stop first, the bedroom plays on.
        let zone = board.start(showID: "campfire", in: place("downstairs", ["b", "c"]), at: time(4))
        XCTAssertEqual(zone.stopped.map(\.id), ["living", "kitchen"])
        XCTAssertNil(zone.replaced)
        XCTAssertEqual(board.playing.map(\.id), ["bedroom", "downstairs"])
        let driven = board.playing.flatMap(\.place.lightIDs)
        XCTAssertEqual(driven.count, Set(driven).count, "no light is in two playing places")
    }

    func testTheWholeHomeStopsEveryRoomAndARoomStopsTheWholeHome() {
        var board = PlaceBoard()
        _ = board.start(showID: "aurora", in: place("living", ["a", "b"]), at: time(1))
        _ = board.start(showID: "ocean", in: place("kitchen", ["c"]), at: time(2))
        let home = board.start(showID: "zen", in: place("home", ["a", "b", "c", "d"]), at: time(3))
        XCTAssertEqual(home.stopped.map(\.id), ["living", "kitchen"])
        XCTAssertEqual(board.playing.map(\.id), ["home"])

        let room = board.start(showID: "campfire", in: place("kitchen", ["c"]), at: time(4))
        XCTAssertEqual(room.stopped.map(\.id), ["home"])
        XCTAssertEqual(board.playing.map(\.id), ["kitchen"])
    }

    func testTheLightsOfAllPlayingPlacesAreCounted() {
        var board = PlaceBoard()
        XCTAssertEqual(board.lightCount(on: ""), 0)
        _ = board.start(showID: "aurora", in: place("living", ["a", "b", "c"]), at: time(1))
        XCTAssertEqual(board.lightCount(on: ""), 3)
        _ = board.start(showID: "ocean", in: place("kitchen", ["d", "e"]), at: time(2))
        XCTAssertEqual(board.lightCount(on: ""), 5)
        _ = board.stop(placeID: "living")
        XCTAssertEqual(board.lightCount(on: ""), 2)
    }

    // MARK: - Putting the lights back

    func testStoppingAPlacePutsItsLightsBackAsTheyWereAndLeavesTheOthers() {
        var board = PlaceBoard()
        _ = board.start(showID: "aurora", in: place("living", ["a", "b"]), at: time(1))
        board.record([light("b", brightness: 22), light("a", brightness: 11), light("z", brightness: 1)])
        _ = board.start(showID: "ocean", in: place("kitchen", ["c"]), at: time(2))
        board.record([light("c", brightness: 33)])
        XCTAssertNil(board.records["z"], "a light no playing place drives is not recorded")

        let stopped = board.stop(placeID: "living")
        XCTAssertEqual(stopped?.playing.showID, "aurora")
        XCTAssertEqual(stopped?.putBack.map(\.id), ["a", "b"], "in the place's own order")
        XCTAssertEqual(stopped?.putBack.map(\.brightness), [11, 22])
        XCTAssertEqual(board.playing.map(\.id), ["kitchen"])
        XCTAssertEqual(Array(board.records.keys), ["c"])
        XCTAssertNil(board.stop(placeID: "living"), "nothing plays there any more")
    }

    func testWhenAnotherPlaceTakesSomeLightsOnlyTheOthersArePutBackAndTheRecordMoves() {
        var board = PlaceBoard()
        _ = board.start(showID: "aurora", in: place("living", ["a", "b", "c"]), at: time(1))
        board.record([light("a", brightness: 11), light("b", brightness: 22), light("c", brightness: 33)])

        // A zone inside the room takes b and c, and has d of its own.
        let zone = board.start(showID: "ocean", in: place("corner", ["b", "c", "d"]), at: time(2))
        XCTAssertEqual(zone.stopped.map(\.id), ["living"])
        XCTAssertEqual(zone.putBack.map(\.id), ["a"], "only the light the new place did not take")
        XCTAssertEqual(zone.putBack.first?.brightness, 11)
        XCTAssertEqual(zone.unrecorded, ["d"], "b and c keep the record of their original state")

        // In the middle of the first show the bridge reports what the show made of b and c: not a record.
        board.record([light("b", brightness: 90), light("c", brightness: 90), light("d", brightness: 44)])
        let stopped = board.stop(placeID: "corner")
        XCTAssertEqual(stopped?.putBack.map(\.id), ["b", "c", "d"])
        XCTAssertEqual(stopped?.putBack.map(\.brightness), [22, 33, 44], "what they were before any show")
        XCTAssertTrue(board.records.isEmpty)
    }

    func testARecordMovesOnThroughSeveralPlaces() {
        var board = PlaceBoard()
        _ = board.start(showID: "aurora", in: place("living", ["a", "b"]), at: time(1))
        board.record([light("a", brightness: 11), light("b", brightness: 22)])
        let home = board.start(showID: "ocean", in: place("home", ["a", "b", "c"]), at: time(2))
        XCTAssertEqual(home.putBack, [])
        board.record([light("a", brightness: 70), light("b", brightness: 70), light("c", brightness: 33)])
        let back = board.start(showID: "zen", in: place("living", ["a", "b"]), at: time(3))
        XCTAssertEqual(back.stopped.map(\.id), ["home"])
        XCTAssertEqual(back.putBack.map(\.id), ["c"])
        XCTAssertEqual(back.putBack.first?.brightness, 33)
        XCTAssertEqual(back.unrecorded, [])
        XCTAssertEqual(board.stop(placeID: "living")?.putBack.map(\.brightness), [11, 22])
    }

    func testStopAllPutsEveryPlaceBackInTheOrderTheyWereStarted() {
        var board = PlaceBoard()
        _ = board.start(showID: "aurora", in: place("living", ["a"]), at: time(1))
        _ = board.start(showID: "ocean", in: place("kitchen", ["c"]), at: time(2))
        board.record([light("a", brightness: 11), light("c", brightness: 33)])
        let stopped = board.stopAll()
        XCTAssertEqual(stopped.map(\.playing.id), ["living", "kitchen"])
        XCTAssertEqual(stopped.map { $0.putBack.map(\.brightness) }, [[11], [33]])
        XCTAssertTrue(board.isEmpty)
        XCTAssertEqual(board.stopAll(), [])
    }

    func testAbandoningForgetsEverythingAndPutsNothingBack() {
        var board = PlaceBoard()
        _ = board.start(showID: "aurora", in: place("living", ["a"]), at: time(1))
        board.record([light("a")])
        board.abandon()
        XCTAssertTrue(board.isEmpty)
        XCTAssertTrue(board.records.isEmpty)
        XCTAssertEqual(board.start(showID: "ocean", in: place("living", ["a"]), at: time(2)).unrecorded, ["a"])
    }

    // MARK: - Places the bridge carries (spec/on-the-bridge.md)

    func testAbandoningKeepsThePlacesTheBridgeCarriesWithTheirRecords() {
        var board = PlaceBoard()
        _ = board.start(showID: "aurora", in: place("living", ["a"]), at: time(1))
        _ = board.start(showID: "ocean", in: place("kitchen", ["c"]), at: time(2))
        board.record([light("a", brightness: 11), light("c", brightness: 33)])
        board.abandon(keeping: ["kitchen"])
        XCTAssertEqual(board.playing.map(\.id), ["kitchen"])
        XCTAssertEqual(board.records.keys.sorted(), ["c"])
        XCTAssertEqual(board.records(of: place("kitchen", ["c", "x"])).map(\.brightness), [33], "as far as there is a record")
    }

    func testAPlaceFromAnEarlierRunIsPutBackOnTheBoardWithItsRecords() {
        var board = PlaceBoard()
        _ = board.start(showID: "zen", in: place("bedroom", ["e"]), at: time(5))
        let carried = PlaceBoard.Playing(place: place("kitchen", ["c", "d"]), showID: "ocean", startedAt: time(2))
        XCTAssertTrue(board.resume(carried, records: [light("c", brightness: 33), light("d", brightness: 44), light("z")]))
        XCTAssertEqual(board.playing.map(\.id), ["kitchen", "bedroom"], "in the order the shows were started")
        XCTAssertEqual(board.records.keys.sorted(), ["c", "d"], "only the records of its own lights")
        XCTAssertEqual(board.stop(placeID: "kitchen")?.putBack.map(\.brightness), [33, 44])

        // What plays now comes first: a place that plays, or shares a light with one that does, is left out.
        XCTAssertFalse(board.resume(PlaceBoard.Playing(place: place("bedroom", ["e"]), showID: "ocean", startedAt: time(1)), records: []))
        XCTAssertFalse(board.resume(PlaceBoard.Playing(place: place("corner", ["e", "f"]), showID: "ocean", startedAt: time(1)), records: []))
        XCTAssertEqual(board.playing.map(\.showID), ["zen"])
    }

    func testForgettingAPlacePutsNothingBackAndGivesItsRecords() {
        var board = PlaceBoard()
        _ = board.start(showID: "aurora", in: place("living", ["a", "b"]), at: time(1))
        board.record([light("a", brightness: 11), light("b", brightness: 22)])
        XCTAssertEqual(board.forget(placeID: "living").map(\.brightness), [11, 22])
        XCTAssertTrue(board.isEmpty)
        XCTAssertTrue(board.records.isEmpty)
        XCTAssertEqual(board.forget(placeID: "living"), [])
    }

    func testTheWholeHomeBecomesItsRooms() {
        var board = PlaceBoard()
        let home = HueGroup(id: "home", name: "All lights", kind: .home, lightIDs: ["a", "b", "c", "stray"], groupedLightID: nil)
        _ = board.start(showID: "rainbow", in: home, at: time(3))
        board.record([light("a", brightness: 11), light("b", brightness: 22), light("c", brightness: 33), light("stray", brightness: 99)])
        let orphans = board.split(placeID: "home", into: [place("living", ["a", "b"]), place("kitchen", ["c"])])
        XCTAssertEqual(orphans?.map(\.brightness), [99], "a light in no room is put back: nothing would carry it")
        XCTAssertEqual(board.playing.map(\.id), ["living", "kitchen"])
        XCTAssertEqual(board.playing.map(\.showID), ["rainbow", "rainbow"])
        XCTAssertEqual(board.playing.map(\.startedAt), [time(3), time(3)], "started when that one was")
        XCTAssertEqual(board.stop(placeID: "kitchen")?.putBack.map(\.brightness), [33], "each with the records of its own lights")
        XCTAssertEqual(board.playing.map(\.id), ["living"])
        XCTAssertNil(board.split(placeID: "home", into: []), "nothing plays there any more")
    }

    // MARK: - What a place's commands are for

    func testAPlacesCommandsAreForItsLightsAndItsGroup() {
        XCTAssertEqual(place("living", ["a", "b"], group: "g1").commandKeys, ["light/a", "light/b", "grouped_light/g1"])
        XCTAssertEqual(place("kitchen", ["c"]).commandKeys, ["light/c"])
    }

    func testPlacesShareLightsOrDoNot() {
        XCTAssertTrue(place("living", ["a", "b"]).sharesLights(with: place("corner", ["b", "c"])))
        XCTAssertFalse(place("living", ["a", "b"]).sharesLights(with: place("kitchen", ["c"])))
        XCTAssertFalse(place("empty", []).sharesLights(with: place("kitchen", ["c"])))
    }
}
