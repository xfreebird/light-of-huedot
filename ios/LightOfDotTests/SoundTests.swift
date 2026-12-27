import XCTest
@testable import LightOfDot

/// The Live Sound show: what the analyser makes of a window of sound, how a reading becomes light, and when
/// the microphone is on. The analyser's cases are the same ones the Android app is tested with.
final class SoundTests: XCTestCase {
    private var suite = ""

    override func setUp() {
        super.setUp()
        suite = "LightOfDotTests.Sound.\(UUID().uuidString)"
    }

    override func tearDown() {
        UserDefaults.standard.removePersistentDomain(forName: suite)
        super.tearDown()
    }

    // MARK: - The analyser

    func testASineIsHeardAtItsPitchClearAndAtFullLevel() throws {
        var analyzer = SoundAnalyzer(sampleRate: 48_000)
        let reading = analyzer.analyze(sine(220, amplitude: 0.5, rate: 48_000), secondsSinceLast: 0)
        XCTAssertEqual(try XCTUnwrap(reading.pitchHz), 220, accuracy: 1.5)
        XCTAssertGreaterThan(reading.clarity, 0.9)
        XCTAssertEqual(reading.level, 1.0, accuracy: 1e-9)
    }

    func testPitchIsFoundAtOtherRatesAndInOtherOctaves() throws {
        var cd = SoundAnalyzer(sampleRate: 44_100)
        let high = cd.analyze(sine(440, amplitude: 0.5, rate: 44_100), secondsSinceLast: 0)
        XCTAssertEqual(try XCTUnwrap(high.pitchHz), 440, accuracy: 3)

        var studio = SoundAnalyzer(sampleRate: 48_000)
        let low = studio.analyze(sine(110, amplitude: 0.5, rate: 48_000), secondsSinceLast: 0)
        XCTAssertEqual(try XCTUnwrap(low.pitchHz), 110, accuracy: 1)

        // A rate low enough that nothing is averaged away before the search.
        var phone = SoundAnalyzer(sampleRate: 16_000)
        let plain = phone.analyze(sine(220, amplitude: 0.5, rate: 16_000), secondsSinceLast: 0)
        XCTAssertEqual(try XCTUnwrap(plain.pitchHz), 220, accuracy: 1.5)
    }

    func testANoteWithItsOctaveOnTopIsHeardAsTheLowerNote() throws {
        var analyzer = SoundAnalyzer(sampleRate: 48_000)
        let both = zip(sine(220, amplitude: 0.5, rate: 48_000), sine(440, amplitude: 0.25, rate: 48_000)).map { $0 + $1 }
        let reading = analyzer.analyze(both, secondsSinceLast: 0)
        XCTAssertEqual(try XCTUnwrap(reading.pitchHz), 220, accuracy: 2)
    }

    func testNothingAndNextToNothingAreSilence() {
        var analyzer = SoundAnalyzer(sampleRate: 48_000)
        let nothing = [Float](repeating: 0, count: SoundAnalyzer.windowSize)
        XCTAssertEqual(analyzer.analyze(nothing, secondsSinceLast: 0), .silent)
        XCTAssertEqual(analyzer.analyze(sine(220, amplitude: 0.001, rate: 48_000), secondsSinceLast: 0.1), .silent)
        XCTAssertEqual(SoundReading.silent, SoundReading(level: 0, pitchHz: nil, clarity: 0))
    }

    func testAConstantOffsetIsNotSound() {
        var analyzer = SoundAnalyzer(sampleRate: 48_000)
        let offset = [Float](repeating: 0.3, count: SoundAnalyzer.windowSize)
        XCTAssertEqual(analyzer.analyze(offset, secondsSinceLast: 0), .silent)
    }

    func testNoiseHasALevelButNoPitch() {
        var random = SeededRandom(seed: 42)
        let noise = (0..<SoundAnalyzer.windowSize).map { _ in Float(0.2 * (2 * random.unit() - 1)) }
        var analyzer = SoundAnalyzer(sampleRate: 48_000)
        let reading = analyzer.analyze(noise, secondsSinceLast: 0)
        XCTAssertNil(reading.pitchHz)
        XCTAssertGreaterThan(reading.level, 0)
        XCTAssertLessThan(reading.clarity, SoundAnalyzer.clarityThreshold)
    }

    func testLevelIsMeasuredAgainstTheLoudestTheRoomHasBeenLately() {
        var analyzer = SoundAnalyzer(sampleRate: 48_000)
        _ = analyzer.analyze(sine(220, amplitude: 0.5, rate: 48_000), secondsSinceLast: 0)
        let quieter = analyzer.analyze(sine(220, amplitude: 0.05, rate: 48_000), secondsSinceLast: 0.1)
        XCTAssertEqual(quieter.level, 0.516, accuracy: 0.02)
    }

    func testTheCeilingComesDownWithTimeButNotBelowAQuietRoom() {
        var analyzer = SoundAnalyzer(sampleRate: 48_000)
        _ = analyzer.analyze(sine(220, amplitude: 0.5, rate: 48_000), secondsSinceLast: 0)
        // A minute later the loud moment is forgotten: -43 dB against a ceiling of -30 dB.
        let later = analyzer.analyze(sine(220, amplitude: 0.01, rate: 48_000), secondsSinceLast: 60)
        XCTAssertEqual(later.level, 0.35, accuracy: 0.01)

        var fresh = SoundAnalyzer(sampleRate: 48_000)
        let first = fresh.analyze(sine(220, amplitude: 0.01, rate: 48_000), secondsSinceLast: 0)
        XCTAssertEqual(first.level, later.level, accuracy: 1e-9, "a quiet sound in a quiet room is not full level")
    }

    func testAWindowOfTheWrongLengthOrARateThatMakesNoSenseDoesNoHarm() {
        var analyzer = SoundAnalyzer(sampleRate: 48_000)
        XCTAssertEqual(analyzer.analyze([0.5, -0.5, 0.5], secondsSinceLast: 0), .silent)
        XCTAssertEqual(analyzer.analyze([], secondsSinceLast: 0), .silent)

        for rate in [0, -1, Double.nan, Double.infinity] {
            var odd = SoundAnalyzer(sampleRate: rate)
            let reading = odd.analyze(sine(220, amplitude: 0.5, rate: 48_000), secondsSinceLast: 0)
            XCTAssertNil(reading.pitchHz, "\(rate)")
            XCTAssertEqual(reading.level, 1, accuracy: 1e-9, "\(rate)")
        }

        // Samples that are not numbers read as silence and leave no trace in what comes after.
        var broken = sine(220, amplitude: 0.5, rate: 48_000)
        broken[7] = .nan
        XCTAssertEqual(analyzer.analyze(broken, secondsSinceLast: 0), .silent)
        broken[7] = .infinity
        XCTAssertEqual(analyzer.analyze(broken, secondsSinceLast: 0), .silent)
        let after = analyzer.analyze(sine(220, amplitude: 0.5, rate: 48_000), secondsSinceLast: 0)
        XCTAssertEqual(after.level, 1, accuracy: 1e-9)
        XCTAssertNotNil(after.pitchHz)
    }

    // MARK: - Colour and name of a note

    func testEveryOctaveGoesOnceRoundTheColourWheel() {
        XCTAssertEqual(SoundNote.hue(forPitchHz: 110), 0, accuracy: 1e-9)
        XCTAssertEqual(SoundNote.hue(forPitchHz: 220), 0, accuracy: 1e-9)
        XCTAssertEqual(SoundNote.hue(forPitchHz: 440), 0, accuracy: 1e-9)
        XCTAssertEqual(SoundNote.hue(forPitchHz: 261.63), 0.25, accuracy: 0.001)
        XCTAssertEqual(SoundNote.hue(forPitchHz: 329.63), 0.583, accuracy: 0.001)
        XCTAssertEqual(SoundNote.hue(forPitchHz: 82.41), SoundNote.hue(forPitchHz: 329.63), accuracy: 0.001, "below the red pitch too")
        for pitch in stride(from: 60.0, to: 1_200, by: 7.3) {
            XCTAssertTrue((0..<1).contains(SoundNote.hue(forPitchHz: pitch)), "\(pitch)")
        }
        XCTAssertEqual(SoundNote.hue(forPitchHz: 0), 0)
    }

    func testNotesAreNamedLikePianoKeys() {
        XCTAssertEqual(SoundNote.name(forPitchHz: 110), "A2")
        XCTAssertEqual(SoundNote.name(forPitchHz: 220), "A3")
        XCTAssertEqual(SoundNote.name(forPitchHz: 261.63), "C4")
        XCTAssertEqual(SoundNote.name(forPitchHz: 445), "A4", "the nearest note")
        XCTAssertEqual(SoundNote.name(forPitchHz: 466.16), "A♯4")
        XCTAssertNil(SoundNote.name(forPitchHz: 0))
        XCTAssertNil(SoundNote.name(forPitchHz: 1e9))
    }

    // MARK: - The tune a preview follows

    func testTheMadeUpTuneGlidesThroughOneOctaveAndIsNeverSilent() throws {
        let start = SoundReading.demo(elapsedMs: 0)
        XCTAssertEqual(try XCTUnwrap(start.pitchHz), 220 * 2.0.squareRoot(), accuracy: 1e-6)
        XCTAssertEqual(start.level, 0.6, accuracy: 1e-9)
        XCTAssertEqual(start.clarity, 0.9)

        let top = SoundReading.demo(elapsedMs: 2_000)
        XCTAssertEqual(try XCTUnwrap(top.pitchHz), 440, accuracy: 1e-6)
        XCTAssertEqual(top.level, 0.6 + 0.4 * sin(2 * Double.pi * 2 / 1.7), accuracy: 1e-9)

        for elapsedMs in stride(from: 0.0, to: 20_000, by: 125) {
            let reading = SoundReading.demo(elapsedMs: elapsedMs)
            let pitch = try XCTUnwrap(reading.pitchHz)
            XCTAssertTrue((220 - 1e-6...440 + 1e-6).contains(pitch), "\(elapsedMs)")
            XCTAssertTrue((0.2 - 1e-9...1 + 1e-9).contains(reading.level), "\(elapsedMs)")
        }
    }

    // MARK: - The pattern

    func testLiveSoundIsTheLastShowWithTheAgreedNumbers() throws {
        let config = try XCTUnwrap(ShowCatalog.all.last)
        XCTAssertEqual(config.id, "sound")
        XCTAssertEqual(config.name, "Live Sound")
        XCTAssertEqual(config.tagline, "Colours follow your voice")
        XCTAssertEqual(
            config.description,
            "Sing, talk, whistle or play music near this device. The note sets the colour and the loudness sets the brightness. Sound is analysed on this device; nothing is recorded or sent anywhere."
        )
        XCTAssertEqual(config.pattern, .sound)
        XCTAssertEqual(config.palette, [0xFF2D55, 0xFFB300, 0x00E676, 0x00B8FF, 0x7C4DFF, 0xFF4FD8].map { RGB(hex: $0) })
        XCTAssertEqual(config.baseBrightness, 0.08)
        XCTAssertEqual(config.minBrightness, 0.25)
        XCTAssertEqual(config.maxBrightness, 1.0)
        XCTAssertEqual(config.stepMs, 125)
        XCTAssertFalse(config.isCustom)
    }

    func testTheShowOpensDimInItsFirstColour() {
        let config = liveSound
        let first = frames(hearing: [], count: 4)[0]
        XCTAssertEqual(first.all, DotCommand(config.palette[0], config.baseBrightness, transitionMs: 600))
        XCTAssertTrue(first.dots.isEmpty)
        XCTAssertEqual(first.holdMs, 700)
    }

    func testSilenceSettlesADotAtTheBaseBrightness() {
        let config = liveSound
        let frame = frames(hearing: [.silent], count: 4)[1]
        XCTAssertEqual(frame.dots, [0: DotCommand(RGB(hue: 0, saturation: 0.6, value: 1), config.baseBrightness, transitionMs: 600)])
        XCTAssertNil(frame.all)
        XCTAssertEqual(frame.holdMs, config.stepMs)
    }

    func testALoudClearARisesFastToPureRedAtFullBrightness() {
        let config = liveSound
        let loud = SoundReading(level: 1, pitchHz: 220, clarity: 1)
        let frame = frames(hearing: [loud], count: 4)[1]
        XCTAssertEqual(frame.dots, [0: DotCommand(RGB(r: 1, g: 0, b: 0), config.maxBrightness, transitionMs: 120)])
        XCTAssertEqual(frame.holdMs, config.stepMs)
    }

    func testOneOrTwoLightsAreNotRetargetedFasterThanThreeTimesASecond() {
        let loud = SoundReading(level: 1, pitchHz: 220, clarity: 1)
        for count in 1...8 {
            let frame = frames(hearing: [loud], count: count)[1]
            // Each light waits for every other light's turn, so its own pace is the wait times the count.
            let perLightMs = max(frame.holdMs, frame.minHoldMs) * Double(count)
            XCTAssertGreaterThanOrEqual(perLightMs, 350 - 1e-9, "\(count) lights")
        }
        XCTAssertEqual(frames(hearing: [loud], count: 1)[1].minHoldMs, 350)
        XCTAssertLessThan(frames(hearing: [loud], count: 3)[1].minHoldMs, liveSound.stepMs, "three lights already wait long enough")
        XCTAssertTrue(liveSound.intense, "a clap makes the lights jump, so the show carries the notice")
    }

    func testDotsAreVisitedInTurn() {
        let readings = (0..<9).map { SoundReading(level: 0.5, pitchHz: 200 + 20 * Double($0), clarity: 0.8) }
        let frames = frames(hearing: readings, count: 4)
        XCTAssertEqual(frames.dropFirst().map { Array($0.dots.keys) }, [[0], [1], [2], [3], [0], [1], [2], [3], [0]])

        let single = self.frames(hearing: readings, count: 1)
        XCTAssertTrue(single.dropFirst().allSatisfy { Array($0.dots.keys) == [0] })
    }

    func testLoudnessSetsTheBrightnessAndADotDimsSlowerThanItBrightens() throws {
        let config = liveSound
        let levels = [0.2, 1.0, 0.2, 0.2]
        let frames = frames(hearing: levels.map { SoundReading(level: $0, pitchHz: 220, clarity: 1) }, count: 1)
        let commands = try frames.dropFirst().map { try XCTUnwrap($0.dots[0]) }
        let quiet = config.minBrightness + (config.maxBrightness - config.minBrightness) * pow(0.2, 0.6)
        XCTAssertEqual(commands.map(\.state.brightness), [quiet, config.maxBrightness, quiet, quiet])
        XCTAssertEqual(commands.map(\.transitionMs), [120, 120, 350, 350], "up, up, down, no brighter than before")
    }

    func testTheNoteSetsTheColourAndAnUnclearToneIsPaler() throws {
        let frames = frames(
            hearing: [
                SoundReading(level: 1, pitchHz: 261.63, clarity: 1),
                SoundReading(level: 1, pitchHz: 261.63, clarity: 0.6),
            ],
            count: 2
        )
        let hue = SoundNote.hue(forPitchHz: 261.63)
        XCTAssertEqual(frames[1].dots[0]?.state.color, RGB(hue: hue, saturation: 1, value: 1))
        XCTAssertEqual(frames[2].dots[1]?.state.color, RGB(hue: hue, saturation: 0.55 + 0.45 * 0.6, value: 1))
    }

    func testTheLastNoteKeepsItsColourThroughNoiseAndSilence() {
        let config = liveSound
        let frames = frames(
            hearing: [
                SoundReading(level: 1, pitchHz: 329.63, clarity: 1),
                SoundReading(level: 0.5, pitchHz: nil, clarity: 0.2),
                .silent,
            ],
            count: 3
        )
        let hue = SoundNote.hue(forPitchHz: 329.63)
        let noisy = config.minBrightness + (config.maxBrightness - config.minBrightness) * pow(0.5, 0.6)
        XCTAssertEqual(frames[2].dots, [1: DotCommand(RGB(hue: hue, saturation: 0.3, value: 1), noisy, transitionMs: 120)])
        XCTAssertEqual(frames[3].dots, [2: DotCommand(RGB(hue: hue, saturation: 0.6, value: 1), config.baseBrightness, transitionMs: 600)])
    }

    // MARK: - The engine

    @MainActor
    func testThePlayingEngineFollowsItsSourceOneLightAtATime() {
        let config = liveSound
        let engine = ShowEngine(config: config, count: 3, seed: 1)
        let loud = SoundReading(level: 1, pitchHz: 220, clarity: 1)
        engine.soundSource = { loud }

        engine.advance()
        XCTAssertEqual(engine.advance(), ShowEngine.lightIntervalMs, accuracy: 0.001, "one light per step")
        XCTAssertEqual(engine.heard, loud)
        XCTAssertEqual(engine.dots[0].state, DotState(color: RGB(r: 1, g: 0, b: 0), brightness: config.maxBrightness))
        XCTAssertEqual(engine.dots[0].transitionMs, 120, accuracy: 0.001)
        XCTAssertEqual(engine.dots[1].state.brightness, config.baseBrightness, "not reached yet")
    }

    @MainActor
    func testAnEngineWithoutASourceFollowsTheMadeUpTune() {
        let preview = ShowEngine(config: liveSound, count: 3, seed: 1)
        preview.advance()
        XCTAssertEqual(preview.heard, SoundReading.demo(elapsedMs: 0))
        preview.advance()
        XCTAssertEqual(preview.heard, SoundReading.demo(elapsedMs: 700), "show time after the opening frame")
        XCTAssertGreaterThan(preview.dots[0].state.brightness, liveSound.minBrightness)

        let other = ShowEngine(config: ShowCatalog.all[0], count: 3, seed: 1)
        other.advance()
        XCTAssertNil(other.heard, "a show that does not listen has nothing to tell")
    }

    // MARK: - Collecting sound

    func testAWindowIsAnalysedOnceItIsFullAndThenNoMoreOftenThanEverySixtyMilliseconds() throws {
        var window = SoundWindow(sampleRate: 48_000)
        let tone = sine(220, amplitude: 0.5, rate: 48_000, count: 4_096)
        XCTAssertNil(window.readingIfDue(at: 10))

        // Pieces of an awkward size, as a microphone delivers them.
        var given = 0
        while given < SoundAnalyzer.windowSize - 300 {
            window.append(count: 300) { tone[given + $0] }
            given += 300
            XCTAssertNil(window.readingIfDue(at: 10), "\(given) samples do not fill a window")
        }
        window.append(count: 300) { tone[given + $0] }
        given += 300

        let first = try XCTUnwrap(window.readingIfDue(at: 10))
        XCTAssertEqual(try XCTUnwrap(first.pitchHz), 220, accuracy: 1.5)
        XCTAssertNil(window.readingIfDue(at: 10.059), "too soon")
        XCTAssertNotNil(window.readingIfDue(at: 10.061))
        XCTAssertNil(window.readingIfDue(at: 10.1))
    }

    func testOnlyTheNewestSoundIsKept() throws {
        var window = SoundWindow(sampleRate: 48_000)
        // More than a window at once: the start of it is dropped.
        let long = [Float](repeating: 0, count: 3_000) + sine(220, amplitude: 0.5, rate: 48_000)
        window.append(count: long.count) { long[$0] }
        let tone = try XCTUnwrap(window.readingIfDue(at: 1))
        XCTAssertEqual(try XCTUnwrap(tone.pitchHz), 220, accuracy: 1.5)
        XCTAssertEqual(tone.level, 1, accuracy: 1e-9)

        // Half a window of quiet pushes half of the tone out: about 3 dB less, a tenth of a second later.
        window.append(count: 1_024) { _ in 0 }
        let half = try XCTUnwrap(window.readingIfDue(at: 1.1))
        XCTAssertEqual(half.level, 0.93, accuracy: 0.02)

        window.append(count: 1_024) { _ in 0 }
        XCTAssertEqual(window.readingIfDue(at: 1.2), .silent)
        window.append(count: 0) { _ in 1 }
        XCTAssertEqual(window.readingIfDue(at: 1.3), .silent, "nothing added")
    }

    func testTheTimeBetweenWindowsLowersTheCeiling() throws {
        var window = SoundWindow(sampleRate: 48_000)
        let loud = sine(220, amplitude: 0.5, rate: 48_000)
        let quieter = sine(220, amplitude: 0.05, rate: 48_000)
        window.append(count: loud.count) { loud[$0] }
        _ = window.readingIfDue(at: 5)
        window.append(count: quieter.count) { quieter[$0] }
        let second = try XCTUnwrap(window.readingIfDue(at: 5.1))
        XCTAssertEqual(second.level, 0.516, accuracy: 0.02)
    }

    func testAReadingGoesStaleAfterHalfASecond() {
        let heard = SoundReading(level: 0.7, pitchHz: 300, clarity: 0.9)
        let timed = TimedReading(reading: heard, uptime: 100)
        XCTAssertEqual(timed.reading(at: 100), heard)
        XCTAssertEqual(timed.reading(at: 100.5), heard)
        XCTAssertEqual(timed.reading(at: 100.51), .silent)
    }

    // MARK: - When the microphone is on

    @MainActor
    func testTheMicrophoneIsOnOnlyWhileLiveSoundPlaysInFront() async {
        let (model, microphone) = demoModel()
        XCTAssertFalse(microphone.isListening)

        await model.start(liveSound)
        XCTAssertEqual(model.activeShowID, "sound")
        XCTAssertTrue(microphone.isListening, "works in demo mode too")
        XCTAssertEqual(microphone.requests, 1)

        model.setForeground(false)
        XCTAssertFalse(microphone.isListening, "released when the app leaves the screen")
        model.setForeground(true)
        XCTAssertTrue(microphone.isListening, "taken again when it is back")

        model.stopShow()
        XCTAssertFalse(microphone.isListening)
        model.setForeground(true)
        XCTAssertFalse(microphone.isListening, "coming to the front with nothing playing takes nothing")
    }

    @MainActor
    func testAnotherShowReleasesTheMicrophoneAndNeverAsksForIt() async {
        let (model, microphone) = demoModel()
        await model.start(liveSound)
        XCTAssertTrue(microphone.isListening)

        await model.start(ShowCatalog.all[0])
        XCTAssertFalse(microphone.isListening)
        XCTAssertEqual(microphone.requests, 1, "only Live Sound asks")
        model.setForeground(false)
        model.setForeground(true)
        XCTAssertFalse(microphone.isListening)
        model.stopShow()
    }

    @MainActor
    func testTheShowThatPlaysHearsTheMicrophone() async throws {
        let (model, microphone) = demoModel()
        microphone.heard = SoundReading(level: 1, pitchHz: 220, clarity: 1)
        await model.start(liveSound)
        let engine = try XCTUnwrap(model.engine)
        engine.advance()
        engine.advance()
        XCTAssertEqual(engine.heard, microphone.heard)
        model.stopShow()
    }

    @MainActor
    func testARefusedMicrophoneKeepsTheShowFromStartingAndSaysSo() async {
        let (model, microphone) = demoModel()
        microphone.allowed = false

        let refused = await model.play(showID: "sound")
        XCTAssertEqual(refused, .microphoneDenied)
        XCTAssertNil(model.activeShowID)
        XCTAssertTrue(model.microphoneDenied)
        XCTAssertFalse(microphone.isListening)
        XCTAssertEqual(model.path, [.show("sound")], "its screen is where the way to Settings is")

        microphone.allowed = true
        let allowed = await model.play(showID: "sound")
        XCTAssertEqual(allowed, .started(show: "Live Sound", place: nil, lights: AppModel.demoDotCount))
        XCTAssertFalse(model.microphoneDenied)
        XCTAssertTrue(microphone.isListening)
        model.stopShow()
    }

    @MainActor
    func testARefusalLeavesTheShowThatIsPlayingAlone() async {
        let (model, microphone) = demoModel()
        await model.start(ShowCatalog.all[0])
        microphone.allowed = false
        await model.start(liveSound)
        XCTAssertEqual(model.activeShowID, ShowCatalog.all[0].id)
        XCTAssertTrue(model.microphoneDenied)
        model.stopShow()
    }

    // MARK: - Helpers

    /// A microphone that hears what a test tells it to and counts how it is used.
    private final class StandInMicrophone: SoundInput, @unchecked Sendable {
        var allowed = true
        var heard = SoundReading.silent
        private(set) var isListening = false
        private(set) var requests = 0

        func requestAccess() async -> Bool {
            requests += 1
            return allowed
        }

        func start() {
            isListening = true
        }

        func stop() {
            isListening = false
        }

        func reading() -> SoundReading {
            heard
        }
    }

    private var liveSound: ShowConfig {
        ShowCatalog.show(id: "sound")!
    }

    @MainActor
    private func demoModel() -> (AppModel, StandInMicrophone) {
        let model = AppModel(storage: Storage(defaults: UserDefaults(suiteName: suite)!))
        let microphone = StandInMicrophone()
        model.microphone = microphone
        model.enterDemo()
        return (model, microphone)
    }

    private func sine(_ hz: Double, amplitude: Double, rate: Double, count: Int = SoundAnalyzer.windowSize) -> [Float] {
        (0..<count).map { Float(amplitude * sin(2 * Double.pi * hz * Double($0) / rate)) }
    }

    /// The opening frame followed by one frame for each reading.
    private func frames(hearing readings: [SoundReading], count: Int) -> [ShowFrame] {
        let config = liveSound
        var pattern = makePattern(for: config)
        var context = PatternContext(count: count, config: config, random: SeededRandom(seed: 1))
        var result = [pattern.next(&context)]
        for reading in readings {
            context.step += 1
            context.elapsedMs += result[result.count - 1].holdMs
            context.sound = reading
            result.append(pattern.next(&context))
        }
        return result
    }
}
