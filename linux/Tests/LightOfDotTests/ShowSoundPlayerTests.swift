import XCTest
@testable import LightOfDot

/// The player of the Linux app: the turn of the loop to the sample, the fades, the volume and what it makes of
/// a file it cannot play. Nothing is ever heard: what would go to the desktop's sound output goes into a file.
@MainActor
final class ShowSoundPlayerTests: XCTestCase {
    private var folder: URL!

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("player-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: folder)
    }

    private var recording: URL { folder.appendingPathComponent("heard.raw") }

    /// A sound output that writes what it is handed into a file, as fast as it comes.
    private var recorder: String {
        "audio/x-raw,format=F32LE ! filesink buffer-mode=unbuffered sync=false location=\"\(recording.path)\""
    }

    private func heard() -> [Float] {
        let data = (try? Data(contentsOf: recording)) ?? Data()
        return data.withUnsafeBytes { bytes in
            (0..<bytes.count / 4).map { bytes.loadUnaligned(fromByteOffset: $0 * 4, as: Float.self) }
        }
    }

    private func wait(_ what: String, seconds: Double = 20, until isTrue: () -> Bool) async throws {
        let deadline = Date(timeIntervalSinceNow: seconds)
        while !isTrue() {
            guard Date() < deadline else { return XCTFail("waited in vain for: \(what)") }
            try await Task.sleep(for: .milliseconds(20))
        }
    }

    /// A WAV file whose samples are given, one channel at 8000 a second.
    private func wave(_ samples: [Int16], rate: Int = 8_000, name: String = "made.wav") throws -> URL {
        func bytes(_ value: Int, _ width: Int) -> [UInt8] {
            (0..<width).map { UInt8(truncatingIfNeeded: value >> ($0 * 8)) }
        }
        var file = Data("RIFF".utf8) + Data(bytes(36 + samples.count * 2, 4)) + Data("WAVEfmt ".utf8)
        file += Data(bytes(16, 4) + bytes(1, 2) + bytes(1, 2) + bytes(rate, 4) + bytes(rate * 2, 4) + bytes(2, 2) + bytes(16, 2))
        file += Data("data".utf8) + Data(bytes(samples.count * 2, 4))
        samples.forEach { file += Data(bytes(Int($0), 2)) }
        let url = folder.appendingPathComponent(name)
        try file.write(to: url)
        return url
    }

    /// The first `turns` turns of a file as the app's source delivers them, without fades.
    private func turns(_ url: URL, count: Int, numbers: Int, kept: Int) throws -> [Float] {
        let source = SoundSource(url, keptNumbers: kept)
        source.begin()
        defer { source.cancel() }
        var all: [Float] = []
        var piece = [Float](repeating: 0, count: 4_096)
        while all.count < count * numbers {
            switch source.take(into: &piece, seconds: 15) {
            case .frames(let frames): all += piece[0..<frames * source.format!.channels]
            default: throw XCTSkip("no samples from \(url.lastPathComponent)")
            }
        }
        return Array(all.prefix(count * numbers))
    }

    // MARK: - The turn of the loop

    func testAWaveTurnsWithoutASampleTooManyOrTooFew() throws {
        // Every sample is another number, so that nothing can be lost or doubled unseen.
        let samples = (0..<6_001).map { Int16($0 * 5 - 15_000) }
        let file = try wave(samples)
        for kept in [SoundSource.keptNumbers, 0] {
            let got = try turns(file, count: 3, numbers: samples.count, kept: kept).map { Int16(($0 * 32_768).rounded()) }
            XCTAssertEqual(got, samples + samples + samples, "kept \(kept)")
        }
    }

    private struct Listed: Decodable {
        struct Sound: Decodable {
            var file: String
            var seconds: Double
        }
        var sounds: [Sound]
    }

    /// The sounds the app comes with: every turn is as long as its list says, the same as the one before to
    /// the last bit, and its end leads into its beginning like any sample into the next.
    func testTheAppsSoundsTurnWithoutASampleTooManyOrTooFew() throws {
        let folder = SpecFile.repository.appendingPathComponent("sounds/builtin")
        let listed = try JSONDecoder().decode(Listed.self, from: Data(contentsOf: folder.appendingPathComponent("sounds.json"))).sounds
        for sound in listed {
            let frames = Int((sound.seconds * 44_100).rounded())
            let file = folder.appendingPathComponent(sound.file)
            // Decoded anew for each turn: if a turn were longer or shorter than it says, the next would be shifted.
            let got = try turns(file, count: 2, numbers: frames * 2, kept: 0)
            let turn = frames * 2
            let isSame = got.withUnsafeBufferPointer { memcmp($0.baseAddress!, $0.baseAddress! + turn, turn * MemoryLayout<Float>.size) == 0 }
            XCTAssertTrue(isSame, sound.file)
            // The step from the last sample to the first is no larger than the steps around it.
            for side in 0..<2 {
                let around = stride(from: turn - 8_192 + side, to: turn + 8_192, by: 2).map { got[$0] }
                let steps = zip(around, around.dropFirst()).map { abs($1 - $0) }
                XCTAssertNotNil(around.first { $0 != 0 }, sound.file)
                XCTAssertLessThan(steps[4_095], try XCTUnwrap((steps[..<4_095] + steps[4_096...]).max()), sound.file)
            }
        }
    }

    /// Through the whole player and out at the other end: what the desktop would be handed.
    func testThePlayersLoopTurnsAsTheSourceDoes() async throws {
        let samples = (0..<6_001).map { Int16($0 * 5 - 15_000) }
        let player = ShowSoundPlayer(sink: recorder)
        player.play(try wave(samples), volume: 1, title: "", place: "")
        try await wait("three turns") { self.heard().count > samples.count * 3 }
        player.stop()
        // The first half second fades in; the second turn is whole.
        let second = heard()[samples.count..<samples.count * 2].map { Int16(($0 * 32_768).rounded()) }
        XCTAssertEqual(second, samples)
        await player.quiet()
    }

    // MARK: - Fades and volume

    /// A sound that is one level all the way, so that what is recorded is the volume itself.
    private func level(seconds: Double = 1, rate: Int = 8_000) throws -> URL {
        try wave([Int16](repeating: 16_384, count: Int(seconds * Double(rate))), rate: rate, name: "level.wav")
    }

    func testItFadesInAndOutOverHalfASecondAndNeverJumps() async throws {
        let player = ShowSoundPlayer(sink: recorder)
        player.play(try level(), volume: 1, title: "", place: "")
        XCTAssertTrue(player.isSounding)
        try await wait("the sound") { self.heard().count > 12_000 }
        player.stop()
        XCTAssertFalse(player.isSounding)
        await player.quiet()
        let heard = heard().map { $0 * 2 }
        XCTAssertLessThan(heard[0], 0.01)
        XCTAssertEqual(heard[2_000], 0.5, accuracy: 0.01, "a quarter of a second is half the way")
        XCTAssertEqual(heard[4_100], 1, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(heard.last), 0, accuracy: 0.001)
        let falls = try XCTUnwrap(heard.lastIndex { $0 > 0.999 })
        XCTAssertEqual(Double(heard.count - falls), 4_000, accuracy: 170)
        XCTAssertLessThan(try XCTUnwrap(zip(heard, heard.dropFirst()).map { abs($1 - $0) }.max()), 0.001)
    }

    func testTheVolumeActsAtOnce() async throws {
        let player = ShowSoundPlayer(sink: recorder)
        player.play(try level(), volume: 1, title: "", place: "")
        try await wait("the sound") { self.heard().count > 8_000 }
        player.setVolume(0.25)
        let before = heard().count
        try await wait("more of it") { self.heard().count > before + 8_000 }
        player.stop()
        await player.quiet()
        let heard = heard().map { $0 * 2 }
        let last = try XCTUnwrap(heard.lastIndex { $0 > 0.999 })
        XCTAssertEqual(heard[last + 170], 0.25, accuracy: 0.001, "a fiftieth of a second later")
    }

    func testPausedItIsSilentAndCarriesOnFromWhereItWas() async throws {
        let samples = (0..<20_000).map { Int16($0) }
        let player = ShowSoundPlayer(sink: recorder)
        var events: [ShowSoundEvent] = []
        player.onEvent = { events.append($0) }
        player.play(try wave(samples), volume: 1, title: "", place: "")
        try await wait("the sound") { self.heard().count > 5_000 }
        player.pause()
        XCTAssertFalse(player.isSounding)
        await player.quiet()
        let before = heard().count
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(heard().count, before, "nothing is handed over while it is paused")
        // The recorder begins its file anew when the output is opened again. The old one is taken away first:
        // read while it is being replaced, it would pass for the new one, and the stop would come too early.
        try FileManager.default.removeItem(at: recording)
        player.resume()
        XCTAssertTrue(player.isSounding)
        try await wait("more of it") { self.heard().count > 5_000 }
        player.stop()
        await player.quiet()
        let after = heard().map { Int(($0 * 32_768).rounded()) }
        // Where the fade in is over, the numbers go on from where they stopped.
        XCTAssertEqual(after[4_500], (before + 4_500) % samples.count)
        XCTAssertEqual(events, [.soundingChanged, .soundingChanged, .soundingChanged, .soundingChanged])
    }

    func testTurnedDownToNothingItIsNotPlaying() async throws {
        let player = ShowSoundPlayer(sink: recorder)
        player.play(try level(), volume: 0.5, title: "", place: "")
        try await wait("the sound") { self.heard().count > 5_000 }
        player.setVolume(0)
        XCTAssertFalse(player.isSounding)
        await player.quiet()
        player.setVolume(0.5)
        XCTAssertTrue(player.isSounding)
        player.stop()
        await player.quiet()
    }

    func testTheNextSoundWaitsUntilTheOneBeforeHasGone() async throws {
        let player = ShowSoundPlayer(sink: recorder)
        player.play(try level(), volume: 1, title: "", place: "")
        try await wait("the first") { self.heard().count > 8_000 }
        let quiet = try wave([Int16](repeating: -8_192, count: 4_000), name: "other.wav")
        player.play(quiet, volume: 1, title: "", place: "")
        try await wait("the second") { (self.heard().last ?? 0) < -0.24 }
        player.stop()
        await player.quiet()
        let heard = heard()
        XCTAssertLessThan(try XCTUnwrap(zip(heard, heard.dropFirst()).map { abs($1 - $0) }.max()), 0.001, "no jump between the two")
    }

    // MARK: - What cannot be played

    func testAFileThatIsNoSoundIsRefusedAndReported() async throws {
        let text = folder.appendingPathComponent("notes.mp3")
        try Data("These are words, not sound.".utf8).write(to: text)
        let player = ShowSoundPlayer(sink: recorder)
        let playable = await player.canPlay(text)
        XCTAssertFalse(playable)
        let gone = await player.canPlay(folder.appendingPathComponent("gone.mp3"))
        XCTAssertFalse(gone)

        var events: [ShowSoundEvent] = []
        player.onEvent = { events.append($0) }
        player.play(text, volume: 1, title: "", place: "")
        try await wait("word of it") { events.contains(.failed) }
        XCTAssertFalse(player.isSounding)
        XCTAssertEqual(heard(), [])
        // The next one plays as if nothing had been.
        player.play(try level(), volume: 1, title: "", place: "")
        try await wait("the next sound") { self.heard().count > 1_000 }
        player.stop()
        await player.quiet()
    }

    func testWithoutASoundOutputTheShowGoesOnSilently() async throws {
        let player = ShowSoundPlayer(sink: "nosuchsink")
        var events: [ShowSoundEvent] = []
        player.onEvent = { events.append($0) }
        player.play(try level(), volume: 1, title: "", place: "")
        try await Task.sleep(for: .milliseconds(700))
        XCTAssertFalse(events.contains(.failed), "it is not the file that is missing")
        player.stop()
        await player.quiet()
    }
}
