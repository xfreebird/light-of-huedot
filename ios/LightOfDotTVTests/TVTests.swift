import XCTest
@testable import LightOfDot

/// What is the Apple TV app's own: its steps, its list of shows, and that the shared model runs there.
final class TVTests: XCTestCase {
    func testSpeedMovesInQuarters() {
        let range = ShowTuning.speedRange
        XCTAssertEqual(TVSteps.next(after: 1.0, step: TVSteps.speed, in: range, up: true), 1.25, accuracy: 0.0001)
        XCTAssertEqual(TVSteps.next(after: 1.0, step: TVSteps.speed, in: range, up: false), 0.75, accuracy: 0.0001)
        XCTAssertEqual(TVSteps.next(after: 2.0, step: TVSteps.speed, in: range, up: true), 2.0, accuracy: 0.0001)
        XCTAssertEqual(TVSteps.next(after: 0.25, step: TVSteps.speed, in: range, up: false), 0.25, accuracy: 0.0001)
    }

    func testAValueBetweenTwoStepsMovesToTheNextOne() {
        // Set with a slider on another device, say.
        let range = ShowTuning.speedRange
        XCTAssertEqual(TVSteps.next(after: 0.3, step: TVSteps.speed, in: range, up: true), 0.5, accuracy: 0.0001)
        XCTAssertEqual(TVSteps.next(after: 0.3, step: TVSteps.speed, in: range, up: false), 0.25, accuracy: 0.0001)
        XCTAssertEqual(TVSteps.next(after: 1.9, step: TVSteps.speed, in: range, up: true), 2.0, accuracy: 0.0001)
    }

    func testBrightnessMovesInTenthsAndNeverSwitchesOff() {
        let range = ShowTuning.brightnessRange
        var value = 1.0
        var seen: [Int] = []
        for _ in 0..<12 {
            value = TVSteps.next(after: value, step: TVSteps.brightness, in: range, up: false)
            seen.append(Int((value * 100).rounded()))
        }
        XCTAssertEqual(seen, [90, 80, 70, 60, 50, 40, 30, 20, 10, 10, 10, 10])
        XCTAssertFalse(TVSteps.canMove(value, in: range, up: false))
        XCTAssertTrue(TVSteps.canMove(value, in: range, up: true))
        XCTAssertFalse(TVSteps.canMove(1.0, in: range, up: true))
    }

    func testTheShowThatNeedsAMicrophoneIsNotOffered() {
        XCTAssertFalse(TVShows.builtIn.contains { $0.pattern == .sound })
        XCTAssertEqual(TVShows.builtIn.count, ShowCatalog.all.filter { $0.pattern != .sound }.count)
        XCTAssertGreaterThanOrEqual(TVShows.builtIn.count, 12)
    }

    @MainActor
    func testAShowPausesWhenTheAppLeavesTheScreen() {
        XCTAssertFalse(Platform.playsInBackground)
    }

    @MainActor
    func testTheAppleTVStaysAwakeWhileAShowPlays() {
        // Whatever the "keep awake" setting of the other apps says: there is no such setting here.
        Platform.showIsPlaying(true, keepAwake: false)
        XCTAssertTrue(UIApplication.shared.isIdleTimerDisabled)
        Platform.showIsPlaying(false, keepAwake: true)
        XCTAssertFalse(UIApplication.shared.isIdleTimerDisabled)
    }

    @MainActor
    func testTheSharedModelPlaysAShowInDemoMode() async {
        let model = AppModel(storage: Storage(defaults: UserDefaults(suiteName: "tv-\(UUID().uuidString)")!))
        model.enterDemo()
        let outcome = await model.play(showID: "aurora")
        XCTAssertEqual(outcome, .started(show: "Aurora", place: nil, lights: AppModel.demoDotCount))
        XCTAssertEqual(model.activeShowID, "aurora")
        XCTAssertEqual(model.path, [.show("aurora")])
        model.stopShow()
        XCTAssertNil(model.activeShowID)
    }

    @MainActor
    func testShowsMadeElsewhereAreListedAndPlayed() async {
        // They come from storage, which iCloud fills on an Apple TV.
        let storage = Storage(defaults: UserDefaults(suiteName: "tv-\(UUID().uuidString)")!)
        storage.customShows = [CustomShow(id: CustomShow.idPrefix + "movie", name: "Movie night", steps: [
            TimelineStep(durationMs: 2_000, fadeMs: 500, colors: [StepColor(hue: 0.6, saturation: 0.8, brightness: 0.5)]),
        ])]
        let model = AppModel(storage: storage)
        model.enterDemo()
        XCTAssertEqual(model.customShows.map(\.name), ["Movie night"])
        let outcome = await model.play(showID: CustomShow.idPrefix + "movie")
        XCTAssertEqual(outcome, .started(show: "Movie night", place: nil, lights: AppModel.demoDotCount))
        model.stopShow()
    }

    func testThePicturesFlagIsOffUnlessAsked() {
        XCTAssertFalse(TVLaunch.isForStorePictures)
    }
}
