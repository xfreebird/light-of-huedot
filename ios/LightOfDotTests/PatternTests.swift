import XCTest
@testable import LightOfDot

final class PatternTests: XCTestCase {
    func testCatalogHasTheSeventeenShowsInOrder() {
        XCTAssertEqual(ShowCatalog.all.map(\.id), [
            "aurora", "sunset", "ocean", "rainbow", "campfire", "thunder",
            "running-dot", "disco", "starlight", "fireworks", "lava", "zen",
            "yoga", "meditation", "rock", "gratitude", "sound",
        ])
        XCTAssertEqual(Set(ShowCatalog.all.map(\.id)).count, 17)
        // Every kind of pattern is used by a built-in show, except the one that plays shows made in the editor.
        XCTAssertEqual(Set(ShowCatalog.all.map(\.pattern)), Set(PatternKind.allCases).subtracting([.timeline]))
        XCTAssertTrue(ShowCatalog.all.allSatisfy { !$0.isCustom && $0.timeline.isEmpty })
        for config in ShowCatalog.all {
            XCTAssertFalse(config.palette.isEmpty, config.id)
            XCTAssertFalse(config.description.isEmpty, config.id)
            XCTAssertLessThanOrEqual(config.minBrightness, config.maxBrightness, config.id)
        }
        XCTAssertEqual(ShowCatalog.all.filter(\.intense).map(\.id), ["thunder", "disco", "fireworks", "rock", "sound"])
    }

    func testEveryShowStaysInBoundsForAnyNumberOfDots() {
        for config in ShowCatalog.all {
            for count in [1, 2, 5, 12] {
                let label = "\(config.id) with \(count) dots"
                for frame in frames(of: config, count: count, steps: 200) {
                    XCTAssertGreaterThan(frame.holdMs, 0, label)
                    XCTAssertGreaterThanOrEqual(frame.minHoldMs, 0, label)
                    XCTAssertFalse(frame.all == nil && frame.dots.isEmpty, "\(label): a frame changed nothing")
                    for (index, command) in frame.dots {
                        XCTAssertTrue((0..<count).contains(index), "\(label): dot \(index) does not exist")
                        assertValid(command, label)
                    }
                    if let all = frame.all {
                        assertValid(all, label)
                    }
                }
            }
        }
    }

    func testEveryShowOpensWithAFrameForAllDots() {
        for config in ShowCatalog.all {
            let first = frames(of: config, count: 5, steps: 1)[0]
            XCTAssertNotNil(first.all, config.id)
            XCTAssertTrue(first.dots.isEmpty, config.id)
        }
    }

    func testWaveVisitsDotsInTurnWithATransitionAsLongAsTheRevisitTime() {
        let config = ShowCatalog.show(id: "aurora")!
        let frames = frames(of: config, count: 4, steps: 9)
        for step in 1...8 {
            XCTAssertEqual(Array(frames[step].dots.keys), [(step - 1) % 4])
            XCTAssertEqual(frames[step].dots.values.first?.transitionMs, 4 * config.stepMs)
            XCTAssertEqual(frames[step].holdMs, config.stepMs)
        }
    }

    func testChaseBouncesBetweenTheEndsAndFadesTheDotItLeft() {
        let config = ShowCatalog.show(id: "running-dot")!
        let frames = frames(of: config, count: 4, steps: 9)
        let expectedHeads = [0, 1, 2, 3, 2, 1, 0, 1]
        var previous: Int?
        for (offset, head) in expectedHeads.enumerated() {
            let frame = frames[offset + 1]
            XCTAssertEqual(frame.dots[head]?.state.brightness, config.maxBrightness)
            if let previous {
                XCTAssertEqual(frame.dots[previous]?.state, DotState(color: config.base, brightness: config.baseBrightness))
                XCTAssertEqual(frame.dots.count, 2)
            } else {
                XCTAssertEqual(frame.dots.count, 1)
            }
            previous = head
        }
    }

    func testBeatChangesAtMostFourDotsAndNeverFasterThanThreeTimesASecond() {
        let config = ShowCatalog.show(id: "disco")!
        for count in [1, 3, 4, 5, 12, 13, 30] {
            for frame in frames(of: config, count: count, steps: 40).dropFirst() {
                XCTAssertTrue((1...4).contains(frame.dots.count), "\(count) dots")
                XCTAssertEqual(frame.minHoldMs, 350)
            }
        }
    }

    func testEveryDotGetsABeatWithinOneRound() {
        let config = ShowCatalog.show(id: "disco")!
        let frames = frames(of: config, count: 10, steps: 4)
        let touched = Set(frames.dropFirst().flatMap(\.dots.keys))
        XCTAssertEqual(touched, Set(0..<10))
    }

    func testLightningFlashesAreHeldApart() {
        let config = ShowCatalog.show(id: "thunder")!
        let frames = frames(of: config, count: 6, steps: 600)
        var flashes = 0
        for (index, frame) in frames.enumerated() {
            let commands = Array(frame.dots.values) + (frame.all.map { [$0] } ?? [])
            guard commands.contains(where: { $0.transitionMs == 0 }) else { continue }
            flashes += 1
            XCTAssertGreaterThanOrEqual(frame.minHoldMs, 90)
            if index + 1 < frames.count {
                XCTAssertGreaterThanOrEqual(frames[index + 1].minHoldMs, 320, "the frame after a flash must hold")
            }
        }
        XCTAssertGreaterThan(flashes, 10, "600 steps should contain plenty of strikes")
    }

    func testSparkleAlternatesBetweenIgnitingAndFading() {
        for id in ["starlight", "fireworks"] {
            let config = ShowCatalog.show(id: id)!
            let frames = frames(of: config, count: 6, steps: 41)
            for step in stride(from: 1, to: 40, by: 2) {
                let ignite = frames[step], fade = frames[step + 1]
                XCTAssertEqual(ignite.minHoldMs, 150, id)
                XCTAssertEqual(fade.minHoldMs, 200, id)
                XCTAssertEqual(Set(ignite.dots.keys), Set(fade.dots.keys), id)
                XCTAssertTrue(fade.dots.values.allSatisfy { $0.state.brightness == config.baseBrightness }, id)
                XCTAssertTrue(ignite.dots.count <= (config.burst ? 2 : 1), id)
            }
        }
    }

    func testLavaVisitsEveryDotOncePerRound() {
        let config = ShowCatalog.show(id: "lava")!
        let frames = frames(of: config, count: 5, steps: 11)
        XCTAssertEqual(Set(frames[1...5].flatMap(\.dots.keys)), Set(0..<5))
        XCTAssertEqual(Set(frames[6...10].flatMap(\.dots.keys)), Set(0..<5))
    }

    func testBreatheAlternatesBrightAndDimAndStepsThroughThePalette() {
        let config = ShowCatalog.show(id: "zen")!
        let frames = frames(of: config, count: 3, steps: 4)
        XCTAssertEqual(frames[0].all, DotCommand(config.palette[0], config.maxBrightness, transitionMs: 4_000))
        XCTAssertEqual(frames[1].all, DotCommand(config.palette[0], config.minBrightness, transitionMs: 6_000))
        XCTAssertEqual(frames[2].all, DotCommand(config.palette[1], config.maxBrightness, transitionMs: 4_000))
        XCTAssertEqual(frames[0].holdMs, 4_300)
        XCTAssertEqual(frames[1].holdMs, 6_300)
    }

    func testTheSameSeedReplaysTheSameShow() {
        let config = ShowCatalog.show(id: "campfire")!
        XCTAssertEqual(frames(of: config, count: 7, steps: 60, seed: 9), frames(of: config, count: 7, steps: 60, seed: 9))
        XCTAssertNotEqual(frames(of: config, count: 7, steps: 60, seed: 9), frames(of: config, count: 7, steps: 60, seed: 10))
    }

    func testPickDotAvoidsTheLastDot() {
        var random = SeededRandom(seed: 3)
        var last = 0
        for _ in 0..<500 {
            let next = pickDot(count: 3, avoiding: last, random: &random)
            XCTAssertNotEqual(next, last)
            XCTAssertTrue((0..<3).contains(next))
            last = next
        }
        XCTAssertEqual(pickDot(count: 1, avoiding: 0, random: &random), 0)
    }

    // MARK: - Helpers

    private func frames(of config: ShowConfig, count: Int, steps: Int, seed: UInt64 = 42) -> [ShowFrame] {
        var pattern = makePattern(for: config)
        var context = PatternContext(count: count, config: config, random: SeededRandom(seed: seed))
        var result: [ShowFrame] = []
        for _ in 0..<steps {
            let frame = pattern.next(&context)
            result.append(frame)
            context.step += 1
            context.elapsedMs += frame.holdMs
        }
        return result
    }

    private func assertValid(_ command: DotCommand, _ label: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue((0...1).contains(command.state.brightness), label, file: file, line: line)
        XCTAssertGreaterThanOrEqual(command.transitionMs, 0, label, file: file, line: line)
    }
}
