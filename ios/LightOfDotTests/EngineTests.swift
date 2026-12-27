import XCTest
@testable import LightOfDot

@MainActor
final class EngineTests: XCTestCase {
    private final class Recorder: ShowOutput {
        var frames: [RenderedFrame] = []

        func apply(_ frame: RenderedFrame) {
            frames.append(frame)
        }
    }

    func testAFrameForAllDotsWaitsForTheGroupInterval() throws {
        let engine = ShowEngine(config: show("aurora"), count: 5, groupAvailable: true, seed: 1)
        let recorder = Recorder()
        engine.output = recorder

        // Intro: hold 900 ms in show time, but a group command needs a full second.
        XCTAssertEqual(engine.advance(), 1_000, accuracy: 0.001)
        let all = try XCTUnwrap(recorder.frames.first?.all)
        XCTAssertEqual(all.transitionMs, 800.0 * 1_000 / 900, accuracy: 0.001, "transitions stretch with the hold")
        XCTAssertTrue(engine.dots.allSatisfy { $0.revision == 1 && $0.state == all.state })
    }

    func testWithoutAGroupAFrameForAllDotsCostsOneCommandPerLight() {
        let few = ShowEngine(config: show("aurora"), count: 5, groupAvailable: false, seed: 1)
        XCTAssertEqual(few.advance(), 900, accuracy: 0.001, "5 lights need 625 ms, less than the hold")

        let many = ShowEngine(config: show("aurora"), count: 12, groupAvailable: false, seed: 1)
        XCTAssertEqual(many.advance(), 1_500, accuracy: 0.001, "12 lights need 12 × 125 ms")
    }

    func testSpeedShortensHoldsAndTransitionsAndBrightnessDimsEveryDot() throws {
        let config = show("aurora")
        let engine = ShowEngine(config: config, count: 4, tuning: ShowTuning(speed: 2, brightness: 0.5), seed: 1)
        let recorder = Recorder()
        engine.output = recorder

        engine.advance()
        XCTAssertEqual(engine.advance(), 150, accuracy: 0.001, "300 ms step at double speed")
        let command = try XCTUnwrap(recorder.frames[1].dots[0])
        XCTAssertEqual(command.transitionMs, 4 * config.stepMs / 2, accuracy: 0.001)
        XCTAssertLessThanOrEqual(command.state.brightness, config.maxBrightness * 0.5 + 1e-9)
        XCTAssertGreaterThanOrEqual(command.state.brightness, config.minBrightness * 0.5 - 1e-9)
    }

    func testAbruptFramesKeepTheirMinimumHoldAtAnySpeed() {
        let engine = ShowEngine(config: show("disco"), count: 1, tuning: ShowTuning(speed: 2, brightness: 1), seed: 1)
        XCTAssertEqual(engine.advance(), 250, accuracy: 0.001, "intro for a single light is one command")
        XCTAssertEqual(engine.advance(), 350, accuracy: 0.001, "a beat may not come faster than every 350 ms")
    }

    func testFramesWithSeveralDotsWaitForTheBridgeToSendThemAll() {
        let engine = ShowEngine(config: show("disco"), count: 4, tuning: ShowTuning(speed: 2, brightness: 1), seed: 1)
        engine.advance()
        XCTAssertEqual(engine.advance(), 500, accuracy: 0.001, "four lights × 125 ms")
    }

    func testTuningIsClampedToItsRange() {
        let engine = ShowEngine(config: show("zen"), count: 3, tuning: ShowTuning(speed: 9, brightness: 0), seed: 1)
        XCTAssertEqual(engine.speed, 2)
        XCTAssertEqual(engine.brightness, 0.1)
    }

    func testStartAndStopToggleTheRunningState() {
        let engine = ShowEngine(config: show("zen"), count: 3, seed: 1)
        XCTAssertFalse(engine.isRunning)
        engine.start()
        XCTAssertTrue(engine.isRunning)
        engine.pause()
        XCTAssertTrue(engine.isRunning)
        XCTAssertTrue(engine.isPaused)
        engine.resume()
        XCTAssertFalse(engine.isPaused)
        engine.stop()
        XCTAssertFalse(engine.isRunning)
    }

    private func show(_ id: String) -> ShowConfig {
        ShowCatalog.show(id: id)!
    }
}
