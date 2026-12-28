import SwiftUI
import XCTest
@testable import LightOfDot

/// The tint and the texts have to be readable in the light and in the dark appearance. These measure the
/// colours the way WCAG 2 does; 4.5 to 1 is what it asks of text.
final class ThemeTests: XCTestCase {
    private let palettes: [(name: String, palette: ThemePalette)] = [("light", .light), ("dark", .dark)]
    private let textMinimum = 4.5

    private func surfaces(of palette: ThemePalette) -> [(name: String, colour: RGB)] {
        [("background", palette.background), ("surface", palette.surface), ("raised surface", palette.surfaceRaised)]
    }

    /// Liquid Glass came with the systems numbered 26, and a Vision Pro has a glass of its own.
    func testLiquidGlassIsUsedFromTheSystemsThatHaveIt() {
        let major = ProcessInfo.processInfo.operatingSystemVersion.majorVersion
        #if os(visionOS)
        XCTAssertFalse(LiquidGlass.isAvailable)
        #else
        XCTAssertEqual(LiquidGlass.isAvailable, major >= 26)
        #endif
    }

    func testContrastIsMeasuredTheWayWCAGDoes() {
        XCTAssertEqual(RGB.white.contrast(with: .black), 21, accuracy: 0.001)
        XCTAssertEqual(RGB.black.contrast(with: .white), 21, accuracy: 0.001)
        XCTAssertEqual(RGB.white.contrast(with: .white), 1, accuracy: 0.001)
        // The well-known borderline grey: just short of 4.5 on white.
        XCTAssertEqual(RGB(hex: 0x777777).contrast(with: .white), 4.48, accuracy: 0.01)
    }

    func testTheTintReadsOnEverySurface() {
        for (name, palette) in palettes {
            for surface in surfaces(of: palette) {
                XCTAssertGreaterThanOrEqual(
                    palette.accent.contrast(with: surface.colour), textMinimum,
                    "\(name): tint on \(surface.name)"
                )
            }
        }
    }

    func testTheLabelOnAFilledButtonReads() {
        for (name, palette) in palettes {
            XCTAssertGreaterThanOrEqual(palette.onAccent.contrast(with: palette.accent), textMinimum, "\(name): Play")
            // Stop is filled with the text colour and labelled in the page's colour.
            XCTAssertGreaterThanOrEqual(palette.background.contrast(with: palette.text), textMinimum, "\(name): Stop")
        }
    }

    func testTextReadsOnEverySurface() {
        for (name, palette) in palettes {
            for surface in surfaces(of: palette) {
                XCTAssertGreaterThanOrEqual(
                    palette.text.contrast(with: surface.colour), 7,
                    "\(name): text on \(surface.name)"
                )
                XCTAssertGreaterThanOrEqual(
                    palette.secondaryText(on: surface.colour).contrast(with: surface.colour), textMinimum,
                    "\(name): quieter text on \(surface.name)"
                )
            }
        }
    }

    /// The flashing-lights notice is written in the warning colour on a wash of the same colour.
    func testTheWarningReadsOnItsOwnWash() {
        for (name, palette) in palettes {
            for backdrop in [palette.background, palette.surface] {
                let wash = backdrop.mixed(with: palette.warning, amount: 0.16)
                XCTAssertGreaterThanOrEqual(palette.warning.contrast(with: wash), textMinimum, name)
            }
        }
    }

    /// What is written on the stage keeps the dark appearance's colours, and the stage is dark in both.
    func testTheStageIsReadableInBothAppearances() {
        for stage in [RGB(hex: 0x0B0D17), RGB(hex: 0x05060B)] {
            XCTAssertGreaterThanOrEqual(ThemePalette.dark.accent.contrast(with: stage), textMinimum)
            XCTAssertGreaterThanOrEqual(
                ThemePalette.dark.secondaryText(on: stage).contrast(with: stage), textMinimum
            )
        }
    }

    // MARK: - The setting

    func testAppearanceFollowsTheDeviceUntilChosen() throws {
        let suite = "appearance-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let storage = Storage(defaults: defaults)

        XCTAssertEqual(storage.appearance, .system)
        storage.appearance = .light
        XCTAssertEqual(storage.appearance, .light)
        // Kept as the plain word, so it can be set from the command line.
        XCTAssertEqual(defaults.string(forKey: "appearance"), "light")
        XCTAssertEqual(Storage(defaults: defaults).appearance, .light)
    }

    func testAnUnknownWordCountsAsFollowingTheDevice() throws {
        let suite = "appearance-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set("sepia", forKey: "appearance")
        XCTAssertEqual(Storage(defaults: defaults).appearance, .system)
    }

    func testAppearanceNamesItsColourScheme() {
        XCTAssertNil(Appearance.system.colorScheme)
        XCTAssertEqual(Appearance.light.colorScheme, .light)
        XCTAssertEqual(Appearance.dark.colorScheme, .dark)
        XCTAssertEqual(Appearance.allCases.map(\.rawValue), ["system", "light", "dark"])
        XCTAssertEqual(Appearance.allCases.map(\.title), ["System", "Light", "Dark"])
    }
}
