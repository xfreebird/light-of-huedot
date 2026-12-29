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

    func testReadsWhatIsShownAsCarriedAndAsRefused() {
        XCTAssertEqual(
            PictureArguments(defaults: defaults(["carried": "kitchen=campfire"])), PictureArguments(carried: "kitchen=campfire")
        )
        XCTAssertEqual(PictureArguments(defaults: defaults(["refused": "YES"])), PictureArguments(refused: true))
        XCTAssertEqual(
            PictureArguments(defaults: defaults(["screen": "settings", "refused": "YES"])), PictureArguments(screen: .settings, refused: true)
        )
    }

    // MARK: - A carried place (spec/on-the-bridge.md)

    @MainActor
    func testAPlaceIsShownAsCarriedBesideWhatPlays() async {
        let model = demoModel()
        await PictureArguments(playing: "room=aurora,kitchen=ocean", carried: "kitchen=campfire,attic=zen,bedroom=sound").apply(to: model)
        XCTAssertEqual(model.sessions.map(\.place.id), [DemoPlace.room.groupID, DemoPlace.kitchen.groupID])
        XCTAssertEqual(model.sessions.map(\.show.id), ["aurora", "campfire"], "the carried place is shown so, whatever was started there")
        XCTAssertEqual(model.sessions.map(\.isOnBridge), [false, true])
        XCTAssertEqual(model.carryOnRefusals, [])
        model.stopAll()
    }

    @MainActor
    func testSettingsCanBeShownAfterABridgeRefused() async {
        let model = demoModel()
        await PictureArguments(screen: .settings, refused: true).apply(to: model)
        XCTAssertEqual(model.path, [.settings])
        XCTAssertEqual(model.carryOnRefusals, [L10n.hueBridge])
    }

    @MainActor
    func testNothingIsShownAsCarriedOutsideDemoMode() async {
        let model = AppModel(storage: Storage(defaults: defaults()))
        await PictureArguments(carried: "kitchen=campfire", refused: true).apply(to: model)
        XCTAssertEqual(model.sessions.count, 0)
        XCTAssertEqual(model.carryOnRefusals, [])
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

    // MARK: - The sound of a community show, with a stand-in for the website

    /// The app in demo mode with a folder for its sounds, a player that only takes notes, and the
    /// fetcher the app starts with.
    @MainActor
    private func soundModel() throws -> (AppModel, folder: URL) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("pictures-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let library = SoundLibrary(directory: folder.appendingPathComponent("Sounds", isDirectory: true))
        let model = AppModel(storage: Storage(defaults: defaults()), sounds: library)
        model.soundOutput = FakeSoundOutput()
        model.soundFetcher = WebSoundFetcher()
        model.enterDemo()
        return (model, folder)
    }

    func testReadsWhatStandsInForTheWebsite() {
        XCTAssertEqual(PictureArguments(defaults: defaults(["linksound": "offline"])), PictureArguments(linkSound: "offline"))
        XCTAssertEqual(
            PictureArguments(defaults: defaults(["screen": "import", "linksound": "/tmp/a.m4a"])),
            PictureArguments(screen: .link, linkSound: "/tmp/a.m4a")
        )
    }

    @MainActor
    func testTheImportScreenOffersTheSampleWithTheSoundOfAFile() async throws {
        let (model, folder) = try soundModel()
        let data = SoundLibrary.testTone(seconds: 0.1)
        let file = folder.appendingPathComponent("Glow.mp3")
        try data.write(to: file)
        await PictureArguments(screen: .link, linkSound: file.path).apply(to: model)

        guard case .offer(let show, let sound)? = model.linkEntry else { return XCTFail("nothing is on offer") }
        XCTAssertEqual(show, PictureArguments.sample)
        XCTAssertEqual(sound, CommunitySound(file: "evening-glow.mp3", size: String(data.count), sum: SoundSum.of(data)))
        XCTAssertTrue(model.soundFetcher is StandInSoundSite, "the real website is out of reach for this run")
        await model.soundsSettled()
        XCTAssertTrue(model.sounds.isEmpty, "and nothing is fetched before the person chooses")

        // The person chooses to have the sound: it comes from the file.
        let added = model.add(shared: show, sound: sound)
        await model.soundsSettled()
        XCTAssertEqual(model.sound(for: added.id)?.name, "evening-glow.mp3")
        XCTAssertNil(model.soundOffer(for: added.id))
    }

    @MainActor
    func testAWebsiteThatDoesNotAnswerLeavesTheOfferOnTheShowsScreen() async throws {
        let (model, _) = try soundModel()
        await PictureArguments(screen: .sound, show: "ocean", linkSound: "offline").apply(to: model)
        await model.soundsSettled()
        XCTAssertEqual(model.path, [.show("ocean")])
        XCTAssertEqual(model.soundOffer(for: "ocean"), .failed)
        XCTAssertNil(model.sound(for: "ocean"))

        // Trying again asks the stand-in again, never the website.
        model.fetchOfferedSound(for: "ocean")
        await model.soundsSettled()
        XCTAssertEqual(model.soundOffer(for: "ocean"), .failed)

        await PictureArguments(screen: .show, show: "ocean", linkSound: "none").apply(to: model)
        XCTAssertNil(model.soundOffer(for: "ocean"), "and the offer can be taken away again")
    }

    @MainActor
    func testAFileInPlaceOfTheWebsiteBecomesTheShowsSound() async throws {
        let (model, folder) = try soundModel()
        let file = folder.appendingPathComponent("Glow.m4a")
        try SoundLibrary.testTone(seconds: 0.1).write(to: file)
        await PictureArguments(screen: .show, show: "ocean", linkSound: file.path).apply(to: model)
        await model.soundsSettled()
        XCTAssertEqual(model.sound(for: "ocean")?.name, "evening-glow.m4a")
        XCTAssertNil(model.soundOffer(for: "ocean"))
    }

    // MARK: - Only in demo mode

    @MainActor
    func testOutsideDemoModeNothingHappens() async {
        // As the app is before it has a bridge, and as it is with one: not in demo mode.
        let model = AppModel(storage: Storage(defaults: defaults()))
        await PictureArguments(screen: .show, show: "custom", autoplay: true, linkSound: "offline").apply(to: model)
        XCTAssertEqual(model.path, [])
        XCTAssertNil(model.activeShowID)
        XCTAssertNil(model.linkEntry)
        XCTAssertEqual(model.customShows, [])
        XCTAssertNil(model.soundFetcher, "nothing is put in the website's place")
    }

    #if canImport(Darwin)
    @MainActor
    func testTheStandInForICloudIsOnlyForDemoRunsThatAskForIt() {
        XCTAssertEqual(StandInSoundCloud.behaviour(in: defaults(["demo": "YES", "soundcloud": "full"])), .full)
        XCTAssertEqual(StandInSoundCloud.behaviour(in: defaults(["demo": "YES", "soundcloud": "ok"])), .roomy)
        XCTAssertNil(StandInSoundCloud.behaviour(in: defaults(["soundcloud": "full"])), "not outside demo mode")
        XCTAssertNil(StandInSoundCloud.behaviour(in: defaults(["demo": "YES"])))
        XCTAssertNil(StandInSoundCloud.behaviour(in: defaults(["demo": "YES", "soundcloud": "something"])))
    }
    #endif

    @MainActor
    func testTheArgumentsAreReadFromTheDefaultsTheyAreGivenIn() async {
        let model = demoModel()
        await PictureArguments.apply(to: model, defaults: defaults(["screen": "settings"]))
        XCTAssertEqual(model.path, [.settings])
        await PictureArguments.apply(to: model, defaults: defaults())
        XCTAssertEqual(model.path, [.settings], "no argument, nothing changes")
    }
}
