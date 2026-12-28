import XCTest
@testable import LightOfDot

/// The app with a keyboard alone (spec/keyboard.md): when each command can be used and what it does, and
/// where the arrow keys lead in a grid of tiles.
@MainActor
final class KeyboardTests: XCTestCase {
    private func model(demo: Bool = true) -> AppModel {
        let model = AppModel(storage: Storage(defaults: UserDefaults(suiteName: "keys-\(UUID().uuidString)")!))
        if demo {
            model.enterDemo()
        }
        return model
    }

    // MARK: - Commands

    func testBeforeTheAppIsSetUpNoCommandCanBeUsed() {
        let model = model(demo: false)
        for command in KeyCommand.allCases {
            XCTAssertFalse(model.canPerform(command), "\(command)")
            model.perform(command)
        }
        XCTAssertEqual(model.path, [])
        XCTAssertNil(model.linkEntry)
    }

    func testSettingsOpensOnceAndBackLeavesIt() {
        let model = model()
        XCTAssertTrue(model.canPerform(.settings))
        XCTAssertFalse(model.canPerform(.back), "the home screen has nothing behind it")
        model.perform(.settings)
        XCTAssertEqual(model.path, [.settings])
        XCTAssertFalse(model.canPerform(.settings), "it is open")
        model.perform(.settings)
        XCTAssertEqual(model.path, [.settings])
        model.perform(.back)
        XCTAssertEqual(model.path, [])
    }

    func testSettingsOpensOverAShowAndBackReturnsToIt() {
        let model = model()
        model.path = [.show("ocean")]
        model.perform(.settings)
        XCTAssertEqual(model.path, [.show("ocean"), .settings])
        model.perform(.back)
        XCTAssertEqual(model.path, [.show("ocean")])
    }

    func testANewShowOpensTheEditorAndNothingLeavesTheEditorBehind() {
        let model = model()
        model.perform(.newShow)
        XCTAssertEqual(model.path, [.editor(nil)])
        // The editor asks before it throws changes away; a shortcut does not go round that.
        for command in [KeyCommand.newShow, .settings, .back] {
            XCTAssertFalse(model.canPerform(command), "\(command)")
            model.perform(command)
        }
        XCTAssertEqual(model.path, [.editor(nil)])
    }

    func testPlayOrStopIsForTheShowOnScreen() async {
        let model = model()
        XCTAssertFalse(model.canPerform(.playOrStop), "the home screen shows no one show")
        model.path = [.settings]
        XCTAssertFalse(model.canPerform(.playOrStop))
        model.path = [.show("no-such-show")]
        XCTAssertFalse(model.canPerform(.playOrStop))

        model.path = [.show("ocean")]
        XCTAssertTrue(model.canPerform(.playOrStop))
        XCTAssertFalse(model.stopsShowOnScreen)
        model.perform(.playOrStop)
        for _ in 0..<200 where model.activeShowID != "ocean" {
            try? await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertEqual(model.activeShowID, "ocean")
        XCTAssertTrue(model.stopsShowOnScreen, "now the same keys stop it")
        model.perform(.playOrStop)
        XCTAssertNil(model.activeShowID)
    }

    func testPlayOrStopStopsOnlyTheShowOnScreenInTheCurrentPlace() async {
        let model = model()
        await model.start(ShowCatalog.show(id: "campfire")!, in: DemoPlace.kitchen.groupID, announce: false)
        model.path = [.show("ocean")]
        XCTAssertFalse(model.stopsShowOnScreen, "another show plays, in another place")
        await model.start(ShowCatalog.show(id: "ocean")!, announce: false)
        XCTAssertTrue(model.stopsShowOnScreen)
        model.perform(.playOrStop)
        XCTAssertEqual(model.sessions.map(\.show.id), ["campfire"], "the other place plays on")
        model.stopAll()
    }

    func testStopAllIsThereWhileSomethingPlays() async {
        let model = model()
        XCTAssertFalse(model.canPerform(.stopAll))
        await model.start(ShowCatalog.show(id: "campfire")!, in: DemoPlace.kitchen.groupID, announce: false)
        await model.start(ShowCatalog.show(id: "ocean")!, announce: false)
        XCTAssertTrue(model.canPerform(.stopAll))
        model.perform(.stopAll)
        XCTAssertEqual(model.sessions.count, 0)
        XCTAssertFalse(model.canPerform(.stopAll))
    }

    func testAddingFromALinkOpensItsSheetOnce() {
        let model = model()
        XCTAssertTrue(model.canPerform(.importShow))
        model.perform(.importShow)
        XCTAssertNotNil(model.linkEntry)
        XCTAssertFalse(model.canPerform(.importShow))
    }

    // MARK: - Arrow keys in a grid

    func testArrowsMoveWithinARowAndStopAtItsEnds() {
        // Seventeen tiles, five to a row: rows of 5, 5, 5 and 2.
        XCTAssertEqual(GridKeys.index(from: 0, .right, count: 17, columns: 5), 1)
        XCTAssertEqual(GridKeys.index(from: 4, .right, count: 17, columns: 5), nil, "the row ends")
        XCTAssertEqual(GridKeys.index(from: 5, .left, count: 17, columns: 5), nil, "and the focus is not carried round")
        XCTAssertEqual(GridKeys.index(from: 6, .left, count: 17, columns: 5), 5)
        XCTAssertEqual(GridKeys.index(from: 16, .right, count: 17, columns: 5), nil, "the last tile")
    }

    func testArrowsMoveBetweenRowsAndTheShortLastRowIsReached() {
        XCTAssertEqual(GridKeys.index(from: 7, .up, count: 17, columns: 5), 2)
        XCTAssertEqual(GridKeys.index(from: 2, .up, count: 17, columns: 5), nil)
        XCTAssertEqual(GridKeys.index(from: 2, .down, count: 17, columns: 5), 7)
        XCTAssertEqual(GridKeys.index(from: 10, .down, count: 17, columns: 5), 15)
        XCTAssertEqual(GridKeys.index(from: 14, .down, count: 17, columns: 5), 16, "no tile is below: the last one")
        XCTAssertEqual(GridKeys.index(from: 15, .down, count: 17, columns: 5), nil)
        XCTAssertEqual(GridKeys.index(from: 16, .up, count: 17, columns: 5), 11)
    }

    func testOneColumnAndGridsThatAreNotThere() {
        XCTAssertEqual(GridKeys.index(from: 0, .down, count: 3, columns: 1), 1)
        XCTAssertEqual(GridKeys.index(from: 1, .up, count: 3, columns: 1), 0)
        XCTAssertEqual(GridKeys.index(from: 1, .left, count: 3, columns: 1), nil)
        XCTAssertEqual(GridKeys.index(from: 1, .right, count: 3, columns: 1), nil)
        XCTAssertEqual(GridKeys.index(from: 0, .right, count: 0, columns: 5), nil)
        XCTAssertEqual(GridKeys.index(from: 9, .left, count: 3, columns: 5), nil)
    }

    func testAsManyColumnsAsTheGridItselfFits() {
        // The grid puts in as many tiles of the smallest width as fit, with 14 between them.
        XCTAssertEqual(GridKeys.columns(in: 353, minimum: 156, spacing: 14), 2, "a phone")
        XCTAssertEqual(GridKeys.columns(in: 325, minimum: 156, spacing: 14), 1)
        XCTAssertEqual(GridKeys.columns(in: 326, minimum: 156, spacing: 14), 2)
        XCTAssertEqual(GridKeys.columns(in: 1032, minimum: 180, spacing: 14), 5, "a Mac window as it opens")
        XCTAssertEqual(GridKeys.columns(in: 40, minimum: 156, spacing: 14), 1, "never none")
    }

    #if os(macOS)
    func testOnAMacKeyboardNavigationIsOnUnlessThePersonChoseOtherwise() {
        let suite = "keys-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        KeyboardNavigation.turnOnByDefault(in: defaults)
        if UserDefaults.standard.persistentDomain(forName: UserDefaults.globalDomain)?[KeyboardNavigation.key] == nil {
            XCTAssertEqual(defaults.integer(forKey: KeyboardNavigation.key), 2)
        }
        // What the person chose comes before what the app registers.
        defaults.set(0, forKey: KeyboardNavigation.key)
        XCTAssertEqual(defaults.integer(forKey: KeyboardNavigation.key), 0)
    }
    #endif
}
