import XCTest
@testable import LightOfDot

/// The start arguments that open the app on one screen for its pictures: what they are read as, what they
/// open, and that they keep to demo mode and store nothing.
final class PictureArgumentsTests: XCTestCase {
    private final class CountingCloud: CloudStore {
        private(set) var writes = 0
        func data(forKey key: String) -> Data? { nil }
        func set(_ data: Data, forKey key: String) { writes += 1 }
    }

    private func defaults(_ values: [String: String] = [:]) -> UserDefaults {
        let defaults = UserDefaults(suiteName: "pictures-\(UUID().uuidString)")!
        values.forEach { defaults.set($1, forKey: $0) }
        return defaults
    }

    @MainActor
    private func demoModel(_ defaults: UserDefaults? = nil, cloud: CloudStore? = nil) -> AppModel {
        let model = AppModel(storage: Storage(defaults: defaults ?? self.defaults()), cloud: cloud, cloudAccount: { true })
        model.enterDemo()
        return model
    }

    // MARK: - Reading

    func testWithoutAnArgumentThereIsNothingToDo() {
        XCTAssertNil(PictureArguments(defaults: defaults()))
        XCTAssertNil(PictureArguments(defaults: defaults(["demo": "YES", "appearance": "dark", "storeshots": "YES"])))
    }

    func testReadsTheScreenTheShowAndWhetherItPlays() {
        XCTAssertEqual(
            PictureArguments(defaults: defaults(["screen": "show", "show": "ocean", "autoplay": "YES"])),
            PictureArguments(screen: .show, show: "ocean", autoplay: true)
        )
        XCTAssertEqual(PictureArguments(defaults: defaults(["screen": "import"])), PictureArguments(screen: .link))
        XCTAssertEqual(PictureArguments(defaults: defaults(["show": "custom"])), PictureArguments(screen: .home, show: "custom"))
        XCTAssertEqual(PictureArguments(defaults: defaults(["autoplay": "YES"])), PictureArguments(autoplay: true))
        XCTAssertEqual(PictureArguments(defaults: defaults(["screen": "nowhere"])), PictureArguments(screen: .home))
        for screen in PictureArguments.Screen.allCases {
            XCTAssertEqual(PictureArguments(defaults: defaults(["screen": screen.rawValue]))?.screen, screen)
        }
    }

    func testReadsThePlaceAndWhatPlaysWhere() {
        XCTAssertEqual(
            PictureArguments(defaults: defaults(["place": "kitchen", "playing": "kitchen=campfire,bedroom=ocean"])),
            PictureArguments(place: .kitchen, playing: "kitchen=campfire,bedroom=ocean")
        )
        XCTAssertEqual(PictureArguments(defaults: defaults(["place": "Bedroom"]))?.place, .bedroom)
        XCTAssertEqual(PictureArguments(defaults: defaults(["place": "attic"])), PictureArguments(screen: .home), "no such demo place: the current one stays")
        XCTAssertEqual(PictureArguments(defaults: defaults(["playing": "room=aurora"]))?.screen, .home)
    }

    // MARK: - Demo places

    @MainActor
    func testThePlaceBecomesTheCurrentOne() async {
        let model = demoModel()
        await PictureArguments(screen: .show, show: "ocean", place: .bedroom).apply(to: model)
        XCTAssertEqual(model.selectedGroup?.id, DemoPlace.bedroom.groupID)
        XCTAssertEqual(model.path, [.show("ocean")])
        XCTAssertFalse(model.isPlaying)
    }

    @MainActor
    func testShowsAreStartedInTheDemoPlacesThatAreNamedInThatOrder() async throws {
        let sound = try XCTUnwrap(ShowCatalog.all.first { $0.pattern == .sound })
        let model = demoModel()
        await PictureArguments(playing: "kitchen=campfire,bedroom=ocean,room=\(sound.id),bedroom=no-such-show").apply(to: model)
        XCTAssertEqual(model.sessions.map(\.place.id), [DemoPlace.kitchen.groupID, DemoPlace.bedroom.groupID])
        XCTAssertEqual(model.sessions.map(\.show.id), ["campfire", "ocean"], "never the show that follows sound")
        XCTAssertEqual(model.selectedGroup?.id, DemoPlace.room.groupID, "the current place stays")
        XCTAssertEqual(model.path, [])
        model.stopAll()
    }

    @MainActor
    func testAutoplayPlaysInTheCurrentPlaceBesideWhatPlaysElsewhere() async {
        let model = demoModel()
        await PictureArguments(screen: .show, show: "aurora", autoplay: true, playing: "kitchen=campfire").apply(to: model)
        XCTAssertEqual(model.sessions.map(\.show.id), ["campfire", "aurora"])
        XCTAssertEqual(model.activeShowID, "aurora")
        model.stopAll()
    }

    // MARK: - Opening a screen

    @MainActor
    func testTheShowScreenOpensOnTheNamedShowAndNothingPlays() async {
        let model = demoModel()
        await PictureArguments(screen: .show, show: "ocean").apply(to: model)
        XCTAssertEqual(model.path, [.show("ocean")])
        XCTAssertNil(model.activeShowID)
    }

    @MainActor
    func testWithoutANameTheFirstShowIsTaken() async {
        let model = demoModel()
        await PictureArguments(screen: .show, show: "no such show").apply(to: model)
        XCTAssertEqual(model.path, [.show(ShowCatalog.all[0].id)])
    }

    @MainActor
    func testAutoplayPlaysTheShowBehindWhateverScreenWasAskedFor() async {
        let model = demoModel()
        await PictureArguments(screen: .home, show: "ocean", autoplay: true).apply(to: model)
        XCTAssertEqual(model.path, [])
        XCTAssertEqual(model.activeShowID, "ocean")
        model.stopAll()
    }

    @MainActor
    func testTheShowThatFollowsSoundIsNeverStarted() async throws {
        let sound = try XCTUnwrap(ShowCatalog.all.first { $0.pattern == .sound })
        let model = demoModel()
        await PictureArguments(screen: .show, show: sound.id, autoplay: true).apply(to: model)
        XCTAssertEqual(model.path, [.show(sound.id)])
        XCTAssertNil(model.activeShowID)
    }

    @MainActor
    func testSettingsAndTheEditorOpen() async {
        let model = demoModel()
        await PictureArguments(screen: .settings).apply(to: model)
        XCTAssertEqual(model.path, [.settings])
        // A built-in show cannot be changed, so the editor opens on a new one.
        await PictureArguments(screen: .editor, show: "ocean").apply(to: model)
        XCTAssertEqual(model.path, [.editor(nil)])
    }

    @MainActor
    func testTheListOfPlacesOpensOverTheHomeScreen() async {
        let model = demoModel()
        XCTAssertFalse(model.showsPlaces)
        await PictureArguments(screen: .places, playing: "kitchen=campfire").apply(to: model)
        XCTAssertTrue(model.showsPlaces)
        XCTAssertEqual(model.path, [])
        XCTAssertEqual(model.sessions.map(\.show.id), ["campfire"])
        model.stopAll()
    }

    @MainActor
    func testAShowsScreenCanOpenAtItsSound() async {
        let model = demoModel()
        await PictureArguments(screen: .show, show: "ocean").apply(to: model)
        XCTAssertFalse(model.opensAtSound)
        await PictureArguments(screen: .sound, show: "ocean").apply(to: model)
        XCTAssertTrue(model.opensAtSound)
        XCTAssertEqual(model.path, [.show("ocean")])
        XCTAssertFalse(model.isPlaying)
    }

    // MARK: - The sample show

    @MainActor
    func testTheSampleShowIsOnTheScreensAndIsNotStoredOrSentToICloud() async {
        let stored = defaults()
        let cloud = CountingCloud()
        let model = demoModel(stored, cloud: cloud)
        let writesBefore = cloud.writes

        await PictureArguments(screen: .editor, show: "custom", autoplay: true).apply(to: model)

        let sample = PictureArguments.sample
        XCTAssertEqual(model.path, [.editor(sample.id)])
        XCTAssertEqual(model.customShows, [sample.sanitized])
        XCTAssertEqual(model.activeShowID, sample.id)
        // What the app does whenever it comes to the front.
        model.syncShows()
        XCTAssertEqual(cloud.writes, writesBefore)
        XCTAssertEqual(Storage(defaults: stored).customShows, [])
        XCTAssertEqual(Storage(defaults: stored).showLedger, ShowLedger())
        model.stopAll()
    }

    @MainActor
    func testTheImportScreenOffersTheSampleAndAddsNothing() async {
        let model = demoModel()
        await PictureArguments(screen: .link).apply(to: model)
        XCTAssertEqual(model.linkEntry, .offer(PictureArguments.sample))
        XCTAssertEqual(model.customShows, [])
        XCTAssertEqual(model.path, [])
    }

    // MARK: - Only in demo mode

    @MainActor
    func testOutsideDemoModeNothingHappens() async {
        // As the app is before it has a bridge, and as it is with one: not in demo mode.
        let model = AppModel(storage: Storage(defaults: defaults()))
        await PictureArguments(screen: .show, show: "custom", autoplay: true).apply(to: model)
        XCTAssertEqual(model.path, [])
        XCTAssertNil(model.activeShowID)
        XCTAssertNil(model.linkEntry)
        XCTAssertEqual(model.customShows, [])
    }

    @MainActor
    func testTheArgumentsAreReadFromTheDefaultsTheyAreGivenIn() async {
        let model = demoModel()
        await PictureArguments.apply(to: model, defaults: defaults(["screen": "settings"]))
        XCTAssertEqual(model.path, [.settings])
        await PictureArguments.apply(to: model, defaults: defaults())
        XCTAssertEqual(model.path, [.settings], "no argument, nothing changes")
    }
}
