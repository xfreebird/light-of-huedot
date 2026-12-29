#if canImport(AVFoundation)
import AVFoundation
#endif
import XCTest
@testable import LightOfDot

/// The sounds that come with the app, and silence (spec/show-sound.md, section 5). What iCloud makes of
/// them is in `SoundSyncTests`, and what the Hue Bridge does about a show that is not heard in `CarryOnTests`.
@MainActor
final class BuiltInSoundTests: XCTestCase {
    private var folder: URL!
    private var suite = ""

    override func setUp() async throws {
        suite = "built-in-sound-\(UUID().uuidString)"
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(suite, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        UserDefaults.standard.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: folder)
    }

    private var library: SoundLibrary { SoundLibrary(directory: folder.appendingPathComponent("Sounds", isDirectory: true)) }

    /// The app in demo mode. Two of them made in one test are two runs of the app on one device.
    private func app() -> (AppModel, FakeSoundOutput) {
        let model = AppModel(storage: Storage(defaults: UserDefaults(suiteName: suite)!), sounds: library)
        let output = FakeSoundOutput()
        model.soundOutput = output
        model.enterDemo()
        return (model, output)
    }

    private func show(_ id: String) -> ShowConfig {
        ShowCatalog.show(id: id)!
    }

    private func audioFile(_ name: String = "Rain on the roof.wav") throws -> URL {
        let file = folder.appendingPathComponent(name)
        try SoundLibrary.testTone(seconds: 0.2).write(to: file)
        return file
    }

    // MARK: - The files in the app

    private struct Listed: Decodable {
        struct Sound: Decodable {
            var id: String
            var file: String
            var seconds: Double
            var size: Int
            var sha256: String
        }

        var sounds: [Sound]
    }

    /// The folder of the sounds in the built app. The Linux app has it beside the program once it is
    /// installed; here the repository's own is used.
    private func soundsFolder() throws -> URL {
        #if os(Linux)
        SpecFile.repository.appendingPathComponent("sounds/builtin", isDirectory: true)
        #else
        try XCTUnwrap(Bundle.main.resourceURL).appendingPathComponent(BuiltInSounds.folder)
        #endif
    }

    /// `sounds/builtin/sounds.json` as it is in the built app, beside the files it lists.
    private func listed() throws -> [Listed.Sound] {
        let file = try soundsFolder().appendingPathComponent("sounds.json")
        return try JSONDecoder().decode(Listed.self, from: try Data(contentsOf: file)).sounds
    }

    func testTheAppsListIsTheRepositorysAndEveryFileIsInTheApp() throws {
        let listed = try listed()
        XCTAssertEqual(BuiltInSounds.all.map(\.showID), listed.map(\.id))
        XCTAssertEqual(BuiltInSounds.all.map(\.file), listed.map(\.file))
        for sound in listed {
            let file = try XCTUnwrap(BuiltInSounds.of(sound.id)?.url, "\(sound.id) is not in the app")
            let data = try Data(contentsOf: file)
            XCTAssertEqual(data.count, sound.size, sound.id)
            XCTAssertEqual(SoundSum.of(data), sound.sha256, sound.id)
        }
        let folder = try soundsFolder()
        XCTAssertEqual(Set(try FileManager.default.contentsOfDirectory(atPath: folder.path)), Set(listed.map(\.file) + ["sounds.json"]))
    }

    func testEveryBuiltInShowButLiveSoundHasOne() {
        for config in ShowCatalog.all {
            XCTAssertEqual(BuiltInSounds.of(config.id) == nil, config.pattern == .sound, config.id)
        }
        XCTAssertEqual(BuiltInSounds.all.count, ShowCatalog.all.count - 1)
        XCTAssertNil(BuiltInSounds.of(CustomShow.idPrefix + "evening"))
    }

    // MARK: - The turn of the loop
    // The Linux app has a player of its own; its tests are in ShowSoundPlayerTests.
    #if canImport(AVFoundation)

    /// One side of a file as the system decodes it.
    private func decoded(_ url: URL) throws -> (samples: [Float], rate: Double) {
        let file = try AVAudioFile(forReading: url)
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)))
        try file.read(into: buffer)
        let side = try XCTUnwrap(buffer.floatChannelData)[0]
        return (Array(UnsafeBufferPointer(start: side, count: Int(buffer.frameLength))), file.processingFormat.sampleRate)
    }

    /// The samples an MP3 has before and after its sound are left out: what is decoded is the turn and
    /// nothing else, and its end leads into its beginning like any sample into the next.
    func testEveryFileIsDecodedToExactlyItsTurn() throws {
        for sound in try listed() {
            let file = try XCTUnwrap(BuiltInSounds.of(sound.id)?.url)
            let (samples, rate) = try decoded(file)
            XCTAssertEqual(rate, 44_100, sound.id)
            XCTAssertEqual(samples.count, Int((sound.seconds * rate).rounded()), sound.id)
            let steps = zip(samples, samples.dropFirst()).map { abs($1 - $0) }
            let turn = abs(try XCTUnwrap(samples.first) - (try XCTUnwrap(samples.last)))
            XCTAssertLessThanOrEqual(turn, try XCTUnwrap(steps.max()), sound.id)
        }
    }

    /// What the player hands to the output, taken from it at volume 0.
    private final class Recording: @unchecked Sendable {
        private let lock = NSLock()
        private var samples: [Float] = []

        func add(_ part: UnsafeBufferPointer<Float>) {
            lock.withLock { samples.append(contentsOf: part) }
        }

        var all: [Float] { lock.withLock { samples } }
    }

    private func tap(into recording: Recording) throws -> MTAudioProcessingTap {
        var callbacks = MTAudioProcessingTapCallbacks(
            version: kMTAudioProcessingTapCallbacksVersion_0,
            clientInfo: Unmanaged.passRetained(recording).toOpaque(),
            init: { _, info, storage in storage.pointee = info },
            finalize: { tap in Unmanaged<Recording>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).release() },
            prepare: nil,
            unprepare: nil,
            process: { tap, count, _, list, got, flags in
                guard MTAudioProcessingTapGetSourceAudio(tap, count, list, flags, nil, got) == noErr,
                      let side = UnsafeMutableAudioBufferListPointer(list).first?.mData else { return }
                Unmanaged<Recording>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).takeUnretainedValue()
                    .add(UnsafeBufferPointer(start: side.assumingMemoryBound(to: Float.self), count: got.pointee))
            }
        )
        var tap: MTAudioProcessingTap?
        XCTAssertEqual(MTAudioProcessingTapCreate(nil, &callbacks, kMTAudioProcessingTapCreationFlag_PreEffects, &tap), noErr)
        return try XCTUnwrap(tap)
    }

    /// Where `part` begins in `samples`: every sample of it is there, one after the other.
    private func place(of part: ArraySlice<Float>, in samples: [Float]) -> Int? {
        let part = Array(part)
        guard samples.count >= part.count else { return nil }
        return (0...(samples.count - part.count)).first { start in
            part.indices.allSatisfy { abs(samples[start + $0] - part[$0]) < 0.0001 }
        }
    }

    /// Where one turn ended and the next began in what the player played, in samples.
    private struct Turn {
        var endsAt: Int?
        var startsAt: Int?
        var isSilent: Bool
    }

    /// Plays the player's own loop over the turn, at volume 0, and looks for the turn in what was played.
    private func playedTurn(of file: URL, samples: [Float], rate: Double) async throws -> Turn {
        let recording = Recording()
        let item = AVPlayerItem(url: file)
        let track = try await item.asset.loadTracks(withMediaType: .audio).first
        let input = AVMutableAudioMixInputParameters(track: try XCTUnwrap(track))
        input.audioTapProcessor = try tap(into: recording)
        let mix = AVMutableAudioMix()
        mix.inputParameters = [input]
        item.audioMix = mix

        // Nothing is heard. It is the volume and not the mute switch, with which the player stops decoding.
        let player = AVQueuePlayer()
        player.volume = 0
        let looper = ShowSoundPlayer.loop(item, on: player)
        defer {
            player.pause()
            looper.disableLooping()
        }
        for _ in 0..<200 where player.currentItem?.status != .readyToPlay {
            try await Task.sleep(for: .milliseconds(25))
        }
        await player.seek(to: CMTime(seconds: Double(samples.count) / rate - 1.5, preferredTimescale: 44_100), toleranceBefore: .zero, toleranceAfter: .zero)
        player.play()

        let end = samples.suffix(2_048), start = samples.prefix(2_048)
        var endsAt: Int?, startsAt: Int?
        for _ in 0..<40 where startsAt == nil {
            try await Task.sleep(for: .milliseconds(250))
            let heard = recording.all
            endsAt = place(of: end, in: heard).map { $0 + end.count }
            startsAt = endsAt.flatMap { ended in place(of: start, in: Array(heard.dropFirst(ended - 2_048))).map { $0 + ended - 2_048 } }
        }
        return Turn(endsAt: endsAt, startsAt: startsAt, isSilent: recording.all.allSatisfy { $0 == 0 })
    }

    /// The first sample of the next turn follows the last one of this turn, with none between them and
    /// none lost. A busy machine's sound can break off before the turn was played; then it is played again.
    /// A turn that was played counts at once, and one that is never found fails.
    func testThePlayersLoopTurnsWithoutASampleTooManyOrTooFew() async throws {
        let file = try XCTUnwrap(BuiltInSounds.of("rainbow")?.url)
        let (samples, rate) = try decoded(file)
        var turn = try await playedTurn(of: file, samples: samples, rate: rate)
        // A machine that builds may have nothing to play sound through; then no sample comes.
        try XCTSkipIf(turn.isSilent, "this machine plays no sound")
        for _ in 0..<2 where turn.startsAt == nil {
            turn = try await playedTurn(of: file, samples: samples, rate: rate)
        }
        guard let endsAt = turn.endsAt else { return XCTFail("the end of the turn was not found, three times") }
        guard let startsAt = turn.startsAt else { return XCTFail("the next turn was not found, three times") }
        XCTAssertEqual(startsAt - endsAt, 0, "samples between two turns")
    }

    /// Paused before it began, while what played before was still fading out, a sound is ready when it
    /// carries on. At volume 0, so that nothing is heard.
    func testThePlayerHasASoundReadyThatWasPausedBeforeItBegan() async throws {
        let player = ShowSoundPlayer.shared
        player.play(try XCTUnwrap(BuiltInSounds.of("zen")?.url), volume: 0, title: "Zen", place: "Test")
        player.pause()
        for _ in 0..<100 where player.player.items().isEmpty {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertFalse(player.player.items().isEmpty)
        XCTAssertFalse(player.isSounding, "nothing at volume 0 counts as heard")
        player.stop()
        for _ in 0..<100 where !player.player.items().isEmpty {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertTrue(player.player.items().isEmpty)
    }
    #endif

    // MARK: - A built-in show's sound

    func testABuiltInShowPlaysWithTheSoundItCameWith() async {
        let (model, output) = app()
        XCTAssertTrue(model.playsSounds, "on until the person turns it off")
        await model.start(show("campfire"))
        XCTAssertEqual(output.calls, [.play(file: "campfire.mp3", volume: 1)])
        XCTAssertEqual(model.soundingShowID, "campfire")
        XCTAssertFalse(model.soundIsMissing(for: "campfire"))
        model.stopAll()
        XCTAssertEqual(output.calls.last, .stop)

        XCTAssertFalse(model.soundSetting(for: "sound").hasSound, "Live Sound would hear itself")
        let own = model.save(CustomShow(id: CustomShow.idPrefix + "evening", name: "Evening", steps: CustomShow.starterSteps))
        XCTAssertFalse(model.soundSetting(for: own.id).hasSound, "a show of the person's own has none until it is given one")
    }

    func testItIsSwitchedOffAndOnAgainAndThatIsKept() async throws {
        let (model, output) = app()
        await model.start(show("campfire"))
        model.setSoundVolume(0.6, for: "campfire")
        XCTAssertEqual(output.calls.last, .volume(0.6))
        model.setSoundOn(false, for: "campfire")
        XCTAssertEqual(output.calls.last, .stop)
        XCTAssertNil(model.soundingShowID)
        XCTAssertTrue(model.isPlaying(showID: "campfire"), "the show plays on")
        model.stopAll()

        let (again, output2) = app()
        XCTAssertTrue(again.soundSetting(for: "campfire").isOff)
        await again.start(show("campfire"))
        XCTAssertEqual(output2.calls, [], "nothing is asked of the player, and so nothing of the system")
        again.setSoundOn(true, for: "campfire")
        XCTAssertEqual(output2.calls, [.play(file: "campfire.mp3", volume: 0.6)], "at the volume it had")
        again.stopAll()
    }

    func testAFileOfOnesOwnTakesItsPlaceAndGoingBackDeletesTheCopy() async throws {
        let (model, output) = app()
        model.setSoundVolume(0.5, for: "campfire")
        await model.start(show("campfire"))
        let outcome = await model.setSound(from: try audioFile(), for: "campfire")
        XCTAssertEqual(outcome, .added)
        let own = try XCTUnwrap(model.soundSetting(for: "campfire").own)
        XCTAssertEqual(own.volume, 0.5, "a new file keeps the volume the show had")
        XCTAssertEqual(output.played, ["campfire.mp3", own.file])

        // Switched off and on, it is still the person's file.
        model.setSoundOn(false, for: "campfire")
        XCTAssertTrue(library.holds(own))
        model.setSoundOn(true, for: "campfire")
        XCTAssertEqual(output.played.last, own.file)

        model.removeSound(for: "campfire")
        XCTAssertEqual(output.calls.last, .play(file: "campfire.mp3", volume: 1), "as it came with the app")
        XCTAssertFalse(library.holds(own), "the copy is deleted")
        XCTAssertEqual(library.load(), [:])
        XCTAssertEqual(model.soundSetting(for: "campfire"), SoundSetting(cameWithApp: BuiltInSounds.of("campfire")))
        model.stopAll()
    }

    func testPickingAFileForAShowThatIsSwitchedOffSwitchesItOn() async throws {
        let (model, _) = app()
        model.setSoundOn(false, for: "zen")
        _ = await model.setSound(from: try audioFile(), for: "zen")
        XCTAssertFalse(model.soundSetting(for: "zen").isOff)
        let refused = await model.setSound(from: folder.appendingPathComponent("gone.mp3"), for: "ocean")
        XCTAssertEqual(refused, .unplayable)
        XCTAssertNil(model.soundSetting(for: "ocean").own, "a file that is refused changes nothing")
    }

    func testAnOwnFileThatIsGoneIsNotReplacedBehindThePersonsBack() async throws {
        let (model, output) = app()
        _ = await model.setSound(from: try audioFile(), for: "ocean")
        let own = try XCTUnwrap(model.sound(for: "ocean"))
        try FileManager.default.removeItem(at: library.url(for: own))
        await model.start(show("ocean"))
        XCTAssertEqual(output.calls, [], "silently")
        XCTAssertTrue(model.soundIsMissing(for: "ocean"), "and its screen says so")

        model.removeSound(for: "ocean")
        XCTAssertFalse(model.soundIsMissing(for: "ocean"))
        XCTAssertEqual(output.played, ["ocean.mp3"])
        model.stopAll()
    }

    // MARK: - Silence

    func testSoundsAreSwitchedOffForTheWholeAppAndEveryShowKeepsItsOwn() async throws {
        let (model, output) = app()
        let own = model.save(CustomShow(id: CustomShow.idPrefix + "evening", name: "Evening", steps: CustomShow.starterSteps))
        _ = await model.setSound(from: try audioFile(), for: own.id)
        model.setSoundOn(false, for: "zen")
        let before = [own.id, "zen", "ocean"].map(model.soundSetting(for:))
        await model.start(try XCTUnwrap(model.show(id: own.id)))
        XCTAssertTrue(output.isSounding)

        model.setPlaysSounds(false)
        XCTAssertEqual(output.calls.last, .stop)
        let calls = output.calls.count
        await model.start(show("ocean"), in: DemoPlace.kitchen.groupID)
        XCTAssertEqual(output.calls.count, calls)
        XCTAssertEqual([own.id, "zen", "ocean"].map(model.soundSetting(for:)), before, "each show's sound is left as it is")
        model.stopAll()

        let (again, output2) = app()
        XCTAssertFalse(again.playsSounds, "kept on this device")
        await again.start(show("ocean"))
        XCTAssertEqual(output2.calls, [])
        again.setPlaysSounds(true)
        XCTAssertEqual(output2.played, ["ocean.mp3"], "on again, a show that plays is heard at once")
        again.stopAll()
    }

    func testOnlyAShowThatIsHeardHasTheOneSound() async {
        let (model, output) = app()
        model.setSoundOn(false, for: "zen")
        await model.start(show("aurora"))
        await model.start(show("ocean"), in: DemoPlace.kitchen.groupID)
        await model.start(show("zen"), in: DemoPlace.bedroom.groupID)
        XCTAssertEqual(output.played, ["aurora.mp3", "ocean.mp3"], "a show that is switched off leaves the sound where it was")

        model.setSoundVolume(0, for: "ocean")
        XCTAssertEqual(output.played.last, "aurora.mp3", "turned down to nothing it is no sound: the one before comes back")
        model.setSoundVolume(0.3, for: "ocean")
        XCTAssertEqual(output.calls.last, .play(file: "ocean.mp3", volume: 0.3))
        model.setSoundOn(true, for: "zen")
        XCTAssertEqual(output.played.last, "zen.mp3")
        model.stopAll()
    }

    // MARK: - Off screen, without a bridge

    func testAShowThatIsHeardPlaysOnOffScreenAndOneThatIsNotPauses() async {
        let (model, output) = app()
        await model.start(show("campfire"))
        model.setForeground(false)
        XCTAssertEqual(model.sessions.map(\.isPaused), [false])
        model.setPlaysSounds(false)
        XCTAssertFalse(output.isSounding)
        XCTAssertEqual(model.sessions.map(\.isPaused), [true], "nothing keeps the app running any more")
        model.stopAll()
    }

    func testNoSoundBeginsOffScreenUnlessOneIsHeardAlready() async {
        let (model, output) = app()
        model.setForeground(false)
        await model.start(show("campfire"))
        XCTAssertEqual(output.calls, [], "the system would not let it")
        XCTAssertFalse(model.playsHere)
        model.setForeground(true)
        XCTAssertEqual(output.played, ["campfire.mp3"], "on screen it joins")

        model.setForeground(false)
        XCTAssertTrue(model.playsHere)
        await model.start(show("ocean"), in: DemoPlace.kitchen.groupID)
        XCTAssertEqual(output.played.last, "ocean.mp3")
        XCTAssertEqual(model.sessions.map(\.isPaused), [false, false])
        model.stopAll()
    }
}
