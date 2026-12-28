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

    // MARK: - Requests about scenes, and a command that has a second part (spec/on-the-bridge.md)

    func testARequestAboutASceneTakesTheTurnOfAGroupCommand() {
        var scheduler = CommandScheduler()
        XCTAssertNil(scheduler.claimGroupTurn(now: 10), "the turn is free")
        XCTAssertEqual(scheduler.inFlight, 1, "and the request counts as on its way")
        XCTAssertEqual(scheduler.claimGroupTurn(now: 10.5), 11, "the next one a second later")
        scheduler.submit(HueCommand(resource: .groupedLight, id: "g", update: LightUpdate(on: true)))
        scheduler.submit(light("a", LightUpdate(brightness: 50)))
        XCTAssertEqual(scheduler.poll(now: 10.5), .send(light("a", LightUpdate(brightness: 50))), "a light goes in between")
        XCTAssertEqual(scheduler.poll(now: 10.7), .wait(until: 11), "a show's group command waits for the same second")
        scheduler.completed()
        scheduler.completed()
        XCTAssertNil(scheduler.claimGroupTurn(now: 11))
        XCTAssertEqual(scheduler.poll(now: 11.2), .wait(until: 12), "and a request about a scene holds a group command back in turn")
    }

    func testARequestAboutASceneWaitsWhileThreeAreOnTheirWay() {
        var scheduler = CommandScheduler()
        for id in ["a", "b", "c"] {
            scheduler.submit(light(id, LightUpdate(brightness: 50)))
        }
        var now = 0.0
        for _ in 0..<3 {
            guard case .send = scheduler.poll(now: now) else { return XCTFail("three may be on their way") }
            now += 0.125
        }
        XCTAssertEqual(scheduler.claimGroupTurn(now: 5), 5.125)
        scheduler.completed()
        XCTAssertNil(scheduler.claimGroupTurn(now: 5.125))
    }

    func testFoldingKeepsTheSecondPartOfTheNewerCommand() {
        var scheduler = CommandScheduler()
        scheduler.submit(light("a", LightUpdate(brightness: 50)))
        scheduler.submit(HueCommand(resource: .light, id: "a", update: LightUpdate(brightness: 20), then: LightUpdate(on: false)))
        XCTAssertEqual(scheduler.pending.count, 1)
        XCTAssertEqual(scheduler.pending[0].update, LightUpdate(brightness: 20))
        XCTAssertEqual(scheduler.pending[0].then, LightUpdate(on: false))
        // A show takes the light: nothing is left of "and then off".
        scheduler.submit(light("a", LightUpdate(on: true, brightness: 80)))
        XCTAssertNil(scheduler.pending[0].then)
        XCTAssertEqual(scheduler.pending[0].update, LightUpdate(on: true, brightness: 80))
    }

    /// What a queue sent, in order.
    @MainActor
    private final class Sent {
        var commands: [HueCommand] = []
    }

    @MainActor
    func testTheSecondPartOfACommandIsSentAsACommandOfItsOwnAfterTheFirst() async {
        let sent = Sent()
        let queue = CommandQueue { command in await MainActor.run { sent.commands.append(command) } }
        queue.submit(HueCommand(resource: .light, id: "a", update: LightUpdate(brightness: 20), then: LightUpdate(on: false)))
        queue.submit(light("b", LightUpdate(brightness: 30)))
        await queue.settle(within: 5)
        XCTAssertEqual(sent.commands.map(\.key), ["light/a", "light/b", "light/a"])
        XCTAssertEqual(sent.commands.map(\.update), [LightUpdate(brightness: 20), LightUpdate(brightness: 30), LightUpdate(on: false)])
        XCTAssertTrue(queue.isIdle)
    }

    @MainActor
    func testTheSecondPartIsNotSentOnceSomethingElseHasTakenTheLight() async {
        let sent = Sent()
        let gate = Gate()
        let queue = CommandQueue { command in
            await MainActor.run { sent.commands.append(command) }
            if command.then != nil {
                await gate.pass()
            }
        }
        // Put back to "off", and while that is on its way a new show takes the light.
        queue.submit(HueCommand(resource: .light, id: "a", update: LightUpdate(brightness: 20), then: LightUpdate(on: false)))
        while sent.commands.isEmpty {
            await Task.yield()
        }
        queue.drop(["light/a"])
        await gate.open()
        await queue.settle(within: 5)
        XCTAssertEqual(sent.commands.map(\.update), [LightUpdate(brightness: 20)], "the light is not switched off under the new show")
    }

    @MainActor
    func testARequestInAGroupTurnHoldsTheQueuesGroupCommandsBack() async throws {
        let sent = Sent()
        let queue = CommandQueue(groupInterval: 0.3) { command in await MainActor.run { sent.commands.append(command) } }
        let began = ProcessInfo.processInfo.systemUptime
        let first = await queue.inGroupTurn { ProcessInfo.processInfo.systemUptime }
        let second = await queue.inGroupTurn { ProcessInfo.processInfo.systemUptime }
        XCTAssertLessThan(first - began, 0.2, "the first has its turn at once")
        XCTAssertGreaterThanOrEqual(second - first, 0.29, "the second a turn later")
        XCTAssertTrue(queue.isIdle)
    }

    // MARK: - Several places, one queue (spec/rooms.md, section 2)

    func testDroppingAPlacesCommandsLeavesTheOthersInLine() {
        var scheduler = CommandScheduler()
        let group = HueCommand(resource: .groupedLight, id: "g-living", update: LightUpdate(on: true))
        // Two places take turns: living room (a, b and its group) and kitchen (c, d).
        scheduler.submit(light("a", LightUpdate(brightness: 10)))
        scheduler.submit(light("c", LightUpdate(brightness: 20)))
        scheduler.submit(group)
        scheduler.submit(light("b", LightUpdate(brightness: 30)))
        scheduler.submit(light("d", LightUpdate(brightness: 40)))

        scheduler.drop(["light/a", "light/b", "grouped_light/g-living"])
        XCTAssertEqual(scheduler.pending.map(\.key), ["light/c", "light/d"], "the kitchen's commands keep their turn")
        XCTAssertEqual(scheduler.pending.map(\.update.brightness), [20, 40])

        scheduler.drop(["light/z"])
        XCTAssertEqual(scheduler.pending.count, 2, "nothing waits for that light, nothing goes")
        scheduler.drop([])
        XCTAssertEqual(scheduler.pending.count, 2)
    }

    func testALaterCommandStillFoldsIntoTheOneThatKeptItsPlaceInLine() {
        var scheduler = CommandScheduler()
        scheduler.submit(light("c", LightUpdate(brightness: 20)))
        scheduler.submit(light("a", LightUpdate(brightness: 10)))
        scheduler.submit(light("d", LightUpdate(brightness: 40)))
        scheduler.drop(["light/a"])
        // The show that starts in the dropped place sends to its light again: it goes to the end.
        scheduler.submit(light("a", LightUpdate(brightness: 55)))
        scheduler.submit(light("c", LightUpdate(brightness: 21)))
        XCTAssertEqual(scheduler.pending.map(\.key), ["light/c", "light/d", "light/a"])
        XCTAssertEqual(scheduler.pending.map(\.update.brightness), [21, 40, 55])
    }

    func testEveryLightHasOneWaitingCommandSoPlacesTakeTurns() {
        var scheduler = CommandScheduler()
        // The living room's show sends three frames before the kitchen's light has had its turn.
        for brightness in [10.0, 20, 30] {
            scheduler.submit(light("a", LightUpdate(brightness: brightness)))
            scheduler.submit(light("b", LightUpdate(brightness: brightness)))
            if brightness == 10 {
                scheduler.submit(light("c", LightUpdate(brightness: 77)))
            }
        }
        XCTAssertEqual(scheduler.pending.map(\.key), ["light/a", "light/b", "light/c"], "no place can starve another")
        XCTAssertEqual(scheduler.pending.map(\.update.brightness), [30, 30, 77])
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
