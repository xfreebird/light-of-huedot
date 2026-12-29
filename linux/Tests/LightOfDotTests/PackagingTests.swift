import XCTest
@testable import LightOfDot

/// What the packages say about the app has to agree with the app: its name for the desktop, the links it
/// opens and its version. These read the files under linux/data and linux/packaging as they are in the
/// repository.
final class PackagingTests: XCTestCase {
    private let linux = SpecFile.repository.appendingPathComponent("linux")

    private func text(_ path: String) throws -> String {
        try String(contentsOf: linux.appendingPathComponent(path), encoding: .utf8)
    }

    /// The lines of a desktop file as keys and values.
    private func desktopEntry() throws -> [String: String] {
        var entry: [String: String] = [:]
        for line in try text("data/\(App.identifier).desktop").split(separator: "\n") {
            guard let equals = line.firstIndex(of: "=") else { continue }
            entry[String(line[..<equals])] = String(line[line.index(after: equals)...])
        }
        return entry
    }

    func testTheDesktopFileStartsTheAppAndHandsItShowLinks() throws {
        let entry = try desktopEntry()
        XCTAssertEqual(entry["Name"], "Light of Huedot")
        XCTAssertEqual(entry["Icon"], App.identifier)
        // %u: a link that was pressed is handed over as an argument.
        XCTAssertEqual(entry["Exec"], "lightofhuedot %u")
        // The scheme is the one the shared links are written with.
        let scheme = try XCTUnwrap(ShowLink.appPrefix.components(separatedBy: "://").first)
        XCTAssertEqual(entry["MimeType"], "x-scheme-handler/\(scheme);")
    }

    func testTheVersionTheAppShowsIsTheNewestReleaseInTheMetainfo() throws {
        let metainfo = try text("data/\(App.identifier).metainfo.xml")
        XCTAssertTrue(metainfo.contains("<id>\(App.identifier)</id>"))
        XCTAssertTrue(metainfo.contains("<launchable type=\"desktop-id\">\(App.identifier).desktop</launchable>"))
        let marker = "<release version=\""
        let start = try XCTUnwrap(metainfo.range(of: marker)).upperBound
        let version = metainfo[start...].prefix { $0 != "\"" }
        XCTAssertEqual(String(version), AppVersion.current)
    }

    func testThePackagesNameTheLicenceTheRepositoryHas() throws {
        let licence = try String(contentsOf: SpecFile.repository.appendingPathComponent("LICENSE"), encoding: .utf8)
        XCTAssertTrue(licence.hasPrefix("MIT License"))
        XCTAssertTrue(try text("data/\(App.identifier).metainfo.xml").contains("<project_license>MIT</project_license>"))
        XCTAssertTrue(try text("packaging/rpm/lightofhuedot.spec").contains("\nLicense:        MIT\n"))
        // Debian's name for the MIT licence is Expat, and its copyright file carries the text.
        let copyright = try text("packaging/debian/copyright")
        XCTAssertTrue(copyright.contains("\nLicense: Expat\n"))
        XCTAssertTrue(copyright.contains("Permission is hereby granted, free of charge"))
        XCTAssertTrue(try text("packaging/install.sh").contains("share/licenses/lightofhuedot/LICENSE"))
    }

    func testThereIsAnIconAtEverySizeTheScriptMakes() throws {
        for size in [32, 48, 64, 128, 256, 512] {
            let icon = linux.appendingPathComponent("data/icons/hicolor/\(size)x\(size)/apps/\(App.identifier).png")
            let data = try Data(contentsOf: icon)
            // A PNG says its width and height right after its first header.
            XCTAssertEqual([UInt8](data.prefix(8)), [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A], "\(size)")
            let width = data[16..<20].reduce(0) { $0 << 8 | Int($1) }
            let height = data[20..<24].reduce(0) { $0 << 8 | Int($1) }
            XCTAssertEqual([width, height], [size, size])
        }
    }

    func testEveryPackageHasTheSoundsOfTheBuiltInShows() throws {
        // One script puts the files in place for all of them, beside the program, where the app looks.
        let install = try text("packaging/install.sh")
        XCTAssertTrue(install.contains("\"$root/share/lightofhuedot/sounds/$(basename \"$sound\")\""))
        XCTAssertEqual(
            InstalledFiles.sounds(besideProgram: URL(fileURLWithPath: "/usr/bin/lightofhuedot")).path, "/usr/share/lightofhuedot/sounds"
        )
        XCTAssertTrue(try text("packaging/rpm/lightofhuedot.spec").contains("\n%{_datadir}/lightofhuedot/\n"))
        // And something that can decode them.
        XCTAssertTrue(try text("packaging/debian/control").contains("gstreamer1.0-plugins-good"))
        XCTAssertTrue(try text("packaging/rpm/lightofhuedot.spec").contains("\nRequires:       gstreamer1-plugins-good"))
        for sound in BuiltInSounds.all {
            XCTAssertNotNil(sound.url, sound.file)
        }
    }

    func testTheFlatpakAsksForWhatTheAppNeedsAndNothingOfThePersonsFiles() throws {
        let manifest = try text("flatpak/\(App.identifier).yml")
        XCTAssertTrue(manifest.contains("id: \(App.identifier)\n"))
        XCTAssertTrue(manifest.contains("command: lightofhuedot\n"))
        // The last one: to hand the shows over before the computer sleeps.
        for needed in ["--share=network", "--system-talk-name=org.freedesktop.login1", "--talk-name=org.freedesktop.secrets", "--socket=pulseaudio", "--socket=wayland"] {
            XCTAssertTrue(manifest.contains("- \(needed)\n"), needed)
        }
        XCTAssertFalse(manifest.contains("--filesystem"), "settings and shows are in the app's own folders")
    }
}
