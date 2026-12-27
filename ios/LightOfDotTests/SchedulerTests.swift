import XCTest
@testable import LightOfDot

final class SchedulerTests: XCTestCase {
    func testASecondCommandForTheSameLightIsFoldedIntoTheFirst() {
        var scheduler = CommandScheduler()
        scheduler.submit(light("a", LightUpdate(brightness: 50)))
        scheduler.submit(light("b", LightUpdate(brightness: 10)))
        scheduler.submit(light("a", LightUpdate(xy: XYPoint(x: 0.3, y: 0.3), durationMs: 200)))

        XCTAssertEqual(scheduler.pending.map(\.id), ["a", "b"])
        XCTAssertEqual(scheduler.pending[0].update, LightUpdate(brightness: 50, xy: XYPoint(x: 0.3, y: 0.3), durationMs: 200))
    }

    func testTurningOffDropsEarlierColourAndBrightnessChanges() {
        var update = LightUpdate(on: true, brightness: 80, xy: XYPoint(x: 0.4, y: 0.4), durationMs: 100)
        update.merge(LightUpdate(on: false, durationMs: 400))
        XCTAssertEqual(update, LightUpdate(on: false, durationMs: 400))

        update.merge(LightUpdate(on: true, brightness: 30, durationMs: 100))
        XCTAssertEqual(update, LightUpdate(on: true, brightness: 30, durationMs: 100))
    }

    func testColourAndColourTemperatureReplaceEachOther() {
        var update = LightUpdate(xy: XYPoint(x: 0.4, y: 0.4))
        update.merge(LightUpdate(mirek: 300))
        XCTAssertEqual(update, LightUpdate(mirek: 300))
        update.merge(LightUpdate(xy: XYPoint(x: 0.2, y: 0.2)))
        XCTAssertEqual(update, LightUpdate(xy: XYPoint(x: 0.2, y: 0.2)))
    }

    func testSendsAreSpacedAnEighthOfASecondApart() {
        var scheduler = CommandScheduler()
        let first = light("a", LightUpdate(brightness: 50))
        let second = light("b", LightUpdate(brightness: 60))
        scheduler.submit(first)
        scheduler.submit(second)

        XCTAssertEqual(scheduler.poll(now: 10), .send(first))
        XCTAssertEqual(scheduler.poll(now: 10), .wait(until: 10.125))
        XCTAssertEqual(scheduler.poll(now: 10.0625), .wait(until: 10.125))
        XCTAssertEqual(scheduler.poll(now: 10.125), .send(second))
        XCTAssertEqual(scheduler.poll(now: 10.5), .idle)
    }

    func testGroupCommandsAreASecondApartButLightsMayGoInBetween() {
        var scheduler = CommandScheduler()
        let group = HueCommand(resource: .groupedLight, id: "g", update: LightUpdate(on: true))
        let single = light("a", LightUpdate(brightness: 50))

        scheduler.submit(group)
        XCTAssertEqual(scheduler.poll(now: 0), .send(group))

        scheduler.submit(group)
        scheduler.submit(single)
        XCTAssertEqual(scheduler.poll(now: 0.125), .send(single), "a light command may overtake a group that is cooling down")
        XCTAssertEqual(scheduler.poll(now: 0.25), .wait(until: 1))
        XCTAssertEqual(scheduler.poll(now: 1), .send(group))
    }

    func testNoMoreThanThreeCommandsAreInFlight() {
        var scheduler = CommandScheduler()
        let commands = ["a", "b", "c", "d"].map { light($0, LightUpdate(brightness: 50)) }
        commands.forEach { scheduler.submit($0) }

        XCTAssertEqual(scheduler.poll(now: 0), .send(commands[0]))
        XCTAssertEqual(scheduler.poll(now: 0.125), .send(commands[1]))
        XCTAssertEqual(scheduler.poll(now: 0.25), .send(commands[2]))
        XCTAssertEqual(scheduler.poll(now: 0.375), .idle)

        scheduler.completed()
        XCTAssertEqual(scheduler.poll(now: 0.375), .send(commands[3]))
    }

    func testBackingOffHoldsEverythingUntilTheGivenTime() {
        var scheduler = CommandScheduler()
        let command = light("a", LightUpdate(brightness: 50))
        scheduler.submit(command)
        scheduler.backOff(until: 5)

        XCTAssertEqual(scheduler.poll(now: 1), .wait(until: 5))
        XCTAssertEqual(scheduler.poll(now: 5), .send(command))
    }

    func testClearDropsWhatHasNotBeenSent() {
        var scheduler = CommandScheduler()
        scheduler.submit(light("a", LightUpdate(brightness: 50)))
        scheduler.clear()
        XCTAssertEqual(scheduler.poll(now: 0), .idle)
    }

    func testCommandBodiesUseTheBridgeFieldNames() throws {
        let update = LightUpdate(on: true, brightness: 40, xy: XYPoint(x: 0.25, y: 0.5), durationMs: 250)
        let data = try JSONSerialization.data(withJSONObject: update.json)
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: [String: Any]])

        XCTAssertEqual(body["on"]?["on"] as? Bool, true)
        XCTAssertEqual(body["dimming"]?["brightness"] as? Double, 40)
        XCTAssertEqual(body["color"]?["xy"] as? [String: Double], ["x": 0.25, "y": 0.5])
        XCTAssertEqual(body["dynamics"]?["duration"] as? Int, 250)
        XCTAssertNil(body["color_temperature"])

        let warm = LightUpdate(mirek: 366).json
        XCTAssertEqual((warm["color_temperature"] as? [String: Int])?["mirek"], 366)
        XCTAssertEqual(warm.count, 1)
    }

    private func light(_ id: String, _ update: LightUpdate) -> HueCommand {
        HueCommand(resource: .light, id: id, update: update)
    }
}
