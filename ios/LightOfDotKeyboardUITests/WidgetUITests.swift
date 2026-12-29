import XCTest

/// Puts the app's widgets on the simulator's home screen and starts a show from one, and looks at the Live
/// Activity on the Lock Screen (spec/widgets.md). Demo mode only: no bridge is needed and no light is
/// touched. Run when asked for, like the keyboard tests beside it.
final class WidgetUITests: XCTestCase {
    private let home = XCUIApplication(bundleIdentifier: "com.apple.springboard")
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-demo", "YES", "-playsSounds", "NO", "-intro", "NO"]
    }

    /// Kept where `WIDGET_PICTURES` says (given to the tests as `TEST_RUNNER_WIDGET_PICTURES`), and in the result.
    private func picture(_ name: String) {
        let shot = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: shot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        if let folder = ProcessInfo.processInfo.environment["WIDGET_PICTURES"] {
            try? shot.pngRepresentation.write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(name).png"))
        }
    }

    func testAWidgetIsAddedAndStartsAShow() throws {
        app.launch()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 60))
        // The app writes what the widgets show when it leaves the screen.
        sleep(3)
        XCUIDevice.shared.press(.home)
        XCTAssertTrue(home.wait(for: .runningForeground, timeout: 20))
        sleep(2)

        for pages in [0, 1] {
            try addWidget(swipes: pages)
        }
        let done = home.buttons["Done"]
        if done.waitForExistence(timeout: 5) { done.tap() }
        sleep(4)
        picture("widgets")

        let start = home.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Start '")).firstMatch
        XCTAssertTrue(start.waitForExistence(timeout: 20), "the widget has a start button")
        start.tap()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 30), "in demo mode the button opens the app")
        sleep(3)
        picture("widget-opened")
    }

    private func addWidget(swipes: Int) throws {
        if !home.buttons["Edit"].exists {
            home.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.72)).press(forDuration: 2)
        }
        XCTAssertTrue(home.buttons["Edit"].waitForExistence(timeout: 10), "the home screen can be edited")
        home.buttons["Edit"].tap()
        home.buttons["Add Widget"].tap()
        let search = home.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 20))
        search.tap()
        search.typeText("Huedot")
        let row = home.cells.containing(NSPredicate(format: "label CONTAINS 'Light of Huedot'")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 20), "the app is in the list of widgets")
        row.tap()
        let add = home.buttons.matching(NSPredicate(format: "label CONTAINS 'Add Widget'")).firstMatch
        XCTAssertTrue(add.waitForExistence(timeout: 20))
        sleep(2)
        for _ in 0..<swipes {
            home.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.5))
                .press(forDuration: 0.05, thenDragTo: home.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.5)))
            sleep(1)
        }
        picture("gallery-\(swipes)")
        add.tap()
        sleep(2)
    }

    func testTheLiveActivityOnTheLockScreen() {
        for (name, playing) in [("one", "kitchen=campfire"), ("two", "kitchen=campfire,bedroom=ocean")] {
            app.launchArguments = ["-demo", "YES", "-storeshots", "YES", "-playsSounds", "NO", "-intro", "NO", "-playing", playing]
            app.launch()
            XCTAssertTrue(app.wait(for: .runningForeground, timeout: 60))
            sleep(4)
            // Locks the simulator, and lights its screen up again.
            XCUIDevice.shared.perform(NSSelectorFromString("pressLockButton"))
            sleep(2)
            XCUIDevice.shared.press(.home)
            sleep(3)
            picture("live-activity-\(name)")
            XCUIDevice.shared.press(.home)
            sleep(2)
            app.terminate()
        }
    }
}
