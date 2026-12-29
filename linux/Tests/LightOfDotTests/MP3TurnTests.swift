import XCTest
@testable import LightOfDot

/// Where the sound of an MP3 begins and ends, as its encoder wrote it down.
final class MP3TurnTests: XCTestCase {
    private struct Listed: Decodable {
        struct Sound: Decodable {
            var file: String
            var seconds: Double
        }
        var sounds: [Sound]
    }

    private let folder = SpecFile.repository.appendingPathComponent("sounds/builtin")

    func testEverySoundOfTheAppSaysItsLengthToTheSample() throws {
        let listed = try JSONDecoder().decode(Listed.self, from: Data(contentsOf: folder.appendingPathComponent("sounds.json"))).sounds
        XCTAssertEqual(listed.count, 16)
        for sound in listed {
            let turn = try XCTUnwrap(MP3Turn(file: folder.appendingPathComponent(sound.file)), sound.file)
            XCTAssertEqual(turn.count, Int((sound.seconds * 44_100).rounded()), sound.file)
            XCTAssertGreaterThan(turn.skip, 529, sound.file)
        }
    }

    func testATagWithTheTitleInFrontIsPassedOver() throws {
        let plain = folder.appendingPathComponent("zen.mp3")
        let turn = try XCTUnwrap(MP3Turn(file: plain))
        // ID3v2.4 with 300 bytes in it, whose size is written seven bits to the byte.
        var tagged = Data("ID3".utf8) + Data([4, 0, 0, 0, 0, 2, 44]) + Data(repeating: 0, count: 300)
        tagged += try Data(contentsOf: plain)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("tagged-\(UUID().uuidString).mp3")
        try tagged.write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let same = try XCTUnwrap(MP3Turn(file: file))
        XCTAssertEqual(same.from, turn.from + 310)
        XCTAssertEqual(same.skip, turn.skip)
        XCTAssertEqual(same.count, turn.count)
    }

    func testAFileThatDoesNotSayItIsPlayedAsItIs() throws {
        XCTAssertNil(MP3Turn(frame: [], at: 0))
        XCTAssertNil(MP3Turn(frame: Array("RIFF....WAVEfmt ".utf8), at: 0))
        // A frame of sound: the encoder wrote nothing in front.
        XCTAssertNil(MP3Turn(frame: [0xFF, 0xFB, 0x90, 0x64] + [UInt8](repeating: 0, count: 600), at: 0))
        XCTAssertNil(MP3Turn(file: URL(fileURLWithPath: "/nowhere.mp3")))
        // Cut off within the encoder's frame.
        let head = [UInt8](try Data(contentsOf: folder.appendingPathComponent("zen.mp3")).prefix(60))
        XCTAssertNil(MP3Turn(frame: head, at: 0))
    }
}
