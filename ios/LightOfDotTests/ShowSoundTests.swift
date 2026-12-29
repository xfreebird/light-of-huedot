import XCTest
@testable import LightOfDot

/// A sound for a show (spec/show-sound.md): where the file is kept, which sound plays, and what the
/// player and through it the system are told.
@MainActor
final class ShowSoundTests: XCTestCase {
    /// Stands in for the player: it notes what it is told, and can be made to behave as the system would.
    private final class FakeOutput: ShowSoundOutput {
        enum Call: Equatable {
            case play(file: String, volume: Double, title: String, place: String)
            case pause, resume, stop
            case volume(Double)
            case describe(title: String, place: String)
        }

        var calls: [Call] = []
        var playable = true
        var onEvent: ((ShowSoundEvent) -> Void)?
        private var hasCue = false
        private var isPaused = false
        private var volume = 1.0
        /// A phone call, or another app that plays.
        var isHeldBySystem = false {
            didSet { onEvent?(.soundingChanged) }
        }

        var isSounding: Bool { hasCue && !isPaused && volume > 0 && !isHeldBySystem }

        /// The files that were played, in order.
        var played: [String] {
            calls.compactMap { call in
                if case .play(let file, _, _, _) = call { return file }
                return nil
            }
        }

        func canPlay(_ url: URL) async -> Bool { playable }

        func play(_ url: URL, volume: Double, title: String, place: String) {
            calls.append(.play(file: url.lastPathComponent, volume: volume, title: title, place: place))
            hasCue = true
            isPaused = false
            self.volume = volume
        }

        func pause() {
            calls.append(.pause)
            isPaused = true
        }

        func resume() {
            calls.append(.resume)
            isPaused = false
            isHeldBySystem = false
        }

        func setVolume(_ volume: Double) {
            calls.append(.volume(volume))
            self.volume = volume
        }

        func describe(title: String, place: String) {
            calls.append(.describe(title: title, place: place))
        }

        func stop() {
            calls.append(.stop)
            hasCue = false
        }
    }

    private final class FakeMicrophone: SoundInput, @unchecked Sendable {
        func requestAccess() async -> Bool { true }
        func start() {}
        func stop() {}
        func reading() -> SoundReading { .silent }
    }

    private var folder: URL!

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("sound-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: folder)
    }

    private var library: SoundLibrary { SoundLibrary(directory: folder.appendingPathComponent("Sounds", isDirectory: true)) }

    /// Not every system keeps an app in a container of its own; where it does not, this is in a folder
    /// all apps share.
    func testTheSoundsAreKeptInAFolderWithTheAppsNameOnIt() {
        let parts = SoundLibrary.standardDirectory.pathComponents
        XCTAssertEqual(parts.last, "Sounds")
        XCTAssertEqual(parts.dropLast().last, Bundle.main.bundleIdentifier ?? "lightofhuedot")
    }

    /// An audio file as a person would pick it: outside the app's own storage.
    private func audioFile(_ name: String = "Rain on the roof.wav") throws -> URL {
        let file = folder.appendingPathComponent(name)
        try SoundLibrary.testTone(seconds: 0.2).write(to: file)
        return file
    }

    private func demoModel(storage: Storage? = nil) -> (AppModel, FakeOutput) {
        let storage = storage ?? Storage(defaults: UserDefaults(suiteName: "sound-\(UUID().uuidString)")!)
        let model = AppModel(storage: storage, sounds: library)
        let output = FakeOutput()
        model.soundOutput = output
        model.microphone = FakeMicrophone()
        model.enterDemo()
        return (model, output)
    }

    private func show(_ id: String) -> ShowConfig {
        ShowCatalog.show(id: id)!
    }

    private func candidate(_ place: String, _ show: String, at seconds: TimeInterval, sound: SoundDirector.Sound?, paused: Bool = false) -> SoundDirector.Candidate {
        SoundDirector.Candidate(
            placeID: "id-" + place, place: place, showID: show, showName: show.capitalized,
            startedAt: Date(timeIntervalSince1970: seconds), isPaused: paused, sound: sound
        )
    }

    private func sound(_ file: String, volume: Double = 1) -> ShowSound {
        ShowSound(name: file, file: file, volume: volume)
    }

    private func heard(_ file: String, volume: Double = 1) -> SoundDirector.Sound {
        SoundDirector.Sound(url: folder.appendingPathComponent(file), volume: volume)
    }

    // MARK: - Where the file is kept

    func testTheFileIsCopiedSoTheOriginalCanGo() throws {
        let file = try audioFile()
        let kept = try library.adopt(file, for: "aurora")
        XCTAssertEqual(kept.name, "Rain on the roof.wav", "the name the file had, for showing")
        XCTAssertEqual(kept.volume, 1)
        XCTAssertTrue(kept.file.hasPrefix("aurora."), "kept under the show's id")
        XCTAssertTrue(kept.file.hasSuffix(".wav"))
        XCTAssertTrue(library.holds(kept))

        try FileManager.default.removeItem(at: file)
        XCTAssertTrue(library.holds(kept))
        XCTAssertEqual(try Data(contentsOf: library.url(for: kept)), SoundLibrary.testTone(seconds: 0.2))

        library.discard(kept)
        XCTAssertFalse(library.holds(kept), "removing the sound deletes the copy")
    }

    func testAFileLargerThanAHundredMegabytesIsRefusedAndNothingIsKept() throws {
        let file = folder.appendingPathComponent("long.wav")
        FileManager.default.createFile(atPath: file.path, contents: nil)
        let handle = try FileHandle(forWritingTo: file)
        try handle.truncate(atOffset: UInt64(ShowSound.maxBytes) + 1)
        try handle.close()
        XCTAssertThrowsError(try library.adopt(file, for: "aurora")) { error in
            XCTAssertEqual(error as? SoundLibrary.Refusal, .tooLarge)
        }
        XCTAssertEqual((try? FileManager.default.contentsOfDirectory(atPath: library.directory.path)) ?? [], [])

        let handleAgain = try FileHandle(forWritingTo: file)
        try handleAgain.truncate(atOffset: UInt64(ShowSound.maxBytes))
        try handleAgain.close()
        XCTAssertNoThrow(try library.adopt(file, for: "aurora"), "exactly 100 MB is taken")
    }

    func testAFileThatIsNotThereOrEmptyIsRefused() throws {
        XCTAssertThrowsError(try library.adopt(folder.appendingPathComponent("gone.mp3"), for: "aurora")) { error in
            XCTAssertEqual(error as? SoundLibrary.Refusal, .unreadable)
        }
        let empty = folder.appendingPathComponent("empty.mp3")
        FileManager.default.createFile(atPath: empty.path, contents: nil)
        XCTAssertThrowsError(try library.adopt(empty, for: "aurora"))
    }

    func testWhatShowsKeepAboutTheirSoundsComesBackAsItWent() throws {
        XCTAssertEqual(library.load(), [:])
        let kept = ["aurora": sound("aurora.1a2b3c4d.wav", volume: 0.4), "custom-1": sound("custom-1.0f0f0f0f.m4a")]
        library.save(kept)
        XCTAssertEqual(library.load(), kept)
        library.save([:])
        XCTAssertEqual(library.load(), [:])
    }

    func testWhatIsReadIsBroughtIntoRangeAndAPathIsNotAName() throws {
        let raw = #"{"a":{"name":"A","file":"a.wav","volume":7},"b":{"name":"B","file":"../b.wav","volume":1},"c":{"name":"C","file":".hidden","volume":1}}"#
        try FileManager.default.createDirectory(at: library.directory, withIntermediateDirectories: true)
        try Data(raw.utf8).write(to: library.directory.appendingPathComponent("sounds.json"))
        let read = library.load()
        XCTAssertEqual(Array(read.keys), ["a"])
        XCTAssertEqual(read["a"]?.volume, 1)
        XCTAssertFalse(library.holds(sound("../b.wav")))
        XCTAssertEqual(sound("x.wav", volume: -3).clamped.volume, 0)
        XCTAssertEqual(sound("x.wav", volume: .nan).clamped.volume, 1)
    }

    func testACopysNameIsMadeOfTheShowsIdAndTheFilesKind() {
        XCTAssertEqual(SoundLibrary.fileName(showID: "custom-1A2B", extension: "MP3", token: "ABCDEF0123456789"), "custom-1A2B.abcdef01.mp3")
        XCTAssertEqual(SoundLibrary.fileName(showID: "../../etc", extension: "w/a v", token: "t"), "etc.t.wav")
        XCTAssertEqual(SoundLibrary.fileName(showID: "", extension: "", token: "t"), "show.t")
        XCTAssertTrue(SoundLibrary.isPlainName("aurora.1a2b3c4d.wav"))
        XCTAssertFalse(SoundLibrary.isPlainName("a/b.wav"))
        XCTAssertFalse(SoundLibrary.isPlainName(""))
    }

    func testCopiesNoShowKeepsAreCleared() throws {
        let kept = try library.adopt(try audioFile(), for: "aurora")
        let stray = try library.adopt(try audioFile("other.wav"), for: "ocean")
        library.save(["aurora": kept])
        library.discardAll(except: ["aurora": kept])
        XCTAssertTrue(library.holds(kept))
        XCTAssertFalse(library.holds(stray))
        XCTAssertEqual(library.load(), ["aurora": kept])
    }

    // MARK: - No backup takes the sounds along

    /// Notes which folders the app asked to have left out of backups.
    private final class BackupNotes: @unchecked Sendable {
        private let lock = NSLock()
        private var folders: [URL] = []

        func note(_ folder: URL) {
            lock.withLock { folders.append(folder) }
        }

        var asked: [String] {
            lock.withLock { folders.map(\.standardizedFileURL.path) }
        }
    }

    /// What the app asks for, whatever the disk of this machine makes of it.
    func testTheAppAsksForItsSoundsFolderToBeLeftOutOfBackups() throws {
        let notes = BackupNotes()
        let directory = folder.appendingPathComponent("Sounds", isDirectory: true)
        let library = SoundLibrary(directory: directory, leavingOutOfBackups: { folder in
            XCTAssertTrue(FileManager.default.fileExists(atPath: folder.path), "asked once the folder is there")
            notes.note(folder)
        })
        XCTAssertEqual(library.load(), [:])
        XCTAssertEqual(notes.asked, [], "reading asks for nothing")

        let kept = try library.adopt(try audioFile(), for: "aurora")
        XCTAssertEqual(notes.asked, [directory.standardizedFileURL.path], "before the first file is in it")
        // And again whenever something is written there, should the mark have been lost in between.
        library.save(["aurora": kept])
        library.saveSyncState(Data("{}".utf8))
        library.saveOffers(["aurora": try XCTUnwrap(CommunitySound(file: "a.mp3", size: "1", sum: String(repeating: "0", count: 64)))])
        XCTAssertEqual(notes.asked.count, 4)
        XCTAssertEqual(Set(notes.asked), [directory.standardizedFileURL.path], "always this folder, and no other")
    }

    #if canImport(Darwin)
    /// Whether the disk a folder is on keeps the mark when it is asked to: it is set on a folder made
    /// for the question and read back.
    private func diskKeepsTheBackupMark(beside directory: URL) throws -> Bool {
        let probe = directory.deletingLastPathComponent().appendingPathComponent("probe-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: probe, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: probe) }
        var marked = probe
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        guard (try? marked.setResourceValues(values)) != nil else { return false }
        let fresh = URL(fileURLWithPath: probe.path, isDirectory: true)
        return (try? fresh.resourceValues(forKeys: [.isExcludedFromBackupKey]))?.isExcludedFromBackup == true
    }

    /// What the system then says about the folder, with the app's own way of asking. Not every disk keeps
    /// the mark (that of a build machine may not); there this is skipped, and the test above stands.
    func testTheFolderIsLeftOutOfBackups() throws {
        _ = try library.adopt(try audioFile(), for: "aurora")
        try XCTSkipUnless(
            try diskKeepsTheBackupMark(beside: library.directory),
            "the disk under \(library.directory.deletingLastPathComponent().path) does not keep the mark that leaves a folder out of backups"
        )
        // Through a URL of its own: a URL remembers what it was told before.
        let fresh = URL(fileURLWithPath: library.directory.path, isDirectory: true)
        let values = try fresh.resourceValues(forKeys: [.isExcludedFromBackupKey])
        XCTAssertEqual(values.isExcludedFromBackup, true, "no backup takes the sounds along")
    }
    #endif

    // MARK: - Which sound plays

    func testOneSoundAtATimeThatOfTheShowStartedLastAmongThoseThatHaveOne() {
        var director = SoundDirector()
        XCTAssertEqual(director.follow([]), [])
        XCTAssertEqual(director.follow([candidate("Living", "aurora", at: 1, sound: nil)]), [], "no sound, nothing to play")

        let rain = heard("aurora.rain.wav", volume: 0.8), waves = heard("ocean.waves.m4a")
        var steps = director.follow([candidate("Living", "aurora", at: 1, sound: rain)])
        guard case .play(let first)? = steps.first, steps.count == 1 else { return XCTFail("\(steps)") }
        XCTAssertEqual(first.file, "aurora.rain.wav")
        XCTAssertEqual(first.title, "Aurora")
        XCTAssertEqual(first.place, "Living")
        XCTAssertEqual(first.volume, 0.8)

        // A second place starts a show with a sound: that one plays now.
        steps = director.follow([candidate("Living", "aurora", at: 1, sound: rain), candidate("Kitchen", "ocean", at: 2, sound: waves)])
        guard case .play(let second)? = steps.first, steps.count == 1 else { return XCTFail("\(steps)") }
        XCTAssertEqual(second.file, "ocean.waves.m4a")
        XCTAssertEqual(director.cue?.showID, "ocean")

        // A third place starts a show without one: the sound stays where it was.
        let three = [
            candidate("Living", "aurora", at: 1, sound: rain), candidate("Kitchen", "ocean", at: 2, sound: waves),
            candidate("Bedroom", "zen", at: 3, sound: nil),
        ]
        XCTAssertEqual(director.follow(three), [])
        XCTAssertEqual(director.follow(three), [], "nothing changed, nothing to do")
    }

    func testWhenThatShowStopsTheSoundOfTheOneBeforeItComesBackFromItsBeginning() {
        var director = SoundDirector()
        let rain = heard("aurora.rain.wav"), waves = heard("ocean.waves.m4a")
        let living = candidate("Living", "aurora", at: 1, sound: rain), kitchen = candidate("Kitchen", "ocean", at: 2, sound: waves)
        _ = director.follow([living])
        _ = director.follow([living, kitchen])

        let steps = director.follow([living])
        guard case .play(let back)? = steps.first, steps.count == 1 else { return XCTFail("\(steps)") }
        XCTAssertEqual(back.file, "aurora.rain.wav", "played anew, which is from its beginning")
        XCTAssertEqual(director.follow([]), [.stop], "the sound stops with the show")
        XCTAssertNil(director.cue)
        XCTAssertEqual(director.follow([]), [])
    }

    func testTheSameShowStartedAgainStartsItsSoundAgain() {
        var director = SoundDirector()
        let rain = heard("aurora.rain.wav")
        _ = director.follow([candidate("Living", "aurora", at: 1, sound: rain)])
        let steps = director.follow([candidate("Living", "aurora", at: 9, sound: rain)])
        guard case .play? = steps.first else { return XCTFail("\(steps)") }
    }

    func testAnotherFileForTheShowThatPlaysIsPlayedAtOnce() {
        var director = SoundDirector()
        _ = director.follow([candidate("Living", "aurora", at: 1, sound: heard("aurora.one.wav"))])
        let steps = director.follow([candidate("Living", "aurora", at: 1, sound: heard("aurora.two.wav"))])
        guard case .play(let cue)? = steps.first else { return XCTFail("\(steps)") }
        XCTAssertEqual(cue.file, "aurora.two.wav")
    }

    func testPausingTheShowPausesTheSoundAndCarryingOnCarriesItOn() {
        var director = SoundDirector()
        let rain = heard("aurora.rain.wav")
        _ = director.follow([candidate("Living", "aurora", at: 1, sound: rain)])
        XCTAssertEqual(director.follow([candidate("Living", "aurora", at: 1, sound: rain, paused: true)]), [.pause])
        XCTAssertEqual(director.follow([candidate("Living", "aurora", at: 1, sound: rain, paused: true)]), [])
        XCTAssertEqual(director.follow([candidate("Living", "aurora", at: 1, sound: rain)]), [.resume], "from where it was: it is not played anew")
    }

    func testAShowThatStartsPausedHasItsSoundReadyAndWaiting() {
        var director = SoundDirector()
        let steps = director.follow([candidate("Living", "aurora", at: 1, sound: heard("aurora.rain.wav"), paused: true)])
        XCTAssertEqual(steps.count, 2)
        XCTAssertEqual(steps.last, .pause)
    }

    func testVolumeAndNamesGoToThePlayerWithoutStartingTheSoundAgain() {
        var director = SoundDirector()
        _ = director.follow([candidate("Living", "aurora", at: 1, sound: heard("aurora.rain.wav"))])
        XCTAssertEqual(director.follow([candidate("Living", "aurora", at: 1, sound: heard("aurora.rain.wav", volume: 0.3))]), [.volume(0.3)])
        var renamed = candidate("Living", "aurora", at: 1, sound: heard("aurora.rain.wav", volume: 0.3))
        renamed.showName = "Northern lights"
        renamed.place = "Lounge"
        XCTAssertEqual(director.follow([renamed]), [.describe(title: "Northern lights", place: "Lounge")])
    }

    // MARK: - In the app

    func testAShowIsGivenASoundAndPlaysWithIt() async throws {
        let (model, output) = demoModel()
        XCTAssertNil(model.sound(for: "aurora"))
        let outcome = await model.setSound(from: try audioFile(), for: "aurora")
        XCTAssertEqual(outcome, .added)
        let kept = try XCTUnwrap(model.sound(for: "aurora"))
        XCTAssertEqual(kept.name, "Rain on the roof.wav")
        XCTAssertEqual(library.load(), ["aurora": kept], "kept beside the copy, not with the settings a backup takes")
        XCTAssertEqual(output.calls, [], "nothing plays until the show does")

        await model.start(show("aurora"))
        XCTAssertEqual(output.calls, [.play(file: kept.file, volume: 1, title: "Aurora", place: "Demo room")], "in demo mode as with a bridge")
        XCTAssertEqual(model.soundingShowID, "aurora")
        model.stopAll()
        XCTAssertEqual(output.calls.last, .stop, "the sound stops with the show")
        XCTAssertNil(model.soundingShowID)
    }

    func testTheSoundIsThatOfTheShowStartedLastAndTheEarlierOneComesBack() async throws {
        let (model, output) = demoModel()
        _ = await model.setSound(from: try audioFile("rain.wav"), for: "aurora")
        _ = await model.setSound(from: try audioFile("waves.wav"), for: "ocean")
        model.setSoundOn(false, for: "zen")
        let rain = try XCTUnwrap(model.sound(for: "aurora")).file, waves = try XCTUnwrap(model.sound(for: "ocean")).file

        await model.start(show("aurora"))
        await model.start(show("ocean"), in: DemoPlace.kitchen.groupID)
        await model.start(show("zen"), in: DemoPlace.bedroom.groupID)
        XCTAssertEqual(output.played, [rain, waves], "a show without a sound leaves the sound where it was")

        model.stop(placeID: DemoPlace.kitchen.groupID)
        XCTAssertEqual(output.played, [rain, waves, rain], "the one started before it comes back, from its beginning")
        model.stop(placeID: DemoPlace.room.groupID)
        XCTAssertEqual(output.calls.last, .stop)
        XCTAssertTrue(model.isPlaying, "the show without a sound plays on")
        model.stopAll()
    }

    func testChangingTheVolumeActsAtOnceAndIsKept() async throws {
        let (model, output) = demoModel()
        _ = await model.setSound(from: try audioFile(), for: "aurora")
        await model.start(show("aurora"))
        model.setSoundVolume(0.35, for: "aurora")
        XCTAssertEqual(output.calls.last, .volume(0.35))
        model.setSoundVolume(7, for: "aurora")
        XCTAssertEqual(model.sound(for: "aurora")?.volume, 1)
        XCTAssertEqual(library.load()["aurora"]?.volume, 1)
        let calls = output.calls.count
        model.setTuning(ShowTuning(speed: 2, brightness: 0.5), for: "aurora")
        XCTAssertEqual(output.calls.count, calls, "a show's own speed does not change its sound")
        model.stopAll()
    }

    func testAnotherFileKeepsTheVolumeAndTheFirstCopyIsDeleted() async throws {
        let (model, output) = demoModel()
        _ = await model.setSound(from: try audioFile("rain.wav"), for: "aurora")
        let first = try XCTUnwrap(model.sound(for: "aurora"))
        model.setSoundVolume(0.5, for: "aurora")
        await model.start(show("aurora"))

        _ = await model.setSound(from: try audioFile("wind.wav"), for: "aurora")
        let second = try XCTUnwrap(model.sound(for: "aurora"))
        XCTAssertEqual(second.name, "wind.wav")
        XCTAssertEqual(second.volume, 0.5)
        XCTAssertNotEqual(second.file, first.file)
        XCTAssertFalse(library.holds(first))
        XCTAssertEqual(output.played, [first.file, second.file], "the show that plays gets its new sound at once")
        model.stopAll()
    }

    func testRemovingTheSoundStopsItAndDeletesTheCopy() async throws {
        // A show of the person's own; a built-in one goes back to the sound it came with (BuiltInSoundTests).
        let (model, output) = demoModel()
        let own = model.save(CustomShow(id: CustomShow.idPrefix + "evening", name: "Evening", steps: CustomShow.starterSteps))
        _ = await model.setSound(from: try audioFile(), for: own.id)
        let kept = try XCTUnwrap(model.sound(for: own.id))
        await model.start(try XCTUnwrap(model.show(id: own.id)))
        model.removeSound(for: own.id)
        XCTAssertEqual(output.calls.last, .stop)
        XCTAssertNil(model.sound(for: own.id))
        XCTAssertFalse(library.holds(kept))
        XCTAssertEqual(library.load(), [:])
        XCTAssertTrue(model.isPlaying(showID: own.id), "the show plays on")
        model.stopAll()
    }

    func testDeletingAShowDeletesItsSound() async throws {
        let (model, _) = demoModel()
        let own = model.save(CustomShow(id: CustomShow.idPrefix + "evening", name: "Evening", steps: CustomShow.starterSteps))
        _ = await model.setSound(from: try audioFile(), for: own.id)
        let kept = try XCTUnwrap(model.sound(for: own.id))
        model.deleteCustomShow(id: own.id)
        XCTAssertNil(model.sounds[own.id])
        XCTAssertFalse(library.holds(kept))
    }

    func testAFileThatCannotBePlayedOrIsTooLargeIsRefusedAndNothingChanges() async throws {
        let (model, output) = demoModel()
        output.playable = false
        let refused = await model.setSound(from: try audioFile("notes.txt"), for: "aurora")
        XCTAssertEqual(refused, .unplayable)
        XCTAssertNil(model.sound(for: "aurora"))
        XCTAssertEqual((try? FileManager.default.contentsOfDirectory(atPath: library.directory.path))?.filter { $0 != "sounds.json" } ?? [], [], "no copy is left behind")

        output.playable = true
        _ = await model.setSound(from: try audioFile("rain.wav"), for: "aurora")
        let kept = try XCTUnwrap(model.sound(for: "aurora"))
        let large = folder.appendingPathComponent("large.wav")
        FileManager.default.createFile(atPath: large.path, contents: nil)
        let handle = try FileHandle(forWritingTo: large)
        try handle.truncate(atOffset: UInt64(ShowSound.maxBytes) + 1)
        try handle.close()
        let tooLarge = await model.setSound(from: large, for: "aurora")
        XCTAssertEqual(tooLarge, .tooLarge)
        XCTAssertEqual(model.sound(for: "aurora"), kept, "the sound it had stays")
        XCTAssertTrue(library.holds(kept))
    }

    func testTheShowThatListensNeverHasASound() async throws {
        let (model, output) = demoModel()
        let listens = try XCTUnwrap(ShowCatalog.all.first { $0.pattern == .sound })
        XCTAssertFalse(model.canHaveSound(listens))
        XCTAssertTrue(model.canHaveSound(show("aurora")))
        let outcome = await model.setSound(from: try audioFile(), for: listens.id)
        XCTAssertEqual(outcome, .unplayable)
        XCTAssertNil(model.sound(for: listens.id))
        await model.start(listens)
        XCTAssertEqual(output.calls, [])
        model.stopAll()
    }

    func testWithoutAPlayerOrAPlaceForFilesNoShowHasASound() async throws {
        // As the Apple TV app is.
        let model = AppModel(storage: Storage(defaults: UserDefaults(suiteName: "sound-\(UUID().uuidString)")!))
        model.enterDemo()
        XCTAssertFalse(model.canHaveSound(show("aurora")))
        let outcome = await model.setSound(from: try audioFile(), for: "aurora")
        XCTAssertEqual(outcome, .unplayable)
        XCTAssertEqual(model.sounds, [:])
    }

    func testASoundWhoseCopyIsGoneLeavesTheShowPlayingSilentlyAndItsScreenSaysSo() async throws {
        let (model, output) = demoModel()
        _ = await model.setSound(from: try audioFile(), for: "aurora")
        let kept = try XCTUnwrap(model.sound(for: "aurora"))
        XCTAssertFalse(model.soundIsMissing(for: "aurora"))
        try FileManager.default.removeItem(at: library.url(for: kept))

        await model.start(show("aurora"))
        XCTAssertTrue(model.isPlaying(showID: "aurora"), "the show plays")
        XCTAssertEqual(output.calls, [], "silently")
        XCTAssertTrue(model.soundIsMissing(for: "aurora"))
        XCTAssertFalse(model.soundIsMissing(for: "ocean"), "a show without a sound misses none")
        model.stopAll()
    }

    func testASoundThatFailsWhilePlayingIsMarkedAndAnEarlierOneTakesOver() async throws {
        let (model, output) = demoModel()
        _ = await model.setSound(from: try audioFile("rain.wav"), for: "aurora")
        _ = await model.setSound(from: try audioFile("waves.wav"), for: "ocean")
        await model.start(show("aurora"))
        await model.start(show("ocean"), in: DemoPlace.kitchen.groupID)

        output.onEvent?(.failed)
        XCTAssertTrue(model.soundIsMissing(for: "ocean"))
        XCTAssertEqual(model.sessions.count, 2, "the show carries on without its sound")
        XCTAssertEqual(output.played.last, model.sound(for: "aurora")?.file)

        // Choosing the file again mends it.
        _ = await model.setSound(from: try audioFile("waves.wav"), for: "ocean")
        XCTAssertFalse(model.soundIsMissing(for: "ocean"))
        XCTAssertEqual(output.played.last, model.sound(for: "ocean")?.file)
        model.stopAll()
    }

    // MARK: - The system's controls

    func testPauseFromTheSystemsControlsHoldsTheShowAndItsSoundAndPlayCarriesOn() async throws {
        let (model, output) = demoModel()
        _ = await model.setSound(from: try audioFile(), for: "aurora")
        model.setSoundOn(false, for: "zen")
        await model.start(show("aurora"))
        await model.start(show("zen"), in: DemoPlace.kitchen.groupID)

        output.onEvent?(.pauseAsked)
        XCTAssertEqual(output.calls.last, .pause)
        XCTAssertEqual(model.sessions.map(\.isPaused), [true, false], "the other place plays on")
        XCTAssertEqual(model.playback.map(\.isPaused), [true, false], "and the Lock Screen is told")

        output.onEvent?(.playAsked)
        XCTAssertEqual(output.calls.last, .resume, "from where it was")
        XCTAssertEqual(model.sessions.map(\.isPaused), [false, false])

        output.onEvent?(.toggleAsked)
        XCTAssertEqual(model.sessions.map(\.isPaused), [true, false])
        output.onEvent?(.toggleAsked)
        XCTAssertEqual(model.sessions.map(\.isPaused), [false, false])
        model.stopAll()
    }

    func testStopFromTheSystemsControlsStopsTheShowWhoseSoundPlays() async throws {
        let (model, output) = demoModel()
        _ = await model.setSound(from: try audioFile(), for: "ocean")
        model.setSoundOn(false, for: "aurora")
        await model.start(show("aurora"))
        await model.start(show("ocean"), in: DemoPlace.kitchen.groupID)
        output.onEvent?(.stopAsked)
        XCTAssertEqual(model.sessions.map(\.show.id), ["aurora"])
        XCTAssertEqual(output.calls.last, .stop)
        output.onEvent?(.stopAsked)
        XCTAssertEqual(model.sessions.count, 1, "with no sound there is nothing the controls stop")
        model.stopAll()
    }

    func testAPausedShowCarriesOnFromItsScreenOrWhenTheAppIsOpenedAgain() async throws {
        let (model, output) = demoModel()
        _ = await model.setSound(from: try audioFile(), for: "aurora")
        await model.start(show("aurora"))
        output.onEvent?(.pauseAsked)
        // Control Centre closes over the app: the app was in front all along, and the show stays paused.
        model.setForeground(true)
        XCTAssertEqual(model.currentSession?.isPaused, true)
        model.carryOn(placeID: DemoPlace.room.groupID)
        XCTAssertEqual(model.currentSession?.isPaused, false)

        output.onEvent?(.pauseAsked)
        model.setForeground(false)
        model.setForeground(true)
        XCTAssertEqual(model.currentSession?.isPaused, false, "paused on the Lock Screen: opening the app carries on")
        XCTAssertEqual(output.calls.last, .resume)
        model.stopAll()
    }

    func testAnotherAppThatPlaysEndsTheSoundAndTheShowCarriesOn() async throws {
        let (model, output) = demoModel()
        _ = await model.setSound(from: try audioFile(), for: "aurora")
        await model.start(show("aurora"))
        output.isHeldBySystem = true
        XCTAssertEqual(model.currentSession?.isPaused, false, "in front the show carries on")
        // Play in the system's controls brings the sound back.
        output.onEvent?(.playAsked)
        XCTAssertEqual(output.calls.last, .resume)
        XCTAssertTrue(output.isSounding)
        model.stopAll()
    }

    // MARK: - With the screen locked

    func testWhileASoundPlaysEveryShowCarriesOnOffScreen() async throws {
        let (model, output) = demoModel()
        _ = await model.setSound(from: try audioFile(), for: "aurora")
        model.setSoundOn(false, for: "zen")
        await model.start(show("aurora"))
        await model.start(show("zen"), in: DemoPlace.kitchen.groupID)
        XCTAssertTrue(output.isSounding)

        model.setForeground(false)
        XCTAssertEqual(model.sessions.map(\.isPaused), [false, false], "the system keeps the app running, so the lights carry on too")
        XCTAssertEqual(model.playback.map(\.isPaused), [false, false], "and the Live Activity does not say paused")

        // The show with the sound stops: nothing keeps the app running any more.
        model.stop(placeID: DemoPlace.room.groupID)
        XCTAssertEqual(model.sessions.map(\.isPaused), [true])
        model.setForeground(true)
        XCTAssertEqual(model.sessions.map(\.isPaused), [false])
        model.stopAll()
    }

    func testAShowWithoutASoundStillPausesOffScreen() async {
        let (model, output) = demoModel()
        model.setSoundOn(false, for: "aurora")
        await model.start(show("aurora"))
        model.setForeground(false)
        XCTAssertEqual(model.sessions.map(\.isPaused), [true])
        XCTAssertEqual(output.calls, [])
        model.stopAll()
    }

    func testAPhoneCallHoldsTheShowsOffScreenUntilTheSoundIsBack() async throws {
        let (model, output) = demoModel()
        _ = await model.setSound(from: try audioFile(), for: "aurora")
        await model.start(show("aurora"))
        model.setForeground(false)
        output.isHeldBySystem = true
        XCTAssertEqual(model.sessions.map(\.isPaused), [true])
        output.isHeldBySystem = false
        XCTAssertEqual(model.sessions.map(\.isPaused), [false])
        model.stopAll()
    }

    func testPauseOnTheLockScreenHoldsEveryShowBecauseNothingKeepsTheAppRunning() async throws {
        let (model, output) = demoModel()
        _ = await model.setSound(from: try audioFile(), for: "aurora")
        model.setSoundOn(false, for: "zen")
        await model.start(show("aurora"))
        await model.start(show("zen"), in: DemoPlace.kitchen.groupID)
        model.setForeground(false)
        output.onEvent?(.pauseAsked)
        XCTAssertEqual(model.sessions.map(\.isPaused), [true, true])
        output.onEvent?(.playAsked)
        XCTAssertEqual(model.sessions.map(\.isPaused), [false, false])
        model.stopAll()
    }

    func testASoundTurnedDownToNothingKeepsNothingRunning() async throws {
        let (model, output) = demoModel()
        _ = await model.setSound(from: try audioFile(), for: "aurora")
        model.setSoundVolume(0, for: "aurora")
        await model.start(show("aurora"))
        model.setForeground(false)
        XCTAssertEqual(model.sessions.map(\.isPaused), [true], "silence never keeps the app running")
        model.setForeground(true)
        model.setSoundVolume(0.5, for: "aurora")
        XCTAssertTrue(output.isSounding)
        model.setForeground(false)
        XCTAssertEqual(model.sessions.map(\.isPaused), [false])
        model.stopAll()
    }

    func testTheShowThatListensIsHeldOffScreenEvenWhileASoundPlays() async throws {
        let (model, _) = demoModel()
        let listens = try XCTUnwrap(ShowCatalog.all.first { $0.pattern == .sound })
        _ = await model.setSound(from: try audioFile(), for: "aurora")
        await model.start(show("aurora"))
        await model.start(listens, in: DemoPlace.kitchen.groupID)
        model.setForeground(false)
        XCTAssertEqual(model.sessions.map(\.isPaused), [false, true], "it listens only while the app is on screen")
        model.stopAll()
    }

    // MARK: - The sound is not part of the show

    func testTheSoundIsNotInALinkAndNotAmongTheShowsInICloud() async throws {
        final class Cloud: CloudStore {
            var values: [String: Data] = [:]
            func data(forKey key: String) -> Data? { values[key] }
            func set(_ data: Data, forKey key: String) { values[key] = data }
        }
        let cloud = Cloud()
        let defaults = UserDefaults(suiteName: "sound-\(UUID().uuidString)")!
        // An app that has no place for sounds in iCloud: each stays on the device it was added on.
        let model = AppModel(storage: Storage(defaults: defaults), cloud: cloud, cloudAccount: { true }, sounds: library)
        let output = FakeOutput()
        model.soundOutput = output
        model.enterDemo()
        let own = model.save(CustomShow(id: CustomShow.idPrefix + "evening", name: "Evening", steps: CustomShow.starterSteps))
        _ = await model.setSound(from: try audioFile("A very private recording.wav"), for: own.id)
        model.setSoundVolume(0.25, for: own.id)
        model.syncShows()
        await model.soundsSettled()
        let kept = try XCTUnwrap(model.sound(for: own.id))

        let link = try XCTUnwrap(ShowLink.webLink(for: own))
        guard case .already = model.read(link: link) else { return XCTFail("the link no longer holds the show as it is") }
        XCTAssertFalse(ShowLink.json(for: own).contains("private"))
        XCTAssertNil(ShowLink.sound(in: link), "a link the app makes never names a sound")
        XCTAssertEqual(Array(cloud.values.keys), [ShowSync.key], "the show itself did go, and nothing else")
        for data in cloud.values.values {
            let text = String(decoding: data, as: UTF8.self)
            XCTAssertFalse(text.contains("private recording"), "the file's name went to iCloud with the show")
            XCTAssertFalse(text.contains(kept.file), "the copy's name went to iCloud")
        }
        // Nor is it among the settings that a backup of the device takes along.
        for (key, value) in defaults.dictionaryRepresentation() {
            let text = (value as? Data).map { String(decoding: $0, as: UTF8.self) } ?? "\(value)"
            XCTAssertFalse(text.contains("private recording"), key)
        }
    }

    func testAShowAddedFromALinkHasNoSound() async throws {
        let (model, _) = demoModel()
        let own = model.save(CustomShow(id: CustomShow.idPrefix + "evening", name: "Evening", steps: CustomShow.starterSteps))
        _ = await model.setSound(from: try audioFile(), for: own.id)
        var theirs = own
        theirs.name = "Evening, shared"
        let link = try XCTUnwrap(ShowLink.webLink(for: theirs))
        guard case .offer(let offered, _) = model.read(link: link) else { return XCTFail("the link was not read") }
        let added = model.add(shared: offered)
        XCTAssertNil(model.sound(for: added.id))
        XCTAssertNotNil(model.sound(for: own.id))
    }

    func testTheSoundsAreThereWhenTheAppStartsAgain() async throws {
        let (model, _) = demoModel()
        _ = await model.setSound(from: try audioFile(), for: "aurora")
        model.setSoundVolume(0.6, for: "aurora")
        let again = AppModel(storage: Storage(defaults: UserDefaults(suiteName: "sound-\(UUID().uuidString)")!), sounds: library)
        XCTAssertEqual(again.sounds, model.sounds)
        XCTAssertEqual(again.sounds["aurora"]?.volume, 0.6)
    }

    // MARK: - Trying it without a file at hand

    func testTheTestToneIsAWaveFileOfTheLengthAskedFor() {
        let tone = SoundLibrary.testTone(seconds: 1)
        XCTAssertEqual(String(decoding: tone.prefix(4), as: UTF8.self), "RIFF")
        XCTAssertEqual(String(decoding: tone.dropFirst(8).prefix(8), as: UTF8.self), "WAVEfmt ")
        XCTAssertEqual(tone.count, 44 + 22_050 * 2)
        // It begins and ends in silence, so that the loop has no click.
        XCTAssertEqual(Array(tone.dropFirst(44).prefix(2)), [0, 0])
    }

    #if os(iOS) || os(macOS) || os(visionOS) || os(Linux)
    func testThePlayerTakesTheTestToneAndRefusesWhatIsNoSound() async throws {
        let tone = try audioFile("tone.wav")
        let playable = await ShowSoundPlayer.shared.canPlay(tone)
        XCTAssertTrue(playable)
        let text = folder.appendingPathComponent("notes.wav")
        try Data("These are words, not sound.".utf8).write(to: text)
        let refused = await ShowSoundPlayer.shared.canPlay(text)
        XCTAssertFalse(refused)
    }

    func testTheStartArgumentGivesAShowTheToneAndTakesItAway() async throws {
        let (model, output) = demoModel()
        await PictureArguments(screen: .show, show: "ocean", autoplay: true, sound: PictureArguments.soundTone).apply(to: model)
        let kept = try XCTUnwrap(model.sound(for: "ocean"))
        XCTAssertEqual(kept.name, "Test tone.wav")
        XCTAssertEqual(output.played, [kept.file], "given before the show starts, so it starts with it")
        model.stopAll()

        await PictureArguments(show: "ocean", sound: PictureArguments.noSound).apply(to: model)
        XCTAssertNil(model.sound(for: "ocean"))

        await PictureArguments(show: "ocean", sound: try audioFile("picked.wav").path).apply(to: model)
        XCTAssertEqual(model.sound(for: "ocean")?.name, "picked.wav")
        await PictureArguments(show: "zen", sound: PictureArguments.soundOff).apply(to: model)
        XCTAssertTrue(model.soundSetting(for: "zen").isOff)
        await PictureArguments(show: "zen", sound: PictureArguments.soundOn).apply(to: model)
        XCTAssertFalse(model.soundSetting(for: "zen").isOff)
        XCTAssertEqual(PictureArguments(defaults: {
            let defaults = UserDefaults(suiteName: "sound-\(UUID().uuidString)")!
            defaults.set("tone", forKey: "sound")
            return defaults
        }())?.sound, "tone")
    }
    #endif

    #if os(iOS)
    func testTheAudioSessionIsSetUpForWhatTheAppDoesWithSound() {
        XCTAssertEqual(AudioSessionDesk.Setup(listens: false, plays: false), .idle)
        XCTAssertEqual(AudioSessionDesk.Setup(listens: true, plays: false), .listening)
        XCTAssertEqual(AudioSessionDesk.Setup(listens: false, plays: true), .playing)
        XCTAssertEqual(AudioSessionDesk.Setup(listens: true, plays: true), .both)
    }
    #endif
}
