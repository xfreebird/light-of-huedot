import XCTest
@testable import LightOfDot

final class AssistantTests: XCTestCase {
    private let base = CustomShow(id: "custom-test", name: "My show", steps: CustomShow.starterSteps)

    func testDraftBecomesAShowInTheEditorsUnits() {
        let draft = ShowDraft(
            name: "  Rainy evening ",
            steps: [
                .init(seconds: 8, fadeSeconds: 4, colors: [.init(hue: 230, saturation: 80, brightness: 40)]),
                .init(seconds: 6, fadeSeconds: 6, colors: [.init(hue: 180, saturation: 50, brightness: 30), .init(hue: 275, saturation: 60, brightness: 35)]),
            ]
        )
        let show = draft.applied(to: base)
        XCTAssertEqual(show.id, "custom-test")
        XCTAssertEqual(show.name, "Rainy evening")
        XCTAssertEqual(show.steps.count, 2)
        XCTAssertEqual(show.steps[0].durationMs, 8_000)
        XCTAssertEqual(show.steps[0].fadeMs, 4_000)
        XCTAssertEqual(show.steps[0].colors[0].hue, 230.0 / 360, accuracy: 0.0001)
        XCTAssertEqual(show.steps[0].colors[0].saturation, 0.8, accuracy: 0.0001)
        XCTAssertEqual(show.steps[0].colors[0].brightness, 0.4, accuracy: 0.0001)
        XCTAssertEqual(show.steps[1].colors.count, 2)
    }

    func testDraftIsBroughtInsideTheLimits() {
        let draft = ShowDraft(
            name: "",
            steps: [.init(seconds: 0, fadeSeconds: 99, colors: [.init(hue: -30, saturation: 400, brightness: 900)])]
        )
        let show = draft.applied(to: base)
        XCTAssertEqual(show.name, "My show", "an empty name keeps the one the show had")
        XCTAssertEqual(show.steps[0].durationMs, 1_000, "a step lasts at least a second")
        XCTAssertEqual(show.steps[0].fadeMs, 1_000, "a fade cannot outlast its step")
        XCTAssertEqual(show.steps[0].colors[0].hue, 330.0 / 360, accuracy: 0.0001)
        XCTAssertEqual(show.steps[0].colors[0].saturation, 1)
        XCTAssertEqual(show.steps[0].colors[0].brightness, 1)
        XCTAssertFalse(show.config.intense, "nothing the assistant makes flashes")
    }

    @MainActor
    private func demoModel() -> AppModel {
        let model = AppModel(storage: Storage(defaults: UserDefaults(suiteName: "assistant-\(UUID().uuidString)")!))
        model.enterDemo()
        return model
    }

    @MainActor
    func testHandsPlayStopAndTune() async {
        let model = demoModel()
        let hands = AssistantHands(model: model)

        let started = await hands.play(showID: "aurora", brightness: 40)
        XCTAssertTrue(started.hasPrefix("Started Aurora"), started)
        XCTAssertEqual(model.activeShowID, "aurora")
        XCTAssertEqual(model.tuning(for: "aurora").brightness, 0.4, accuracy: 0.001)

        let tuned = hands.tune(brightness: 0, speed: 150)
        XCTAssertTrue(tuned.contains("speed 150 percent"), tuned)
        XCTAssertEqual(model.tuning(for: "aurora").brightness, 0.4, accuracy: 0.001, "0 leaves a setting alone")

        let stopped = await hands.stop()
        XCTAssertTrue(stopped.hasPrefix("Stopped Aurora"), stopped)
        XCTAssertNil(model.activeShowID)
        XCTAssertEqual(hands.tune(brightness: 50, speed: 0), "No show is playing, so nothing was changed. Start one first.")
    }

    @MainActor
    func testHandsUnderstandANameWhereAnIdIsExpected() async {
        let hands = AssistantHands(model: demoModel())
        XCTAssertEqual(hands.resolve("aurora")?.id, "aurora")
        XCTAssertEqual(hands.resolve("Ocean Tide")?.id, "ocean")
        XCTAssertNil(hands.resolve("no such show"))
        let refused = await hands.play(showID: "no such show", brightness: 0)
        XCTAssertTrue(refused.hasPrefix("Nothing was started"), refused)
    }

    @MainActor
    func testHandsSaveANewShowAndListIt() {
        let model = demoModel()
        let hands = AssistantHands(model: model)
        let answer = hands.make(ShowDraft(name: "Lagoon", steps: [.init(seconds: 10, fadeSeconds: 5, colors: [.init(hue: 180, saturation: 70, brightness: 60)])]))
        XCTAssertEqual(model.customShows.count, 1)
        let saved = model.customShows[0]
        XCTAssertEqual(saved.name, "Lagoon")
        XCTAssertTrue(answer.contains(saved.id), answer)
        XCTAssertTrue(hands.showList.contains("\(saved.id): Lagoon."))
        XCTAssertTrue(hands.showList.hasPrefix("aurora: Aurora."))
        XCTAssertEqual(hands.make(ShowDraft(name: "Empty", steps: [])), "Nothing was saved: a show needs at least one step.")
        XCTAssertEqual(model.customShows.count, 1)
    }

    @MainActor
    func testSpeedIsSetInPercentAndKeptInsideItsRange() {
        let model = demoModel()
        XCTAssertNil(model.setSpeed(percent: 150, showID: nil), "nothing is playing and no show was named")
        XCTAssertEqual(model.setSpeed(percent: 150, showID: "aurora")?.percent, 150)
        XCTAssertEqual(model.setSpeed(percent: 900, showID: "aurora")?.percent, 200)
        XCTAssertEqual(model.setSpeed(percent: 1, showID: "aurora")?.percent, 25)
    }

    func testFindFiltersCombine() {
        let shows = ShowCatalog.all.map(ShowEntity.init)
        let named = ShowFilter { $0.name.range(of: "o", options: ShowFilter.loose) != nil }
        let builtIn = ShowFilter { !$0.isCustom }
        let custom = ShowFilter { $0.isCustom }
        XCTAssertEqual(ShowFilter.apply([], matchingAll: true, to: shows).count, shows.count)
        XCTAssertEqual(ShowFilter.apply([named, custom], matchingAll: true, to: shows).count, 0)
        XCTAssertEqual(ShowFilter.apply([named, builtIn], matchingAll: false, to: shows).count, shows.count)
        XCTAssertTrue(ShowFilter.apply([named], matchingAll: true, to: shows).allSatisfy { $0.name.lowercased().contains("o") })
    }
}
