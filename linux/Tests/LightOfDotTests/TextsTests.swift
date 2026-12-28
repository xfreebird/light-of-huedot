import XCTest
@testable import LightOfDot

/// The texts come from strings/strings.json through generated code. These pin down what a slip in the
/// generator or in the lookup would break: plural forms, values filled in, a literal percent sign, and the
/// language taken from the desktop. The same checks as in the Windows app's tests.
final class TextsTests: XCTestCase {
    func testPluralFormsFollowTheNumber() {
        XCTAssertEqual(L10n.countLights(1), "1 light")
        XCTAssertEqual(L10n.countLights(3), "3 lights")
        XCTAssertEqual(L10n.countDots(6), "6 dots")
        XCTAssertEqual(L10n.customDescription(1), "Your own show. Its one step repeats for as long as it plays.")
        XCTAssertEqual(L10n.customDescription(4), "Your own show. Its 4 steps repeat for as long as it plays.")
    }

    func testValuesAreFilledIn() {
        XCTAssertEqual(L10n.commonTwoParts(first: "Office", second: L10n.countLights(3)), "Office · 3 lights")
        XCTAssertEqual(L10n.editorStepOfWithLength(number: 2, count: 5, length: "4 s"), "Step 2 of 5, 4 s")
        XCTAssertEqual(L10n.durationMinutesSeconds(minutes: 1, seconds: 12), "1 min 12 s")
        XCTAssertEqual(L10n.shareMessage("Evening glow"), "“Evening glow”, a light show for Light of Huedot")
        XCTAssertEqual(L10n.commonPercent(40), "40 %")
    }

    func testOnlyNamesThatHaveAValueAreReplaced() {
        XCTAssertEqual(L10n.fill("{a} and {b}", ["a": "one", "b": "two"]), "one and two")
        XCTAssertEqual(L10n.fill("{a} and {b}", ["a": "one"]), "one and {b}")
        XCTAssertEqual(L10n.fill("{a} twice {a}", ["a": "x"]), "x twice x")
        XCTAssertEqual(L10n.fill("an open { brace", ["a": "one"]), "an open { brace")
        XCTAssertEqual(L10n.fill("{a}", ["a": "{a}"]), "{a}", "a value is not read again")
        XCTAssertEqual(L10n.fill("nothing to fill", [:]), "nothing to fill")
    }

    func testEveryBuiltInShowHasItsWords() {
        for show in ShowCatalog.all {
            XCTAssertFalse(show.name.trimmingCharacters(in: .whitespaces).isEmpty, show.id)
            XCTAssertFalse(show.tagline.trimmingCharacters(in: .whitespaces).isEmpty, show.id)
        }
        XCTAssertEqual(ShowCatalog.all.first?.name, "Aurora")
        XCTAssertEqual(ShowCatalog.all.last?.name, "Live Sound")
    }

    func testEveryTextHasWordsInTheSourceLanguage() throws {
        let source = try XCTUnwrap(L10n.tables[L10n.sourceLanguage])
        XCTAssertFalse(source.isEmpty)
        for (key, text) in source {
            XCTAssertFalse(text.isEmpty, key)
        }
        // A key nobody wrote shows itself rather than nothing.
        XCTAssertEqual(L10n.text("no.such.text"), "no.such.text")
    }

    func testTheLanguageIsTheDesktopsAsTheEnvironmentGivesIt() {
        XCTAssertEqual(L10n.preferredLanguages(["LANGUAGE": "ro:en_GB", "LANG": "de_DE.UTF-8"]), ["ro", "en_GB", "de_DE.UTF-8"])
        XCTAssertEqual(L10n.preferredLanguages(["LC_ALL": "fr_FR.UTF-8", "LC_MESSAGES": "ro_MD", "LANG": "de_DE"]), ["fr_FR.UTF-8"])
        XCTAssertEqual(L10n.preferredLanguages(["LC_MESSAGES": "ro_MD", "LANG": "de_DE"]), ["ro_MD"])
        XCTAssertEqual(L10n.preferredLanguages(["LANG": ""]), [])
        XCTAssertEqual(L10n.preferredLanguages([:]), [])
    }

    func testALanguageTheSourceDoesNotHaveFallsBackToTheSourceLanguage() {
        XCTAssertEqual(L10n.choose(["xx_YY.UTF-8"]), "en")
        XCTAssertEqual(L10n.choose(["EN_gb.UTF-8@euro"]), "en")
        XCTAssertEqual(L10n.choose(["xx", "en_US"]), "en")
        XCTAssertEqual(L10n.choose(["C"]), "en")
        XCTAssertEqual(L10n.choose([]), "en")
        XCTAssertNotNil(L10n.tables[L10n.languageTag])
    }

    func testPluralFormsAreChosenAsEachLanguageCounts() {
        XCTAssertEqual(L10n.pluralForm("en", 1), "one")
        XCTAssertEqual(L10n.pluralForm("en", 0), "other")
        XCTAssertEqual(L10n.pluralForm("en", 2), "other")
        XCTAssertEqual(L10n.pluralForm("fr", 0), "one")
        XCTAssertEqual(L10n.pluralForm("ro", 0), "few")
        XCTAssertEqual(L10n.pluralForm("ro", 19), "few")
        XCTAssertEqual(L10n.pluralForm("ro", 20), "other")
        XCTAssertEqual(L10n.pluralForm("ro-MD", 101), "few")
        XCTAssertEqual(L10n.pluralForm("ru", 21), "one")
        XCTAssertEqual(L10n.pluralForm("ru", 3), "few")
        XCTAssertEqual(L10n.pluralForm("ru", 11), "many")
        XCTAssertEqual(L10n.pluralForm("pl", 22), "few")
        XCTAssertEqual(L10n.pluralForm("ja", 1), "other")
    }
}
