import XCTest
@testable import LightOfDot

/// The sounds of shows on Apple TV (spec/show-sound.md, section 4): they arrive through iCloud, they play
/// through the TV, and the Apple TV adds, changes and removes nothing. The "iPhone" is the model as the
/// iOS app starts it and the "Apple TV" the model as the Apple TV app starts it (`TVCloud.model`); the
/// key-value store and the database are the stand-ins of `SoundFakes`, shared by the two.
@MainActor
final class TVSoundTests: XCTestCase {
    private var root: URL!
    private let store = FakeCloudStore()
    private var cloud: FakeSoundCloud!
    private let clock = TestClock()
    private let aurora = ShowCatalog.show(id: "aurora")!

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("tv-sound-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        cloud = FakeSoundCloud(events: store.events)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: root)
    }

    private func storage() -> Storage {
        Storage(defaults: UserDefaults(suiteName: "tv-sound-\(UUID().uuidString)")!)
    }

    private func library(_ name: String) -> SoundLibrary {
        SoundLibrary(directory: root.appendingPathComponent(name).appendingPathComponent("Sounds", isDirectory: true))
    }

    /// The person's iPhone: sounds are given, changed and removed on it.
    private func phone() -> AppModel {
        let model = AppModel(
            storage: storage(), cloud: store, cloudAccount: { true }, now: { [clock] in clock.date },
            sounds: library("phone"), soundCloud: cloud
        )
        model.soundOutput = FakeSoundOutput()
        model.enterDemo()
        return model
    }

    private func television(_ storage: Storage? = nil) -> (AppModel, FakeSoundOutput) {
        let model = TVCloud.model(
            reading: store, storage: storage ?? self.storage(), now: { [clock] in clock.date },
            sounds: library("tv"), soundCloud: cloud
        )
        let output = FakeSoundOutput()
        model.soundOutput = output
        model.enterDemo()
        return (model, output)
    }

    private func audio(_ name: String = "Rain on the roof.wav", seconds: Double = 0.2) throws -> URL {
        let file = root.appendingPathComponent(name)
        try SoundLibrary.testTone(seconds: seconds).write(to: file)
        return file
    }

    /// The iPhone gives a show a sound, and iCloud has it.
    private func give(_ file: URL, to showID: String, on phone: AppModel, volume: Double? = nil) async {
        _ = await phone.setSound(from: file, for: showID)
        if let volume {
            phone.setSoundVolume(volume, for: showID)
        }
        await phone.soundsSettled()
    }

    /// What the Apple TV app does at launch, back on screen, and when iCloud says something changed.
    private func refresh(_ television: AppModel) async {
        television.syncShows()
        await television.soundsSettled()
    }

    private func tvCopies() -> [String] {
        let found = (try? FileManager.default.contentsOfDirectory(atPath: library("tv").directory.path)) ?? []
        return found.filter { !$0.hasSuffix(".json") }
    }

    func testASoundGivenOnTheIPhonePlaysOnTheAppleTVAtItsVolume() async throws {
        let phone = phone()
        let file = try audio()
        await give(file, to: "aurora", on: phone, volume: 0.35)

        let (television, output) = television()
        await television.soundsSettled()
        let arrived = try XCTUnwrap(television.sound(for: "aurora"), "it is there after launch")
        XCTAssertEqual(arrived.name, "Rain on the roof.wav")
        XCTAssertEqual(try Data(contentsOf: library("tv").url(for: arrived)), try Data(contentsOf: file))

        await television.start(aurora)
        XCTAssertEqual(output.calls, [.play(file: arrived.file, volume: 0.35)])

        // The volume is changed on the iPhone, and the TV follows while it plays.
        clock.pass(30)
        phone.setSoundVolume(0.8, for: "aurora")
        await phone.soundsSettled()
        await refresh(television)
        XCTAssertEqual(output.calls.last, .volume(0.8))
        television.stopAll()
        XCTAssertEqual(output.calls.last, .stop)
    }

    func testASoundOfAShowMadeOnTheIPhoneArrivesWithItsShow() async throws {
        let phone = phone()
        let own = phone.save(CustomShow(id: CustomShow.idPrefix + "movie", name: "Movie night", steps: CustomShow.starterSteps))
        await give(try audio("Projector.wav"), to: own.id, on: phone)

        let (television, output) = television()
        await television.soundsSettled()
        XCTAssertEqual(television.customShows.map(\.name), ["Movie night"])
        let arrived = try XCTUnwrap(television.sound(for: own.id))
        await television.start(try XCTUnwrap(television.show(id: own.id)))
        XCTAssertEqual(output.played, [arrived.file])
    }

    func testTheAppleTVAddsChangesAndRemovesNothing() async throws {
        let phone = phone()
        await give(try audio(), to: "aurora", on: phone, volume: 0.5)
        let (television, _) = television()
        await television.soundsSettled()
        let arrived = try XCTUnwrap(television.sound(for: "aurora"))
        let written = store.events.list

        XCTAssertFalse(television.canHaveSound(aurora), "its screen offers no way to pick a file")
        let outcome = await television.setSound(from: try audio("Other.wav", seconds: 0.3), for: "aurora")
        XCTAssertNotEqual(outcome, .added)
        let onOcean = await television.setSound(from: try audio("Other.wav", seconds: 0.3), for: "ocean")
        XCTAssertNotEqual(onOcean, .added)
        television.setSoundVolume(0.1, for: "aurora")
        television.removeSound(for: "aurora")
        await refresh(television)

        XCTAssertEqual(television.sound(for: "aurora"), arrived)
        XCTAssertNil(television.sound(for: "ocean"))
        XCTAssertEqual(store.events.list, written, "nothing was written, saved or deleted")
        XCTAssertFalse(cloud.asked.contains { $0.hasPrefix("save ocean") || $0.hasPrefix("delete") })
        XCTAssertEqual(cloud.count("save"), 1, "the one save was the iPhone's")
        XCTAssertFalse(television.fetchesCommunitySounds, "and it fetches nothing from the website")
    }

    func testASoundRemovedOnTheIPhoneGoesFromTheAppleTV() async throws {
        let phone = phone()
        await give(try audio(), to: "aurora", on: phone)
        let (television, output) = television()
        await television.soundsSettled()
        await television.start(aurora)
        XCTAssertEqual(output.played.count, 1)

        clock.pass(30)
        phone.removeSound(for: "aurora")
        await phone.soundsSettled()
        let written = store.events.list
        await refresh(television)
        XCTAssertNil(television.sound(for: "aurora"))
        XCTAssertEqual(output.calls.last, .play(file: "aurora.mp3", volume: 1), "it has the sound that came with the app again")
        XCTAssertTrue(television.isPlaying, "and the show plays on")
        XCTAssertEqual(tvCopies(), [])
        XCTAssertEqual(store.events.list, written)
    }

    // MARK: - The sounds that come with the app (section 5)

    func testTheSoundsThatComeWithTheAppPlayOnTheAppleTVToo() async {
        let (television, output) = television()
        await television.start(aurora)
        XCTAssertEqual(output.calls, [.play(file: "aurora.mp3", volume: 1)])
        television.setPlaysSounds(false)
        XCTAssertEqual(output.calls.last, .stop, "the switch in its settings silences every show")
        XCTAssertTrue(television.isPlaying)
        television.setPlaysSounds(true)
        XCTAssertEqual(output.played.count, 2)
        television.stopAll()
    }

    func testWhatWasSwitchedOffOnTheIPhoneIsSilentHereAndCannotBeSwitchedHere() async throws {
        let phone = phone()
        phone.setSoundOn(false, for: "aurora")
        await phone.soundsSettled()
        let (television, output) = television()
        await television.soundsSettled()
        XCTAssertTrue(television.soundSetting(for: "aurora").isOff)
        await television.start(aurora)
        XCTAssertEqual(output.calls, [])

        let written = store.events.list
        television.setSoundOn(true, for: "aurora")
        television.setSoundVolume(0.2, for: "ocean")
        await refresh(television)
        XCTAssertTrue(television.soundSetting(for: "aurora").isOff)
        XCTAssertEqual(television.soundSetting(for: "ocean").volume, 1)
        XCTAssertEqual(store.events.list, written)

        clock.pass(30)
        phone.setSoundOn(true, for: "aurora")
        await phone.soundsSettled()
        await refresh(television)
        XCTAssertEqual(output.played, ["aurora.mp3"])
        television.stopAll()
    }

    // MARK: - tvOS may empty the folder

    func testFetchedSoundsAreKeptAmongTheCaches() {
        XCTAssertTrue(SoundLibrary.standardDirectory.path.contains("/Caches/"), SoundLibrary.standardDirectory.path)
        XCTAssertEqual(SoundLibrary.standardDirectory.lastPathComponent, "Sounds")
    }

    func testAFolderEmptiedWhileTheAppWasClosedIsFilledAgainAtLaunch() async throws {
        let phone = phone()
        await give(try audio(), to: "aurora", on: phone, volume: 0.6)
        let storage = storage()
        do {
            let (television, _) = television(storage)
            await television.soundsSettled()
            XCTAssertNotNil(television.sound(for: "aurora"))
        }
        // tvOS needed the room: everything the app kept there is gone, with what it remembered.
        try FileManager.default.removeItem(at: library("tv").directory)
        let fetches = cloud.count("file")

        let (television, output) = television(storage)
        XCTAssertNil(television.sound(for: "aurora"))
        await television.soundsSettled()
        let again = try XCTUnwrap(television.sound(for: "aurora"))
        XCTAssertEqual(again.volume, 0.6)
        XCTAssertEqual(cloud.count("file"), fetches + 1)
        await television.start(aurora)
        XCTAssertEqual(output.played, [again.file])
        XCTAssertEqual(store.writes(of: SoundSync.key), 1, "only the iPhone ever wrote")
    }

    func testAFileThatIsGoneIsFetchedAgainAtTheNextMerge() async throws {
        let phone = phone()
        await give(try audio(), to: "aurora", on: phone)
        let (television, _) = television()
        await television.soundsSettled()
        let first = try XCTUnwrap(television.sound(for: "aurora"))
        // Only the audio went; what the app wrote down about it is still there.
        try FileManager.default.removeItem(at: library("tv").url(for: first))
        XCTAssertTrue(television.soundIsMissing(for: "aurora"))

        await refresh(television)
        let again = try XCTUnwrap(television.sound(for: "aurora"))
        XCTAssertFalse(television.soundIsMissing(for: "aurora"))
        XCTAssertEqual(tvCopies(), [again.file])
    }

    func testAShowWhoseSoundIsGoneStartsAtOnceAndTheSoundJoins() async throws {
        let phone = phone()
        await give(try audio(), to: "aurora", on: phone, volume: 0.4)
        let (television, output) = television()
        await television.soundsSettled()
        let first = try XCTUnwrap(television.sound(for: "aurora"))
        try FileManager.default.removeItem(at: library("tv").url(for: first))
        let fetches = cloud.count("file")
        // iCloud takes its time.
        let network = Gate()
        cloud.gate = network

        // No merge in between: the show is started with the remote.
        await television.start(aurora)
        XCTAssertTrue(television.isPlaying, "the show does not wait for its sound")
        XCTAssertEqual(output.played, [], "it plays silently")

        await network.open()
        await television.soundsSettled()
        let again = try XCTUnwrap(television.sound(for: "aurora"))
        XCTAssertEqual(cloud.count("file"), fetches + 1)
        XCTAssertEqual(output.calls, [.play(file: again.file, volume: 0.4)], "the sound joins when it is there")
    }

    func testWithoutANetworkTheShowPlaysSilentlyAndTheSoundComesLater() async throws {
        let phone = phone()
        await give(try audio(), to: "aurora", on: phone)
        cloud.failure = .unavailable
        let (television, output) = television()
        await television.soundsSettled()
        XCTAssertNil(television.sound(for: "aurora"))
        XCTAssertEqual(television.awaitedSound(for: "aurora"), "Rain on the roof.wav", "its screen says that a sound is on its way")
        await television.start(aurora)
        XCTAssertTrue(television.isPlaying)
        XCTAssertEqual(output.played, [])

        cloud.failure = nil
        await refresh(television)
        XCTAssertNil(television.awaitedSound(for: "aurora"))
        XCTAssertEqual(output.played.count, 1)
    }

    // MARK: - Off screen

    func testAShowWithASoundPlaysOnWhileAnotherAppIsOnTheScreen() async throws {
        let phone = phone()
        await give(try audio(), to: "aurora", on: phone)
        let (television, output) = television()
        await television.soundsSettled()
        await television.start(aurora)
        XCTAssertEqual(output.played.count, 1)

        // tvOS lets an app whose sound is heard run on.
        let calls = output.calls
        television.setForeground(false)
        XCTAssertEqual(output.calls, calls, "the sound is heard on")
        XCTAssertEqual(television.sessions.map(\.isPaused), [false], "and the show plays on")
        television.setForeground(true)
        XCTAssertEqual(output.calls, calls)
        television.stopAll()
    }

    func testAShowThatIsNotHeardWaitsWhileTheAppIsOffScreen() async throws {
        let (television, output) = television()
        television.setSilencedHere(true, for: "aurora")
        await television.start(aurora)
        XCTAssertEqual(output.calls, [])
        // Demo mode has no bridge that could carry the show on.
        television.setForeground(false)
        XCTAssertEqual(television.sessions.map(\.isPaused), [true])
        television.setForeground(true)
        XCTAssertEqual(television.sessions.map(\.isPaused), [false])
        television.stopAll()
    }

    // MARK: - One show without its sound

    func testTheSoundOfOneShowIsSwitchedOffOnThisAppleTVAlone() async throws {
        let phone = phone()
        await give(try audio(), to: "aurora", on: phone)
        let storage = storage()
        let (television, output) = television(storage)
        await television.soundsSettled()
        let written = store.events.list
        await television.start(aurora)
        XCTAssertEqual(output.played.count, 1)

        television.setSilencedHere(true, for: "aurora")
        XCTAssertEqual(output.calls.last, .stop, "at once, and the show plays on")
        XCTAssertTrue(television.isPlaying(showID: "aurora"))
        XCTAssertNotNil(television.sound(for: "aurora"), "the sound itself stays")
        await refresh(television)
        XCTAssertEqual(store.events.list, written, "no other device hears of it")
        XCTAssertEqual(output.played.count, 1)
        XCTAssertEqual(storage.silencedShows, ["aurora"], "and it is remembered")

        television.setSilencedHere(false, for: "aurora")
        XCTAssertEqual(output.played.count, 2)
        XCTAssertEqual(storage.silencedShows, [])
        television.stopAll()
    }

    func testTheSwitchIsTheOneTheShowsHave() async throws {
        let phone = phone()
        await give(try audio(), to: "aurora", on: phone)
        let storage = storage()
        storage.showsInCloud = false
        let (television, _) = television(storage)
        await television.soundsSettled()
        XCTAssertNil(television.sound(for: "aurora"))
        XCTAssertTrue(cloud.asked.allSatisfy { $0.hasPrefix("save") }, "nothing was asked for the TV")
    }
}
