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

    private var isPhone: Bool { UIDevice.current.userInterfaceIdiom == .phone }

    /// iOS has no focus that a keyboard moves from tile to tile; the screens that have a list to choose
    /// from mark one entry themselves, and say so as it being the selected one.
    private func expectMark(on id: String, _ why: String) {
        let selected = NSPredicate(format: "isSelected == true")
        let waiting = expectation(for: selected, evaluatedWith: element(id))
        if XCTWaiter().wait(for: [waiting], timeout: 5) != .completed {
            XCTFail("\(id) is not marked: \(why)")
        }
    }

    func testTheTilesTakeTheFocusAndTheArrowsMoveIt() {
        app.launch()
        XCTAssertTrue(element("show-aurora").waitForExistence(timeout: 60))
        key(.tab)
        expectMark(on: "show-aurora", "Tab goes to the first tile")
        key(.rightArrow)
        expectMark(on: "show-sunset", "the right arrow goes to the tile beside")
        picture("tile-with-the-focus")
        key(.leftArrow)
        expectMark(on: "show-aurora", "and the left arrow back")
        key(.downArrow)
        key(.upArrow)
        expectMark(on: "show-aurora", "down and up again")
        key(.rightArrow)
        expectMark(on: "show-sunset", "right once more")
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
        key(.downArrow)
        expectMark(on: "place-demo", "the first key is on the current place")
        key(.downArrow)
        expectMark(on: "place-demo-kitchen", "and the next goes down")
        picture("places-second-row")
        key(.space)
        XCTAssertTrue(element("place-demo").waitForNonExistence(timeout: 10), "Space chooses the place that is marked")
        XCTAssertTrue(app.staticTexts["Demo kitchen · 4 dots"].waitForExistence(timeout: 5), "which is the second one")
        XCTAssertFalse(element("play-button").exists, "and nothing behind the list heard the key")

        app.terminate()
        app.launch()
        XCTAssertTrue(element("place-demo").waitForExistence(timeout: 60))
        key(.escape)
        XCTAssertTrue(element("place-demo").waitForNonExistence(timeout: 10), "Escape closes the list")
        XCTAssertTrue(element("show-aurora").exists, "and nothing else happens")
    }

    /// Return, Space and the arrows belong to a sheet that is open, and to a field that is typed in.
    func testKeysWithoutAModifierDoNothingBehindASheetOrInAField() {
        app.launchArguments += ["-screen", "import"]
        app.launch()
        XCTAssertTrue(app.staticTexts["Evening glow"].waitForExistence(timeout: 60))
        // The home screen is behind the sheet, and does not hear these.
        key(.rightArrow)
        key(.space)
        XCTAssertFalse(element("play-button").waitForExistence(timeout: 3))
        key(.escape)
        XCTAssertTrue(app.staticTexts["Evening glow"].waitForNonExistence(timeout: 10), "Escape closes the sheet")
        key("n", .command)
        let name = element("editor-name")
        XCTAssertTrue(name.waitForExistence(timeout: 10))
        key(.tab)
        guard (name.value(forKey: "hasKeyboardFocus") as? Bool) == true else { return }
        app.typeText("a b")
        XCTAssertTrue((name.value as? String)?.contains("a b") ?? false, "a space is typed: \(name.value ?? "")")
        XCTAssertTrue(name.exists)
    }
}
