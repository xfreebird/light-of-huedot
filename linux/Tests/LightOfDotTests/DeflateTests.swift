import XCTest
@testable import LightOfDot

/// A show travels in a link packed with raw DEFLATE. Apple's systems pack with the Compression framework,
/// Linux with zlib; what one packs the other must read, which the shared vectors check. These are about the
/// edges of the Linux side.
final class DeflateTests: XCTestCase {
    func testWhatIsPackedComesBackTheSame() throws {
        let texts = ["", "a", String(repeating: "light ", count: 500), #"{"n":"Evening","s":[[4000,1500,[[0.08,0.9,0.8]]]]}"#]
        for text in texts {
            let packed = try XCTUnwrap(Deflate.pack(Data(text.utf8)), text)
            XCTAssertEqual(Deflate.unpack(packed, limit: 10_000), Data(text.utf8), text)
        }
    }

    func testRepetitionPacksSmall() throws {
        let raw = Data(String(repeating: "light ", count: 500).utf8)
        XCTAssertLessThan(try XCTUnwrap(Deflate.pack(raw)).count, raw.count / 20)
    }

    func testThereIsNoWrapperAroundTheStream() throws {
        // A zlib stream would start with 0x78 and a gzip file with 0x1f 0x8b; a raw stream of fixed blocks of
        // text starts with neither.
        let packed = try XCTUnwrap(Deflate.pack(Data("hello hello hello".utf8)))
        XCTAssertNotEqual(packed.first, 0x78)
        XCTAssertNotEqual(packed.first, 0x1f)
        // And a stream with zlib's wrapper is not taken for a raw one.
        XCTAssertNil(Deflate.unpack(Data([0x78, 0x9c]) + packed + Data([0, 0, 0, 0]), limit: 1_000))
    }

    func testMoreThanTheLimitIsRefusedHoweverSmallItTravels() throws {
        let raw = Data(repeating: 0x61, count: 100_000)
        let packed = try XCTUnwrap(Deflate.pack(raw))
        XCTAssertLessThan(packed.count, 1_000, "a hundred thousand of one letter pack into very little")
        XCTAssertNil(Deflate.unpack(packed, limit: 99_999))
        XCTAssertEqual(Deflate.unpack(packed, limit: 100_000), raw)
    }

    func testBrokenDataIsRefused() throws {
        XCTAssertNil(Deflate.unpack(Data(), limit: 100))
        XCTAssertNil(Deflate.unpack(Data([0xff, 0xff, 0xff, 0xff]), limit: 100))
        let packed = try XCTUnwrap(Deflate.pack(Data("a show that is cut off in the middle".utf8)))
        XCTAssertNil(Deflate.unpack(packed.dropLast(3), limit: 1_000), "a stream without its end")
        XCTAssertNil(Deflate.unpack(packed, limit: -1))
    }
}
