import XCTest

/// Goes through the iOS app with a hardware keyboard alone, in demo mode (spec/keyboard.md): nothing here
/// needs a bridge or touches a light, and nothing is tapped but a field to type in. For an iPhone and an
/// iPad simulator; it is run when asked for, with the scheme of its own.
final class KeyboardUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        // Every step is tried, so that one run says all that does not work.
        continueAfterFailure = true
        app = XCUIApplication()
        app.launchArguments = ["-demo", "YES", "-playsSounds", "NO", "-appearance", "dark", "-intro", "NO"]
        // The place a run before this one has chosen is kept by the app.
        app.launchArguments += ["-selectedGroup", "demo"]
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

    /// Escape has a shortcut on every sheet (`escapeCloses`), but the Escape a test types has not been seen
    /// to reach the app on a simulator. Whether it does with a real keyboard is to be tried by hand, so a
    /// failure is noted here and does not fail the run.
    private func expectEscape(_ what: String, _ sheet: XCUIElement) {
        key(.escape)
        let options = XCTExpectedFailure.Options()
        options.isStrict = false
        XCTExpectFailure("Escape typed by a test does not reach the app on a simulator", options: options) {
            XCTAssertTrue(sheet.waitForNonExistence(timeout: 5), "Escape \(what)")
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
        expectEscape("closes the list", element("place-demo"))
    }

    /// Return, Space and the arrows do nothing on the screen behind a sheet that is open.
    func testKeysWithoutAModifierDoNothingBehindASheet() {
        app.launchArguments += ["-screen", "import"]
        app.launch()
        XCTAssertTrue(app.staticTexts["Evening glow"].waitForExistence(timeout: 60))
        // The home screen is behind the sheet, and does not hear these.
        key(.rightArrow)
        key(.space)
        XCTAssertFalse(element("play-button").waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["Evening glow"].exists)
        expectEscape("closes the sheet", app.staticTexts["Evening glow"])
    }

    /// The home screen's keys are letters to a field: Space types a space, and opens nothing.
    func testAFieldKeepsTheKeysThatAreTypedInIt() {
        app.launch()
        XCTAssertTrue(element("show-aurora").waitForExistence(timeout: 60))
        key("n", .command)
        let name = element("editor-name")
        XCTAssertTrue(name.waitForExistence(timeout: 10))
        name.tap()
        name.typeText("a b")
        let value = name.value as? String ?? ""
        XCTAssertTrue(value.contains("a b"), "a space is typed: \(value)")
        XCTAssertTrue(name.exists, "and the editor is still there")
    }
}
