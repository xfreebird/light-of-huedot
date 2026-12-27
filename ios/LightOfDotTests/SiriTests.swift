import XCTest
@testable import LightOfDot

/// What Siri, Shortcuts and Spotlight rely on: finding a show by its name, and the model's answers to
/// requests that do not come from the app's own screens.
final class SiriTests: XCTestCase {
    private var suite = ""

    override func setUp() {
        super.setUp()
        suite = "LightOfDotTests.Siri.\(UUID().uuidString)"
    }

    override func tearDown() {
        UserDefaults.standard.removePersistentDomain(forName: suite)
        super.tearDown()
    }

    private func storage() -> Storage {
        Storage(defaults: UserDefaults(suiteName: suite)!)
    }

    private func names(_ text: String, in shows: [ShowConfig] = ShowCatalog.all) -> [String] {
        ShowLibrary.matching(text, in: shows).map(\.name)
    }

    // MARK: - Finding a show by name

    func testAnExactNameComesFirst() {
        XCTAssertEqual(names("aurora").first, "Aurora")
        XCTAssertEqual(names("  ROCK ").first, "Rock")
    }

    func testTheStartOfANameIsEnough() {
        XCTAssertEqual(names("medi"), ["Meditation"])
        XCTAssertEqual(names("grat"), ["Gratitude"])
    }

    func testAWordInsideANameIsFound() {
        let found = names("dot")
        XCTAssertTrue(found.contains("Running Dot"), "\(found)")
    }

    func testNothingMatchesAnEmptyOrUnknownName() {
        XCTAssertEqual(names(""), [])
        XCTAssertEqual(names("   "), [])
        XCTAssertEqual(names("polka"), [])
    }

    func testAccentsDoNotMatter() {
        let show = CustomShow(id: "custom-test", name: "Soirée", steps: CustomShow.starterSteps)
        XCTAssertEqual(names("soiree", in: [show.config]), ["Soirée"])
    }

    func testShowsMadeInTheEditorAreInTheLibrary() {
        let storage = storage()
        let show = CustomShow(id: "custom-movie", name: "Movie night", steps: CustomShow.starterSteps)
        storage.customShows = [show]
        let all = ShowLibrary.configs(storage: storage)
        XCTAssertEqual(all.count, ShowCatalog.all.count + 1)
        XCTAssertEqual(ShowLibrary.config(id: "custom-movie", storage: storage)?.name, "Movie night")
        XCTAssertEqual(ShowLibrary.matching("movie", in: all).map(\.id), ["custom-movie"])
    }

    // MARK: - Requests

    @MainActor
    func testPlayingIsRefusedBeforeABridgeIsConnected() async {
        let model = AppModel(storage: storage())
        let outcome = await model.play(showID: "aurora")
        XCTAssertEqual(outcome, .notConnected)
        XCTAssertNil(model.activeShowID)
    }

    @MainActor
    func testPlayingStartsTheShowAndOpensItsScreen() async {
        let model = AppModel(storage: storage())
        model.enterDemo()
        let outcome = await model.play(showID: "aurora")
        XCTAssertEqual(outcome, .started(show: "Aurora", place: nil, lights: AppModel.demoDotCount))
        XCTAssertEqual(model.activeShowID, "aurora")
        XCTAssertEqual(model.path, [.show("aurora")])
        model.stopShow()
    }

    @MainActor
    func testPlayingAShowThatIsGoneSaysSo() async {
        let model = AppModel(storage: storage())
        model.enterDemo()
        let outcome = await model.play(showID: "custom-gone")
        XCTAssertEqual(outcome, .unknownShow)
        XCTAssertNil(model.activeShowID)
    }

    @MainActor
    func testAShowStartedBySiriIsNotReportedBackToSiri() async {
        let model = AppModel(storage: storage())
        model.enterDemo()
        var reported: [String] = []
        model.onShowStarted = { reported.append($0.id) }
        _ = await model.play(showID: "aurora")
        XCTAssertEqual(reported, [])
        await model.start(ShowCatalog.all[1])
        XCTAssertEqual(reported, [ShowCatalog.all[1].id], "one started by hand is")
        model.stopShow()
    }

    @MainActor
    func testStoppingNamesTheShowThatPlayed() async {
        let model = AppModel(storage: storage())
        model.enterDemo()
        let nothing = await model.stopAndSettle()
        XCTAssertNil(nothing)
        _ = await model.play(showID: "ocean")
        let stopped = await model.stopAndSettle()
        XCTAssertEqual(stopped, "Ocean Tide")
        XCTAssertNil(model.activeShowID)
    }

    @MainActor
    func testOpeningAShowDoesNotStartIt() async {
        let model = AppModel(storage: storage())
        model.enterDemo()
        let opened = await model.reveal(showID: "sunset")
        XCTAssertTrue(opened)
        XCTAssertEqual(model.path, [.show("sunset")])
        XCTAssertNil(model.activeShowID)
        let missing = await model.reveal(showID: "nope")
        XCTAssertFalse(missing)
    }

    @MainActor
    func testBrightnessGoesToTheNamedShowOrTheOnePlaying() async {
        let model = AppModel(storage: storage())
        model.enterDemo()
        XCTAssertNil(model.setBrightness(percent: 40, showID: nil), "nothing plays")
        let named = model.setBrightness(percent: 40, showID: "sunset")
        XCTAssertEqual(named?.show, "Sunset Drift")
        XCTAssertEqual(named?.percent, 40)
        XCTAssertEqual(model.tuning(for: "sunset").brightness, 0.4, accuracy: 1e-9)

        _ = await model.play(showID: "aurora")
        let playing = model.setBrightness(percent: 3, showID: nil)
        XCTAssertEqual(playing?.show, "Aurora")
        XCTAssertEqual(playing?.percent, 10, "kept within what a show allows")
        XCTAssertNil(model.setBrightness(percent: 50, showID: "nope"))
        model.stopShow()
    }

    @MainActor
    func testTheListOfShowsIsAnnouncedWhenItChanges() {
        let model = AppModel(storage: storage())
        model.enterDemo()
        var changes = 0
        model.onShowsChanged = { changes += 1 }
        let saved = model.save(CustomShow(id: "custom-evening", name: "Evening", steps: CustomShow.starterSteps))
        XCTAssertEqual(changes, 1)
        model.deleteCustomShow(id: saved.id)
        XCTAssertEqual(changes, 2)
    }
}
