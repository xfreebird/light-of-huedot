import XCTest

/// The watch app with the iPhone that is not there (`-demo YES`): the list, a show started from it, the
/// Digital Crown, speed, Stop.
final class WatchRemoteTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-demo", "YES"]
    }

    func testAShowIsStartedTurnedDownAndStopped() {
        app.launch()
        let ocean = app.buttons["show-ocean"]
        XCTAssertTrue(ocean.waitForExistence(timeout: 60))
        XCTAssertFalse(app.descendants(matching: .any)["problem"].exists)
        ocean.tap()

        let name = app.staticTexts["playing-name"]
        XCTAssertTrue(name.waitForExistence(timeout: 15))
        XCTAssertEqual(name.label, "Ocean Tide")

        // Brightness is on the Digital Crown.
        let brightness = app.descendants(matching: .any)["brightness"]
        XCTAssertTrue(brightness.waitForExistence(timeout: 10))
        XCTAssertEqual(brightness.value as? String, "80 %")
        XCUIDevice.shared.rotateDigitalCrown(delta: -1.5)
        let dimmer = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value != %@", "80 %"), object: brightness)
        XCTAssertEqual(XCTWaiter.wait(for: [dimmer], timeout: 10), .completed, "The crown did not change the brightness")
        let percent = Int((brightness.value as? String ?? "").replacingOccurrences(of: " %", with: "")) ?? 100
        XCTAssertLessThan(percent, 80)
        XCTAssertGreaterThanOrEqual(percent, 10)

        // Speed goes in steps.
        let speed = app.descendants(matching: .any)["speed"]
        XCTAssertEqual(speed.value as? String, "100 %")
        app.buttons["faster"].tap()
        let faster = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "125 %"), object: speed)
        XCTAssertEqual(XCTWaiter.wait(for: [faster], timeout: 10), .completed)

        // Stop leads back to the list.
        app.buttons["stop"].tap()
        XCTAssertTrue(ocean.waitForExistence(timeout: 15))
        XCTAssertFalse(app.buttons["now-playing"].exists)
    }

    func testOpeningWhileAShowPlaysShowsThatShow() {
        app.launchArguments += ["-screen", "playing"]
        app.launch()
        let name = app.staticTexts["playing-name"]
        XCTAssertTrue(name.waitForExistence(timeout: 60))
        XCTAssertEqual(name.label, "Sunset Drift")
        XCTAssertTrue(app.buttons["stop"].exists)
    }

    func testGoingBackLeavesTheShowPlayingAndTheListLeadsBackToIt() {
        app.launchArguments += ["-screen", "playing"]
        app.launch()
        let stop = app.buttons["stop"]
        XCTAssertTrue(stop.waitForExistence(timeout: 60))

        app.navigationBars.buttons.firstMatch.tap()
        let row = app.buttons["now-playing"]
        XCTAssertTrue(row.waitForExistence(timeout: 15), "The list did not come back")
        XCTAssertFalse(stop.exists, "The screen of the show that plays stayed open")
        XCTAssertTrue(app.buttons["show-sunset"].exists)

        row.tap()
        XCTAssertTrue(stop.waitForExistence(timeout: 15), "The row of the show that plays did not open its screen again")
        XCTAssertEqual(app.staticTexts["playing-name"].label, "Sunset Drift")
    }
}

/// The same with a real iPhone app at the other end: for a watch simulator paired with an iPhone simulator
/// on which Light of Huedot is on screen in demo mode. Left out unless asked for, one step at a time:
///
///     TEST_RUNNER_PAIRED_PHONE=play xcodebuild test … -only-testing:LightOfDotWatchUITests/PairedPhoneTests
final class PairedPhoneTests: XCTestCase {
    private var app: XCUIApplication!
    private var step: String { ProcessInfo.processInfo.environment["PAIRED_PHONE"] ?? "" }

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
    }

    /// Starts Aurora from the watch, turns it down on the crown, and leaves it playing.
    func testPlay() throws {
        try XCTSkipUnless(step == "play")
        app.launch()
        let aurora = app.buttons["show-aurora"]
        XCTAssertTrue(aurora.waitForExistence(timeout: 90), "The iPhone app never said which shows there are")
        attach("list")
        XCTAssertTrue(aurora.isEnabled, "The list cannot be used: \(problem())")
        aurora.tap()
        let name = app.staticTexts["playing-name"]
        XCTAssertTrue(name.waitForExistence(timeout: 30), "The show did not start: \(problem())")
        XCTAssertEqual(name.label, "Aurora")
        attach("playing")

        let brightness = app.descendants(matching: .any)["brightness"]
        let before = brightness.value as? String ?? ""
        XCUIDevice.shared.rotateDigitalCrown(delta: -2)
        let changed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value != %@", before), object: brightness)
        XCTAssertEqual(XCTWaiter.wait(for: [changed], timeout: 10), .completed)
        // Long enough for the last value to reach the iPhone and come back.
        sleep(3)
        attach("dimmer")
        print("PAIRED brightness on the watch: \(before) -> \(brightness.value as? String ?? "")")
    }

    /// Stops the show the iPhone plays.
    func testStop() throws {
        try XCTSkipUnless(step == "stop")
        app.launch()
        let stop = app.buttons["stop"]
        XCTAssertTrue(stop.waitForExistence(timeout: 90), "The watch does not show a playing show: \(problem())")
        print("PAIRED brightness as the iPhone has it: \(app.descendants(matching: .any)["brightness"].value as? String ?? "")")
        stop.tap()
        XCTAssertTrue(app.buttons["show-aurora"].waitForExistence(timeout: 30))
        XCTAssertFalse(app.buttons["now-playing"].exists)
        attach("stopped")
    }

    /// With the iPhone app in the background the watch says to open it, and starts nothing.
    func testPhoneAppInTheBackground() throws {
        try XCTSkipUnless(step == "background")
        app.launch()
        let problem = app.descendants(matching: .any)["problem"]
        XCTAssertTrue(problem.waitForExistence(timeout: 90), "The watch does not say that anything is in the way")
        print("PAIRED the watch says: \(problem.label)")
        XCTAssertTrue(problem.label.contains("Open Light of Huedot on your iPhone"), problem.label)
        XCTAssertFalse(app.buttons["show-aurora"].isEnabled)
        attach("background")
    }

    private func problem() -> String {
        let row = app.descendants(matching: .any)["problem"]
        return row.exists ? row.label : "nothing is said"
    }

    private func attach(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
