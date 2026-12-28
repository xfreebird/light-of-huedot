import XCTest
@testable import LightOfDot

/// The tiles of the home screen (UI/Tiles.swift): how they answer a pointer, by the numbers of
/// spec/tiles.md, and that the fields of colour behind the glass leave what is written on a tile readable.
final class TileTests: XCTestCase {
    func testATileAnswersAPointerByTheNumbersOfTheRule() {
        XCTAssertEqual(Tile.hoverScale, 1.03)
        XCTAssertEqual(Tile.pressedScale, 0.98)
        XCTAssertEqual(Tile.hoverSeconds, 0.15)
    }

    func testTilesAreGlassWhereTheSystemHasLiquidGlass() {
        XCTAssertEqual(Tile.isGlass, LiquidGlass.isAvailable)
    }

    func testTheGridKeepsTilesFurtherApartThanGlassRunsTogether() {
        // The grid's gap is 14, and a tile under a pointer grows by 3 in a hundred to each side.
        let widest = 400.0
        XCTAssertGreaterThan(14 - widest * (Tile.hoverScale - 1) / 2, Tile.blendDistance)
        XCTAssertGreaterThan(Tile.inset, 0)
        XCTAssertLessThan(Tile.inset, Theme.cornerRadius, "the picture's corners follow the glass's")
    }

    // MARK: - What is behind the glass

    func testTheFieldsHaveTheColoursOfTheShowThatPlaysOrTheAppsOwn() {
        XCTAssertEqual(TileBackdrop.colours(for: []), TileBackdrop.resting)
        XCTAssertEqual(TileBackdrop.resting.count, TileBackdrop.fields.count)
        let one = [RGB(hex: 0xFF0000)]
        XCTAssertEqual(TileBackdrop.colours(for: one), [one[0], one[0], one[0]])
        let six = (0..<6).map { RGB(hex: 0x100000 * ($0 + 1)) }
        XCTAssertEqual(TileBackdrop.colours(for: six), [six[0], six[2], six[4]], "spread over the palette")
        for show in ShowCatalog.all {
            XCTAssertEqual(TileBackdrop.colours(for: show.palette).count, TileBackdrop.fields.count, show.id)
        }
    }

    /// A field is strongest at its middle. Even there, and whatever colour a show has, the name and the
    /// line under it are readable on the page as WCAG 2 asks of text. The glass between them has the
    /// tile's own colour in it, which only brings the text and what is behind it further apart.
    func testTextIsReadableOverAFieldOfAnyColour() {
        let colours = ShowCatalog.all.flatMap(\.palette) + TileBackdrop.resting + [.white, .black]
        for (name, palette, dark) in [("light", ThemePalette.light, false), ("dark", ThemePalette.dark, true)] {
            for colour in colours {
                let field = palette.background.mixed(with: colour, amount: TileBackdrop.strength(dark: dark))
                XCTAssertGreaterThanOrEqual(palette.text.contrast(with: field), 4.5, "\(name): text over \(colour)")
                XCTAssertGreaterThanOrEqual(
                    palette.secondaryText(on: field).contrast(with: field), 4.5, "\(name): quieter text over \(colour)"
                )
            }
        }
    }
}
