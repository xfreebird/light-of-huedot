import XCTest

/// Goes through the iOS app with a hardware keyboard alone, in demo mode (spec/keyboard.md): nothing here
/// needs a bridge or touches a light, and nothing is tapped. For an iPhone and an iPad simulator; it is
/// run when asked for, with the scheme of its own.
final class KeyboardUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        // Every step is tried, so that one run says all that does not work.
        continueAfterFailure = true
        app = XCUIApplication()
        app.launchArguments = ["-demo", "YES", "-appearance", "dark", "-intro", "NO"]
    }

    private func element(_ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    private func key(_ key: XCUIKeyboardKey, _ flags: XCUIElement.KeyModifierFlags = []) {
        app.typeKey(key, modifierFlags: flags)
    }

    private func key(_ key: String, _ flags: XCUIElement.KeyModifierFlags = []) {
        app.typeKey(key, modifierFlags: flags)
    }

    private func expectFocus(on id: String, _ why: String) {
        let focused = NSPredicate(format: "hasFocus == true")
        let waiting = expectation(for: focused, evaluatedWith: element(id))
        if XCTWaiter().wait(for: [waiting], timeout: 5) != .completed {
            XCTFail("\(id) has not the focus: \(why)")
        }
    }

    func testTheTilesTakeTheFocusAndTheArrowsMoveIt() {
        app.launch()
        XCTAssertTrue(element("show-aurora").waitForExistence(timeout: 60))
        key(.tab)
        expectFocus(on: "show-aurora", "Tab goes to the first tile")
        key(.rightArrow)
        expectFocus(on: "show-sunset", "the right arrow goes to the tile beside")
        key(.leftArrow)
        expectFocus(on: "show-aurora", "and the left arrow back")
        key(.downArrow)
        key(.upArrow)
        expectFocus(on: "show-aurora", "down and up again")
        key(.return)
        XCTAssertTrue(element("play-button").waitForExistence(timeout: 10), "Return opens the tile that has the focus")
    }

    func testTheShortcutsPlayStopGoBackAndOpenSettingsAndTheEditor() {
        app.launch()
        XCTAssertTrue(element("show-aurora").waitForExistence(timeout: 60))
        key(.tab)
        key(.space)
        XCTAssertTrue(element("play-button").waitForExistence(timeout: 10), "Space opens the tile that has the focus")

        key(.return, .command)
        XCTAssertTrue(element("stop-button").waitForExistence(timeout: 10), "Command-Return plays the show on screen")
        key(.return, .command)
        XCTAssertTrue(element("play-button").waitForExistence(timeout: 10), "and stops it again")
        key(.return, .command)
        XCTAssertTrue(element("stop-button").waitForExistence(timeout: 10))
        key(".", .command)
        XCTAssertTrue(element("play-button").waitForExistence(timeout: 10), "Command-. stops every show")

        key("[", .command)
        XCTAssertTrue(element("show-aurora").waitForExistence(timeout: 10), "Command-[ goes back")
        XCTAssertFalse(element("play-button").exists)

        key(",", .command)
        XCTAssertTrue(element("carry-on-toggle").waitForExistence(timeout: 10), "Command-, opens Settings")
        key("[", .command)
        XCTAssertTrue(element("show-aurora").waitForExistence(timeout: 10))

        key("n", .command)
        XCTAssertTrue(element("editor-name").waitForExistence(timeout: 10), "Command-N opens the editor for a new show")
    }
}
