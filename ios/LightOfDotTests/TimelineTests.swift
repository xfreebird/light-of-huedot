import XCTest
@testable import LightOfDot

final class TimelineTests: XCTestCase {
    private let amber = StepColor(hue: 0.09, saturation: 0.8, brightness: 0.9)
    private let blue = StepColor(hue: 0.63, saturation: 0.9, brightness: 0.6)
    private let off = StepColor(hue: 0, saturation: 0, brightness: 0)

    // MARK: - Pattern

    func testASingleColourStepIsOneFrameForAllDotsWithItsFade() {
        let show = custom([TimelineStep(durationMs: 4_000, fadeMs: 1_500, colors: [amber])])
        let first = frames(of: show, count: 4, steps: 1)[0]
        XCTAssertEqual(first.all, DotCommand(amber.rgb, 0.9, transitionMs: 1_500))
        XCTAssertTrue(first.dots.isEmpty)
        XCTAssertEqual(first.holdMs, 4_000)
        XCTAssertEqual(first.minHoldMs, 0)
    }

    func testAStepThatChangesNothingSendsNothing() {
        let show = custom([TimelineStep(durationMs: 2_000, fadeMs: 500, colors: [amber])])
        let played = frames(of: show, count: 3, steps: 3)
        XCTAssertNotNil(played[0].all)
        for repeated in played.dropFirst() {
            XCTAssertNil(repeated.all, "the lights already show this colour")
            XCTAssertTrue(repeated.dots.isEmpty)
            XCTAssertEqual(repeated.holdMs, 2_000)
        }
    }

    func testSeveralColoursRepeatAlongTheDotsAndOnlyChangedDotsAreSent() {
        let show = custom([
            TimelineStep(durationMs: 1_000, fadeMs: 400, colors: [amber, blue]),
            TimelineStep(durationMs: 1_000, fadeMs: 400, colors: [amber, off]),
        ])
        let played = frames(of: show, count: 5, steps: 3)

        XCTAssertNil(played[0].all)
        XCTAssertEqual(Set(played[0].dots.keys), [0, 1, 2, 3, 4])
        XCTAssertEqual(played[0].dots[0], DotCommand(amber.rgb, 0.9, transitionMs: 400))
        XCTAssertEqual(played[0].dots[1], DotCommand(blue.rgb, 0.6, transitionMs: 400))
        XCTAssertEqual(played[0].dots[4], DotCommand(amber.rgb, 0.9, transitionMs: 400))

        XCTAssertEqual(Set(played[1].dots.keys), [1, 3], "only the blue dots change")
        XCTAssertEqual(played[1].dots[1]?.state.isOn, false)

        XCTAssertEqual(Set(played[2].dots.keys), [1, 3], "the show starts again from its first step")
        XCTAssertEqual(played[2].dots[3], DotCommand(blue.rgb, 0.6, transitionMs: 400))
    }

    func testAJumpIsHeldLongEnoughToStayUnderThreeASecond() {
        let show = custom([
            TimelineStep(durationMs: 300, fadeMs: 0, colors: [amber]),
            TimelineStep(durationMs: 300, fadeMs: 149, colors: [blue]),
            TimelineStep(durationMs: 300, fadeMs: 150, colors: [amber]),
        ])
        let played = frames(of: show, count: 2, steps: 3)
        XCTAssertEqual(played.map(\.minHoldMs), [350, 350, 0])
    }

    @MainActor
    func testTheEngineReportsWhichStepIsShowing() {
        let show = custom([
            TimelineStep(durationMs: 1_000, fadeMs: 500, colors: [amber]),
            TimelineStep(durationMs: 2_000, fadeMs: 500, colors: [blue]),
        ])
        let engine = ShowEngine(config: show.config, count: 1, groupAvailable: false, seed: 1)
        XCTAssertEqual(engine.advance(), 1_000, accuracy: 0.001)
        XCTAssertEqual(engine.frameIndex, 0)
        XCTAssertEqual(engine.advance(), 2_000, accuracy: 0.001)
        XCTAssertEqual(engine.frameIndex, 1)
        engine.advance()
        XCTAssertEqual(engine.frameIndex % show.steps.count, 0)
        XCTAssertEqual(engine.dots[0].state, DotState(color: amber.rgb, brightness: 0.9))
    }

    @MainActor
    func testAChangedBrightnessSettingReachesDotsThatWouldOtherwiseBeLeftAlone() {
        let show = custom([TimelineStep(durationMs: 2_000, fadeMs: 500, colors: [amber])])
        let engine = ShowEngine(config: show.config, count: 2, groupAvailable: false, seed: 1)
        engine.advance()
        XCTAssertEqual(engine.dots[1].state.brightness, 0.9, accuracy: 0.0001)
        engine.advance()
        XCTAssertEqual(engine.dots[1].revision, 1, "an unchanged step leaves the dots alone")

        engine.brightness = 0.5
        engine.advance()
        XCTAssertEqual(engine.dots[1].state.brightness, 0.45, accuracy: 0.0001)
        XCTAssertEqual(engine.dots[1].revision, 2)
        engine.advance()
        XCTAssertEqual(engine.dots[1].revision, 2)
    }

    // MARK: - Custom shows

    func testSanitizingBringsEverythingInsideItsLimits() {
        let wild = CustomShow(
            id: "custom-1",
            name: "   " + String(repeating: "x", count: 50) + "  ",
            steps: Array(repeating: TimelineStep(durationMs: 5, fadeMs: 900_000, colors: []), count: 40)
                + [TimelineStep(durationMs: 999_999, fadeMs: -5, colors: Array(repeating: StepColor(hue: 3, saturation: -1, brightness: 9), count: 9))]
        )
        let clean = wild.sanitized
        XCTAssertEqual(clean.name.count, CustomShow.maxNameLength)
        XCTAssertEqual(clean.steps.count, CustomShow.maxSteps)
        XCTAssertEqual(clean.steps[0].durationMs, 300)
        XCTAssertEqual(clean.steps[0].fadeMs, 300, "a fade cannot be longer than its step")
        XCTAssertEqual(clean.steps[0].colors, [StepColor(hue: 0, saturation: 0, brightness: 0.8)])

        let long = CustomShow(id: "custom-2", name: "", steps: [wild.steps[40]]).sanitized
        XCTAssertEqual(long.name, "My show")
        XCTAssertEqual(long.steps[0].durationMs, 60_000)
        XCTAssertEqual(long.steps[0].fadeMs, 0)
        XCTAssertEqual(long.steps[0].colors.count, TimelineStep.maxColors)
        XCTAssertEqual(long.steps[0].colors[0], StepColor(hue: 1, saturation: 0, brightness: 1))

        XCTAssertEqual(CustomShow(id: "custom-3", name: "Empty", steps: []).sanitized.steps, CustomShow.starterSteps)
    }

    func testAShowBecomesAConfigTheEngineCanPlay() {
        let show = custom([
            TimelineStep(durationMs: 4_000, fadeMs: 2_000, colors: [amber]),
            TimelineStep(durationMs: 500, fadeMs: 0, colors: [blue, off, amber]),
        ])
        let config = show.config
        XCTAssertEqual(config.id, show.id)
        XCTAssertTrue(config.isCustom)
        XCTAssertEqual(config.pattern, .timeline)
        XCTAssertEqual(config.tagline, "2 steps · 4.5 s loop")
        XCTAssertEqual(config.description, "Your own show. Its 2 steps repeat for as long as it plays.")
        XCTAssertEqual(config.palette, [amber.rgb, blue.rgb], "lit colours once each, in order of appearance")
        XCTAssertEqual(config.timeline, show.steps)
        XCTAssertTrue(config.intense, "a quick jump is a flash")

        let calm = custom([TimelineStep(durationMs: 4_000, fadeMs: 2_000, colors: [off])]).config
        XCTAssertEqual(calm.tagline, "1 step · 4 s loop")
        XCTAssertEqual(calm.description, "Your own show. Its one step repeats for as long as it plays.")
        XCTAssertEqual(calm.palette, [.white])
        XCTAssertFalse(calm.intense)
    }

    func testShowsSurviveBeingStored() throws {
        let suite = "TimelineTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let storage = Storage(defaults: defaults)
        XCTAssertEqual(storage.customShows, [])
        let show = custom([TimelineStep(durationMs: 1_500, fadeMs: 750, colors: [amber, blue])])
        storage.customShows = [show]
        XCTAssertEqual(Storage(defaults: defaults).customShows, [show])

        defaults.set(Data("not json".utf8), forKey: "customShows")
        XCTAssertEqual(storage.customShows, [], "unreadable data is dropped, not shown broken")
    }

    func testTheStarterShowIsThreeGentleSteps() {
        XCTAssertEqual(CustomShow.starterSteps.count, 3)
        XCTAssertTrue(CustomShow.starterSteps.allSatisfy { $0.durationMs == 4_000 && $0.fadeMs == 2_000 && $0.colors.count == 1 })
        XCTAssertTrue(TimelineStep.durationChoices.contains(4))
        XCTAssertEqual(TimelineStep.durationChoices, TimelineStep.durationChoices.sorted())
    }

    func testDurationsReadTheWayPeopleSayThem() {
        XCTAssertEqual(formatDuration(300), "0.3 s")
        XCTAssertEqual(formatDuration(750), "0.75 s")
        XCTAssertEqual(formatDuration(1_500), "1.5 s")
        XCTAssertEqual(formatDuration(4_000), "4 s")
        XCTAssertEqual(formatDuration(50), "0.05 s")
        XCTAssertEqual(formatDuration(60_000), "1 min")
        XCTAssertEqual(formatDuration(72_000), "1 min 12 s")
    }

    func testHueSaturationValueGivesTheExpectedColours() {
        XCTAssertEqual(RGB(hue: 0, saturation: 1, value: 1), RGB(r: 1, g: 0, b: 0))
        XCTAssertEqual(RGB(hue: 1, saturation: 1, value: 1), RGB(r: 1, g: 0, b: 0), "the hue wraps around")
        XCTAssertEqual(RGB(hue: 1.0 / 3, saturation: 1, value: 1), RGB(r: 0, g: 1, b: 0))
        XCTAssertEqual(RGB(hue: 0.5, saturation: 1, value: 1), RGB(r: 0, g: 1, b: 1))
        XCTAssertEqual(RGB(hue: 0.4, saturation: 0, value: 1), .white)
        XCTAssertEqual(RGB(hue: 0.4, saturation: 1, value: 0), .black)
    }

    // MARK: - Illustrations

    func testOutlinesAreReadUpToTheFirstThingThatDoesNotFit() {
        XCTAssertEqual(VectorPath.parse("M 10 20 L 30.5 40 Q 1 2 3 4 C 1 2 3 4 5 6 Z"), [
            .move(x: 10, y: 20),
            .line(x: 30.5, y: 40),
            .quad(cx: 1, cy: 2, x: 3, y: 4),
            .cubic(c1x: 1, c1y: 2, c2x: 3, c2y: 4, x: 5, y: 6),
            .close,
        ])
        XCTAssertEqual(VectorPath.parse("M 1 2 L 3"), [.move(x: 1, y: 2)])
        XCTAssertEqual(VectorPath.parse("M 1 2 A 3 4 L 5 6"), [.move(x: 1, y: 2)])
        XCTAssertEqual(VectorPath.parse("M 1 x"), [])
        XCTAssertEqual(VectorPath.parse(""), [])
    }

    func testEveryShowHasADrawingThatCanBeRead() {
        let ids = ShowCatalog.all.map(\.id) + [CustomShow.idPrefix + "anything"]
        for id in ids {
            let shapes = IllustrationData.shapes(for: id)
            XCTAssertFalse(shapes.isEmpty, id)
            for shape in shapes {
                let commands = VectorPath.parse(shape.path)
                XCTAssertGreaterThanOrEqual(commands.count, 2, "\(id): \(shape.path)")
                XCTAssertEqual(commands.count, shape.path.split(separator: " ").filter { "MLQCZ".contains($0) }.count, "\(id): part of an outline was not read")
                XCTAssertTrue(shape.fill != nil || (shape.stroke != nil && shape.width > 0), "\(id): a shape that draws nothing")
            }
        }
        XCTAssertEqual(Set(IllustrationData.all.keys), Set(ShowCatalog.all.map(\.id) + [IllustrationData.customID]))
    }

    // MARK: - Helpers

    private func custom(_ steps: [TimelineStep]) -> CustomShow {
        CustomShow(id: "custom-test", name: "Test", steps: steps)
    }

    private func frames(of show: CustomShow, count: Int, steps: Int) -> [ShowFrame] {
        var pattern = makePattern(for: show.config)
        var context = PatternContext(count: count, config: show.config, random: SeededRandom(seed: 7))
        var result: [ShowFrame] = []
        for _ in 0..<steps {
            let frame = pattern.next(&context)
            result.append(frame)
            context.step += 1
            context.elapsedMs += frame.holdMs
        }
        return result
    }
}
