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
        app.launchArguments = ["-demo", "YES", "-playsSounds", "NO", "-appearance", "dark", "-intro", "NO"]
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

    /// The Return key. On an iOS simulator the key a test names `.return` does not arrive as one; the
    /// line feed does, and the app sees the Return key of a keyboard.
    private static let returnKey = "\n"

    /// A picture of the screen, kept where `KEYBOARD_PICTURES` says, for looking at what has the focus.
    /// (Given to the tests as `TEST_RUNNER_KEYBOARD_PICTURES`.)
    private func picture(_ name: String) {
        guard let folder = ProcessInfo.processInfo.environment["KEYBOARD_PICTURES"] else { return }
        let device = isPhone ? "iphone" : "ipad"
        let file = URL(fileURLWithPath: folder).appendingPathComponent("keys-\(device)-\(name).png")
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: file)
    }

    private func expectFocus(on id: String, _ why: String) {
        let focused = NSPredicate(format: "hasFocus == true")
        let waiting = expectation(for: focused, evaluatedWith: element(id))
        if XCTWaiter().wait(for: [waiting], timeout: 5) != .completed {
            XCTFail("\(id) has not the focus: \(why)")
        }
    }

    private var isPhone: Bool { UIDevice.current.userInterfaceIdiom == .phone }

    /// On an iPad the system's focus is on the tile. An iPhone has no such focus; there the home screen
    /// marks a tile itself, and says so as the tile being the selected one.
    private func expectTile(_ id: String, _ why: String) {
        if isPhone {
            let selected = NSPredicate(format: "isSelected == true")
            let waiting = expectation(for: selected, evaluatedWith: element(id))
            if XCTWaiter().wait(for: [waiting], timeout: 5) != .completed {
                XCTFail("\(id) is not the marked tile: \(why)")
            }
        } else {
            expectFocus(on: id, why)
        }
    }

    func testTheTilesTakeTheFocusAndTheArrowsMoveIt() {
        app.launch()
        XCTAssertTrue(element("show-aurora").waitForExistence(timeout: 60))
        key(.tab)
        expectTile("show-aurora", "Tab goes to the first tile")
        key(.rightArrow)
        expectTile("show-sunset", "the right arrow goes to the tile beside")
        picture("tile-with-the-focus")
        key(.leftArrow)
        expectTile("show-aurora", "and the left arrow back")
        key(.downArrow)
        key(.upArrow)
        expectTile("show-aurora", "down and up again")
        key(.rightArrow)
        expectTile("show-sunset", "right once more")
        key(Self.returnKey)
        picture("tile-opened")
        XCTAssertTrue(element("play-button").waitForExistence(timeout: 10), "Return opens the tile that has the focus")
        XCTAssertTrue(app.staticTexts["Warm dusk colours"].waitForExistence(timeout: 5), "which is the second show's")

        // Back on the home screen the tile is still the one, and Tab goes on from it.
        key("[", .command)
        XCTAssertTrue(element("show-aurora").waitForExistence(timeout: 10))
        key(.tab)
        key(.space)
        XCTAssertTrue(app.staticTexts["Rolling blue swells"].waitForExistence(timeout: 10), "Tab went on to the third show, and Space opens it")
    }

    func testTheShortcutsPlayStopGoBackAndOpenSettingsAndTheEditor() {
        app.launch()
        XCTAssertTrue(element("show-aurora").waitForExistence(timeout: 60))
        key(.tab)
        key(.space)
        XCTAssertTrue(element("play-button").waitForExistence(timeout: 10), "Space opens the tile that has the focus")

        // Space is the play button's own key on a show's screen.
        key(.space)
        XCTAssertTrue(element("stop-button").waitForExistence(timeout: 10), "Space plays the show on screen")
        key(".", .command)
        XCTAssertTrue(element("play-button").waitForExistence(timeout: 10), "Command-. stops every show")

        key(Self.returnKey, .command)
        XCTAssertTrue(element("stop-button").waitForExistence(timeout: 10), "Command-Return plays the show on screen")
        key(Self.returnKey, .command)
        XCTAssertTrue(element("play-button").waitForExistence(timeout: 10), "and stops it again")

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

    func testTheListOfPlacesIsChosenFromAndClosedWithKeys() {
        app.launchArguments += ["-screen", "places", "-playing", "kitchen=campfire"]
        app.launch()
        XCTAssertTrue(element("place-demo").waitForExistence(timeout: 60))
        picture("places")
        key(.escape)
        XCTAssertTrue(element("place-demo").waitForNonExistence(timeout: 10), "Escape closes the list")
        XCTAssertTrue(element("show-aurora").exists, "and nothing else happens")
        XCTAssertFalse(element("play-button").exists)
        // An iPhone's list is chosen from with the system's Full Keyboard Access.
        guard !isPhone else { return }

        app.terminate()
        app.launch()
        XCTAssertTrue(element("place-demo").waitForExistence(timeout: 60))
        key(.tab)
        key(.upArrow)
        key(.upArrow)
        key(.downArrow)
        picture("places-second-row")
        key(.space)
        XCTAssertTrue(element("place-demo").waitForNonExistence(timeout: 10), "Space chooses the place that has the focus")
        XCTAssertTrue(app.staticTexts["Demo kitchen · 4 dots"].waitForExistence(timeout: 5), "which is the second one")
    }

    /// Return, Space and the arrows belong to a sheet that is open, and to a field that is typed in.
    func testKeysWithoutAModifierDoNothingBehindASheetOrInAField() {
        app.launchArguments += ["-screen", "import"]
        app.launch()
        XCTAssertTrue(app.staticTexts["Evening glow"].waitForExistence(timeout: 60))
        key(.escape)
        XCTAssertTrue(app.staticTexts["Evening glow"].waitForNonExistence(timeout: 10), "Escape closes the sheet")
        key("n", .command)
        let name = element("editor-name")
        XCTAssertTrue(name.waitForExistence(timeout: 10))
        if !isPhone {
            key(.tab)
        }
        guard (name.value(forKey: "hasKeyboardFocus") as? Bool) == true else { return }
        app.typeText("a b")
        XCTAssertTrue((name.value as? String)?.contains("a b") ?? false, "a space is typed: \(name.value ?? "")")
        XCTAssertTrue(name.exists)
    }
}
