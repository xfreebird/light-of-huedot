import XCTest
@testable import LightOfDot

/// The texts come from strings/strings.json through generated code. These pin down the parts a slip in the
/// generator would break: plural forms, values filled in, and a literal percent sign.
final class StringsTests: XCTestCase {
    func testPluralFormsFollowTheNumber() {
        XCTAssertEqual(L10n.countLights(1), "1 light")
        XCTAssertEqual(L10n.countLights(3), "3 lights")
        XCTAssertEqual(L10n.countDots(6), "6 dots")
        XCTAssertEqual(L10n.customDescription(1), "Your own show. Its one step repeats for as long as it plays.")
        XCTAssertEqual(L10n.customDescription(4), "Your own show. Its 4 steps repeat for as long as it plays.")
    }

    func testValuesAreFilledInInOrder() {
        XCTAssertEqual(L10n.commonTwoParts(first: "Office", second: L10n.countLights(3)), "Office · 3 lights")
        XCTAssertEqual(L10n.editorStepOfWithLength(number: 2, count: 5, length: "4 s"), "Step 2 of 5, 4 s")
        XCTAssertEqual(L10n.pairWaitingFor(name: "Hue Bridge", seconds: 12), "Waiting for Hue Bridge · 12 s")
        XCTAssertEqual(L10n.durationMinutesSeconds(minutes: 1, seconds: 12), "1 min 12 s")
    }

    func testAPercentSignStaysAPercentSign() {
        XCTAssertEqual(L10n.commonPercent(40), "40 %")
        XCTAssertEqual(L10n.commonPercentSpoken(40), "40 percent")
    }

    func testEveryBuiltInShowHasItsWords() {
        for show in ShowCatalog.all {
            XCTAssertFalse(show.name.isEmpty, show.id)
            XCTAssertFalse(show.name.contains("catalog."), "\(show.id) shows its key, not its name")
            XCTAssertFalse(show.tagline.contains("catalog."), show.id)
            XCTAssertFalse(show.description.contains("catalog."), show.id)
        }
        XCTAssertEqual(ShowCatalog.all.first?.name, "Aurora")
        XCTAssertEqual(ShowCatalog.all.last?.name, "Live Sound")
    }
}
