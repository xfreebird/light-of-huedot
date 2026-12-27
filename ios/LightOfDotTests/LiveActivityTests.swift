import XCTest
@testable import LightOfDot

final class LiveActivityTests: XCTestCase {
    #if os(iOS)
    func testColoursAreSentAsHex() {
        XCTAssertEqual(ShowActivityController.hex(RGB(r: 1, g: 0, b: 0)), 0xFF0000)
        XCTAssertEqual(ShowActivityController.hex(RGB(r: 0, g: 0.5, b: 1)), 0x0080FF)
        XCTAssertEqual(ShowActivityController.hex(RGB(r: 2, g: -1, b: 0)), 0xFF0000, "values outside 0...1 are brought inside")
    }

    func testStateCarriesWhatIsPlaying() {
        let started = Date(timeIntervalSince1970: 1_000)
        let status = PlaybackStatus(
            showID: "aurora",
            showName: "Aurora",
            colors: [RGB(hex: 0x00E5A0), RGB(hex: 0x7C4DFF)],
            place: "Office",
            lightCount: 3,
            isPaused: true,
            startedAt: started
        )
        let state = ShowActivityController.state(for: status)
        XCTAssertEqual(state.showID, "aurora")
        XCTAssertEqual(state.showName, "Aurora")
        XCTAssertEqual(state.colors, [0x00E5A0, 0x7C4DFF])
        XCTAssertEqual(state.place, "Office")
        XCTAssertEqual(state.lightCount, 3)
        XCTAssertTrue(state.isPaused)
        XCTAssertEqual(state.startedAt, started)
    }
    #endif

    func testShowLinksRoundTrip() throws {
        let url = try XCTUnwrap(DeepLink.show(id: "custom-1a2b"))
        XCTAssertEqual(url.absoluteString, "lightofhuedot://show/custom-1a2b")
        XCTAssertEqual(DeepLink.showID(from: url), "custom-1a2b")
    }

    func testOtherLinksAreNotShows() throws {
        XCTAssertNil(DeepLink.showID(from: try XCTUnwrap(URL(string: "lightofhuedot://play/aurora"))), "a link never starts a show")
        XCTAssertNil(DeepLink.showID(from: try XCTUnwrap(URL(string: "lightofhuedot://show/"))))
        XCTAssertNil(DeepLink.showID(from: try XCTUnwrap(URL(string: "https://example.com/show/aurora"))))
        XCTAssertEqual(DeepLink.showID(from: try XCTUnwrap(URL(string: "LIGHTOFHUEDOT://SHOW/aurora"))), "aurora")
    }

    @MainActor
    func testModelReportsPlaybackFromStartToStop() async {
        let model = AppModel(storage: Storage(defaults: UserDefaults(suiteName: "live-\(UUID().uuidString)")!))
        model.enterDemo()
        var reports: [PlaybackStatus?] = []
        model.onPlaybackChanged = { reports.append($0) }

        XCTAssertNil(model.playback)
        _ = await model.play(showID: "aurora")
        XCTAssertEqual(reports.count, 1)
        XCTAssertEqual(reports.last??.showID, "aurora")
        XCTAssertEqual(reports.last??.isPaused, false)
        XCTAssertNil(reports.last??.place, "demo mode has no room")
        XCTAssertEqual(reports.last??.lightCount, AppModel.demoDotCount)

        model.setForeground(false)
        XCTAssertEqual(reports.last??.isPaused, true)
        model.setForeground(true)
        XCTAssertEqual(reports.last??.isPaused, false)

        model.stopShow()
        XCTAssertEqual(reports.count, 4)
        XCTAssertNil(reports.last ?? nil)
        model.stopShow()
        XCTAssertEqual(reports.count, 4, "stopping when nothing plays reports nothing")
    }
}
