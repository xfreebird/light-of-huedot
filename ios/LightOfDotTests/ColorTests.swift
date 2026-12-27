import XCTest
@testable import LightOfDot

final class ColorTests: XCTestCase {
    func testWhiteMapsToTheD65WhitePoint() {
        let xy = RGB.white.xy
        XCTAssertEqual(xy.x, 0.3127, accuracy: 0.001)
        XCTAssertEqual(xy.y, 0.3290, accuracy: 0.001)
    }

    func testPrimariesMapToTheirChromaticities() {
        let red = RGB(hex: 0xFF0000).xy
        XCTAssertEqual(red.x, 0.640, accuracy: 0.001)
        XCTAssertEqual(red.y, 0.330, accuracy: 0.001)

        let blue = RGB(hex: 0x0000FF).xy
        XCTAssertEqual(blue.x, 0.150, accuracy: 0.001)
        XCTAssertEqual(blue.y, 0.060, accuracy: 0.001)
    }

    func testBlackFallsBackToTheWhitePoint() {
        XCTAssertEqual(RGB.black.xy, XYPoint(x: 0.3127, y: 0.3290))
    }

    func testHexInitialiserReadsEachChannel() {
        let color = RGB(hex: 0xFF8000)
        XCTAssertEqual(color.r, 1, accuracy: 1e-9)
        XCTAssertEqual(color.g, 128.0 / 255.0, accuracy: 1e-9)
        XCTAssertEqual(color.b, 0, accuracy: 1e-9)
    }

    func testMirekRunsFromCoolForBlueToWarmForRed() {
        XCTAssertEqual(RGB(hex: 0x0000FF).mirek(min: 153, max: 500), 153)
        XCTAssertEqual(RGB(hex: 0xFF0000).mirek(min: 153, max: 500), 500)
        XCTAssertEqual(RGB.white.mirek(min: 153, max: 500), 327)
    }

    func testPaletteSamplingInterpolatesAndWrapsAround() {
        let red = RGB(hex: 0xFF0000), green = RGB(hex: 0x00FF00), blue = RGB(hex: 0x0000FF)
        let palette = [red, green, blue]

        assertClose(Palette.sample(palette, at: 0), red)
        assertClose(Palette.sample(palette, at: 1.0 / 3.0), green)
        assertClose(Palette.sample(palette, at: 1.0 / 6.0), RGB(r: 0.5, g: 0.5, b: 0))
        // The last colour blends back into the first one.
        assertClose(Palette.sample(palette, at: 5.0 / 6.0), RGB(r: 0.5, g: 0, b: 0.5))
        assertClose(Palette.sample(palette, at: 1), red)
        assertClose(Palette.sample(palette, at: 2.5), Palette.sample(palette, at: 0.5))
        assertClose(Palette.sample(palette, at: -1.0 / 3.0), blue)
    }

    func testPaletteSamplingHandlesTinyPalettes() {
        XCTAssertEqual(Palette.sample([], at: 0.4), .white)
        XCTAssertEqual(Palette.sample([RGB(hex: 0x123456)], at: 0.9), RGB(hex: 0x123456))
    }

    private func assertClose(_ actual: RGB, _ expected: RGB, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(actual.r, expected.r, accuracy: 1e-6, file: file, line: line)
        XCTAssertEqual(actual.g, expected.g, accuracy: 1e-6, file: file, line: line)
        XCTAssertEqual(actual.b, expected.b, accuracy: 1e-6, file: file, line: line)
    }
}
