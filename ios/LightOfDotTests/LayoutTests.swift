import XCTest
@testable import LightOfDot

final class LayoutTests: XCTestCase {
    private func space(_ width: CGFloat, _ height: CGFloat, fold: Fold? = nil) -> ScreenSpace {
        ScreenSpace(size: CGSize(width: width, height: height), fold: fold)
    }

    /// A fold from top to bottom, as on an iPhone Duo opened like a book.
    private func upright(at x: CGFloat, width: CGFloat = 8, active: Bool = false) -> Fold {
        Fold(frame: CGRect(x: x - width / 2, y: 0, width: width, height: 560), isActive: active)
    }

    /// A fold from side to side, as on an iPhone Duo turned a quarter.
    private func level(at y: CGFloat, height: CGFloat = 8, active: Bool) -> Fold {
        Fold(frame: CGRect(x: 0, y: y - height / 2, width: 669, height: height), isActive: active)
    }

    // MARK: - Width alone

    func testAPhoneGetsOneColumn() {
        XCTAssertEqual(Layout.arrangement(for: space(375, 600)), .single)
        XCTAssertEqual(Layout.arrangement(for: space(402, 760)), .single)
        XCTAssertEqual(Layout.arrangement(for: space(440, 850)), .single)
    }

    func testAPhoneOnItsSideGetsTwoPanes() {
        XCTAssertEqual(Layout.arrangement(for: space(874, 340)), .sideBySide(leading: 459, gap: 24))
    }

    func testAnIPadGetsTwoPanesWithTheControlsInTheNarrowerOne() {
        XCTAssertEqual(Layout.arrangement(for: space(1024, 700)), .sideBySide(leading: 576, gap: 24))
        XCTAssertEqual(Layout.arrangement(for: space(820, 1000)), .sideBySide(leading: 428, gap: 24))
        XCTAssertEqual(Layout.arrangement(for: space(1366, 900)), .sideBySide(leading: 918, gap: 24))
    }

    func testANarrowIPadWindowGetsOneColumn() {
        XCTAssertEqual(Layout.arrangement(for: space(744, 1000)), .single)
        XCTAssertEqual(Layout.arrangement(for: space(507, 900)), .single, "half of an iPad in Split View")
    }

    func testTheSidePaneNarrowsInATightWindowButNotBelowItsMinimum() {
        XCTAssertEqual(Layout.sidePaneWidth(for: 760), 320)
        XCTAssertEqual(Layout.sidePaneWidth(for: 900), 378)
        XCTAssertEqual(Layout.sidePaneWidth(for: 1200), 400)
    }

    // MARK: - iPhone Duo

    func testTheOuterDisplayOfAnIPhoneDuoGetsOneColumn() {
        XCTAssertEqual(Layout.arrangement(for: space(466, 560)), .single)
        XCTAssertEqual(Layout.arrangement(for: space(678, 380)), .single, "on its side")
    }

    func testTheOpenDisplayGetsTwoPanesEvenWhenNoFoldIsReported() {
        XCTAssertEqual(Layout.arrangement(for: space(951, 560)), .sideBySide(leading: 504, gap: 24))
    }

    func testThePanesMeetAtTheFoldOfAnOpenDisplay() {
        XCTAssertEqual(
            Layout.arrangement(for: space(951, 560, fold: upright(at: 475.5))),
            .sideBySide(leading: 463.5, gap: 24)
        )
        XCTAssertEqual(
            Layout.arrangement(for: space(951, 560, fold: upright(at: 475.5, active: true))),
            .sideBySide(leading: 463.5, gap: 24),
            "the same whether the display lies flat or stands half open"
        )
    }

    func testTheRoomTheSystemWantsAroundTheFoldIsKeptClear() {
        XCTAssertEqual(
            Layout.arrangement(for: space(951, 560, fold: upright(at: 475.5, width: 40))),
            .sideBySide(leading: 455.5, gap: 40)
        )
    }

    func testThePanesFollowAFoldThatIsOffCentreBecauseABarTakesOneSide() {
        // A bar of 80 points along the leading side moves the fold that far towards it.
        XCTAssertEqual(
            Layout.arrangement(for: space(871, 620, fold: upright(at: 395.5))),
            .sideBySide(leading: 383.5, gap: 24)
        )
    }

    func testADeviceStandingHalfOpenGetsOnePaneOnEachHalf() {
        XCTAssertEqual(
            Layout.arrangement(for: space(669, 851, fold: level(at: 375, active: true))),
            .stacked(top: 363, gap: 24)
        )
    }

    func testAFoldFromSideToSideDividesNothingWhileTheDisplayLiesFlat() {
        XCTAssertEqual(Layout.arrangement(for: space(669, 851, fold: level(at: 375, active: false))), .single)
    }

    func testAFoldThatLeavesTooLittleRoomOnOneSideIsIgnored() {
        XCTAssertEqual(
            Layout.arrangement(for: space(900, 560, fold: upright(at: 104))),
            .sideBySide(leading: 474, gap: 24),
            "falls back to the width"
        )
        XCTAssertEqual(Layout.arrangement(for: space(669, 500, fold: level(at: 304, active: true))), .single)
        XCTAssertEqual(Layout.arrangement(for: space(466, 560, fold: upright(at: 233))), .single)
    }

    func testAnEmptyFoldIsIgnored() {
        XCTAssertEqual(Layout.arrangement(for: space(402, 760, fold: Fold(frame: .zero, isActive: true))), .single)
        XCTAssertEqual(
            Layout.arrangement(for: space(1024, 700, fold: Fold(frame: .zero, isActive: true))),
            .sideBySide(leading: 576, gap: 24)
        )
    }

    // MARK: - Cards and dots

    func testWideWindowsGetWiderCards() {
        XCTAssertEqual(Layout.cardMinimum(for: 402), 156)
        XCTAssertEqual(Layout.cardMinimum(for: 951), 180)
    }

    func testDotsGrowOnlyInARoomyPane() {
        XCTAssertEqual(Layout.dotScale(forPaneWidth: 439), 1)
        XCTAssertEqual(Layout.dotScale(forPaneWidth: 552), 1.5)
    }
}
