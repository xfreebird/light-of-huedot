import XCTest

/// Drives the Apple TV app with the remote, in demo mode: nothing here needs a bridge or touches a light.
final class TVRemoteTests: XCTestCase {
    private let remote = XCUIRemote.shared
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
        // A fresh demo: no bridge is looked for, and the settings of an earlier run do not matter. Nothing
        // is heard while the tests run.
        app.launchArguments = ["-demo", "YES", "-playsSounds", "NO", "-appearance", "dark", "-tunings", "none", "-customShows", "none", "-selectedGroup", "demo", "-intro", "NO"]
    }

    func testAfterTheIntroTheRemoteHasTheShows() {
        // The intro lies over the grid and has the remote while it plays. When it has gone, the focus is
        // on the first show, as it is when the app starts without an intro.
        app.launchArguments = app.launchArguments.dropLast(2)
        app.launch()
        XCTAssertTrue(app.buttons["show-aurora"].waitForExistence(timeout: 30))
        expectFocus(on: "show-aurora")
        XCTAssertFalse(app.buttons["play-button"].exists)
        remote.press(.right)
        expectFocus(on: "show-sunset")
        remote.press(.select)
        XCTAssertTrue(app.buttons["play-button"].waitForExistence(timeout: 10))
    }

    func testTheRemoteFindsPlaysAndStopsAShow() {
        app.launch()

        // The grid: focus starts on the first show and follows the remote.
        XCTAssertTrue(app.buttons["show-aurora"].waitForExistence(timeout: 30))
        expectFocus(on: "show-aurora")
        remote.press(.right)
        expectFocus(on: "show-sunset")
        remote.press(.down)
        expectFocus(on: "show-thunder")
        remote.press(.left)
        expectFocus(on: "show-campfire")

        // The show's screen opens on its Play button, with the preview on the stage.
        remote.press(.select)
        let play = app.buttons["play-button"]
        XCTAssertTrue(play.waitForExistence(timeout: 10))
        expectFocus(on: "play-button")
        let caption = app.staticTexts["stage-caption"]
        XCTAssertEqual(caption.label, "Preview")
        XCTAssertEqual(play.label, "Play in Demo room")

        // Play/Pause on the remote starts the show.
        remote.press(.playPause)
        expectLabel(of: caption, "Playing in demo mode")
        XCTAssertEqual(play.label, "Stop")

        // Speed is a step to either side of its value.
        let speed = app.staticTexts["speed-value"]
        XCTAssertEqual(speed.label, "1×")
        remote.press(.down)
        moveFocus(to: "speed-up", pressing: .right)
        remote.press(.select)
        expectLabel(of: speed, "1.25×")
        moveFocus(to: "speed-down", pressing: .left)
        remote.press(.select)
        expectLabel(of: speed, "1×")

        // Back on the grid the show is still playing, and Play/Pause stops it from there.
        remote.press(.menu)
        let nowPlaying = app.buttons["now-playing"]
        XCTAssertTrue(nowPlaying.waitForExistence(timeout: 10))
        XCTAssertEqual(app.buttons["show-campfire"].label, "Campfire. Flickering embers. Playing")
        remote.press(.playPause)
        expectGone(nowPlaying)

        // Play/Pause on a card starts that show, and the Select button on the show's screen stops it.
        expectFocus(on: "show-campfire")
        remote.press(.playPause)
        XCTAssertTrue(nowPlaying.waitForExistence(timeout: 10))
        remote.press(.select)
        XCTAssertTrue(play.waitForExistence(timeout: 10))
        expectFocus(on: "play-button")
        XCTAssertEqual(play.label, "Stop")
        remote.press(.select)
        expectLabel(of: caption, "Preview")
        remote.press(.menu)
        XCTAssertTrue(app.buttons["show-campfire"].waitForExistence(timeout: 10))
        XCTAssertFalse(nowPlaying.exists)
    }

    func testSettingsAreReachedFromTheGrid() {
        app.launch()
        XCTAssertTrue(app.buttons["show-aurora"].waitForExistence(timeout: 30))
        expectFocus(on: "show-aurora")

        remote.press(.up)
        moveFocus(to: "settings-button", pressing: .right)
        remote.press(.select)

        XCTAssertTrue(app.buttons["leave-demo"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["On Apple TV"].exists)
        // This app plays shows and changes none.
        XCTAssertFalse(app.buttons["New show"].exists)
        XCTAssertFalse(app.buttons["Share"].exists)

        remote.press(.menu)
        XCTAssertTrue(app.buttons["show-aurora"].waitForExistence(timeout: 10))
    }

    func testThereIsNoLiveSoundAndOwnShowsComeFromElsewhere() {
        app.launch()
        XCTAssertTrue(app.buttons["show-aurora"].waitForExistence(timeout: 30))
        XCTAssertFalse(app.buttons["show-sound"].exists)
        // The last row of the grid, then what stands under it.
        for _ in 0..<6 {
            remote.press(.down)
        }
        XCTAssertTrue(app.staticTexts["own-shows-hint"].waitForExistence(timeout: 10))
    }

    func testAShowMadeElsewhereIsListedAndPlays() {
        app.launchArguments += ["-sampleshow", "YES", "-screen", "show", "-show", "custom-sample"]
        app.launch()
        let play = app.buttons["play-button"]
        XCTAssertTrue(play.waitForExistence(timeout: 30))
        XCTAssertTrue(app.staticTexts["Evening glow"].exists)
        remote.press(.playPause)
        expectLabel(of: app.staticTexts["stage-caption"], "Playing in demo mode")
        remote.press(.playPause)
        expectLabel(of: app.staticTexts["stage-caption"], "Preview")
    }

    // MARK: - Helpers

    private func expectFocus(on identifier: String, file: StaticString = #filePath, line: UInt = #line) {
        let element = app.descendants(matching: .any).matching(identifier: identifier).firstMatch
        let focused = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hasFocus == true"), object: element)
        if XCTWaiter.wait(for: [focused], timeout: 10) != .completed {
            XCTFail("The focus is not on \(identifier). \(focusDescription())", file: file, line: line)
        }
    }

    /// Presses a direction until the focus is on the element, a few times at most.
    private func moveFocus(to identifier: String, pressing button: XCUIRemote.Button, file: StaticString = #filePath, line: UInt = #line) {
        let element = app.descendants(matching: .any).matching(identifier: identifier).firstMatch
        for _ in 0..<5 {
            if element.exists, element.hasFocus { return }
            remote.press(button)
            usleep(300_000)
        }
        if !(element.exists && element.hasFocus) {
            XCTFail("The focus did not reach \(identifier). \(focusDescription())", file: file, line: line)
        }
    }

    private func expectLabel(of element: XCUIElement, _ label: String, file: StaticString = #filePath, line: UInt = #line) {
        let matches = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", label), object: element)
        if XCTWaiter.wait(for: [matches], timeout: 10) != .completed {
            XCTFail("Expected \"\(label)\", found \"\(element.exists ? element.label : "nothing")\"", file: file, line: line)
        }
    }

    private func expectGone(_ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: element)
        if XCTWaiter.wait(for: [gone], timeout: 10) != .completed {
            XCTFail("\(element) is still there", file: file, line: line)
        }
    }

    private func focusDescription() -> String {
        let focused = app.descendants(matching: .any).matching(NSPredicate(format: "hasFocus == true")).allElementsBoundByIndex
        return "Focused: " + focused.map { "\($0.elementType.rawValue) \"\($0.identifier)\" \"\($0.label)\"" }.joined(separator: ", ")
    }
}
