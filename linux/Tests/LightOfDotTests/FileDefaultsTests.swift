import XCTest
@testable import LightOfDot

/// What the app remembers is two files a person can read. These tests use a folder of their own.
final class FileDefaultsTests: XCTestCase {
    private var folder: URL!
    private var settings: URL { folder.appendingPathComponent("config/lightofhuedot/settings.json") }
    private var shows: URL { folder.appendingPathComponent("data/lightofhuedot/shows.json") }

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("lightofhuedot-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    private func storage(arguments: [String: String] = [:]) -> Storage {
        Storage(defaults: FileDefaults(settings: settings, shows: shows, arguments: arguments))
    }

    private func json(_ file: URL) throws -> Any {
        try JSONSerialization.jsonObject(with: Data(contentsOf: file))
    }

    func testTheFilesAreWhereTheDesktopRulesPutThem() {
        let given = FileDefaults.standardFiles(environment: ["HOME": "/home/someone", "XDG_CONFIG_HOME": "/cfg", "XDG_DATA_HOME": "/data"])
        XCTAssertEqual(given.settings.path, "/cfg/lightofhuedot/settings.json")
        XCTAssertEqual(given.shows.path, "/data/lightofhuedot/shows.json")
        XCTAssertEqual(given.sounds.path, "/data/lightofhuedot/Sounds")

        let usual = FileDefaults.standardFiles(environment: ["HOME": "/home/someone"])
        XCTAssertEqual(usual.settings.path, "/home/someone/.config/lightofhuedot/settings.json")
        XCTAssertEqual(usual.shows.path, "/home/someone/.local/share/lightofhuedot/shows.json")
        XCTAssertEqual(usual.sounds.path, "/home/someone/.local/share/lightofhuedot/Sounds")
        XCTAssertEqual(usual.handedOver.path, "/home/someone/.local/state/lightofhuedot/handed-over.json")

        // A path that does not start at the root is to be ignored.
        let relative = FileDefaults.standardFiles(environment: ["HOME": "/home/someone", "XDG_CONFIG_HOME": "cfg", "XDG_DATA_HOME": ""])
        XCTAssertEqual(relative.settings.path, "/home/someone/.config/lightofhuedot/settings.json")
        XCTAssertEqual(relative.shows.path, "/home/someone/.local/share/lightofhuedot/shows.json")
    }

    func testNothingIsWrittenUntilSomethingIsSet() {
        let fresh = storage()
        XCTAssertNil(fresh.bridge)
        XCTAssertFalse(fresh.isDemo)
        XCTAssertEqual(fresh.appearance, .system)
        XCTAssertEqual(fresh.customShows, [])
        // What is on until the person turns it off.
        XCTAssertTrue(fresh.restoreOnStop)
        XCTAssertTrue(fresh.keepAwake)
        XCTAssertFalse(FileManager.default.fileExists(atPath: settings.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: shows.path))
    }

    func testWhatWasDecidedAboutPlacesAndSoundsIsThereAtTheNextStart() throws {
        do {
            let first = storage()
            XCTAssertTrue(first.carriesOn)
            XCTAssertTrue(first.playsSounds)
            first.carriesOn = false
            first.playsSounds = false
            first.refusedBridges = ["001788fffe1a2b3c", "001788fffe000001"]
            first.builtInSounds = ["zen": BuiltInSoundSetting(isOff: true, volume: 0.5)]
        }
        let second = storage()
        XCTAssertFalse(second.carriesOn)
        XCTAssertFalse(second.playsSounds)
        XCTAssertEqual(second.refusedBridges, ["001788fffe1a2b3c", "001788fffe000001"])
        XCTAssertEqual(second.builtInSounds, ["zen": BuiltInSoundSetting(isOff: true, volume: 0.5)])
        second.refusedBridges = []
        XCTAssertEqual(storage().refusedBridges, [])
    }

    func testWhatIsSetIsThereAtTheNextStart() throws {
        let bridge = PairedBridge(id: "001788fffe1a2b3c", host: "192.0.2.20", name: "Hue Bridge", fingerprint: String(repeating: "ab", count: 32))
        let show = CustomShow(id: CustomShow.idPrefix + "one", name: "Evening", steps: CustomShow.starterSteps)
        do {
            let first = storage()
            first.bridge = bridge
            first.selectedGroupID = "room-1"
            first.appearance = .dark
            first.restoreOnStop = false
            first.tunings = ["aurora": ShowTuning(speed: 1.5, brightness: 0.4)]
            first.customShows = [show]
        }

        let second = storage()
        XCTAssertEqual(second.bridge, bridge)
        XCTAssertEqual(second.selectedGroupID, "room-1")
        XCTAssertEqual(second.appearance, .dark)
        XCTAssertFalse(second.restoreOnStop)
        XCTAssertTrue(second.keepAwake)
        XCTAssertEqual(second.tunings, ["aurora": ShowTuning(speed: 1.5, brightness: 0.4)])
        XCTAssertEqual(second.customShows, [show])
    }

    func testTheFilesArePlainJSONAPersonCanRead() throws {
        let storage = storage()
        storage.bridge = PairedBridge(id: "001788fffe1a2b3c", host: "192.0.2.20", name: "Hue Bridge", fingerprint: "ab")
        storage.appearance = .light
        storage.keepAwake = false
        storage.customShows = [CustomShow(id: CustomShow.idPrefix + "one", name: "Evening", steps: CustomShow.starterSteps)]

        let written = try XCTUnwrap(json(settings) as? [String: Any])
        // The bridge is an object in the file, not bytes in a string.
        XCTAssertEqual((written["bridge"] as? [String: Any])?["host"] as? String, "192.0.2.20")
        XCTAssertEqual(written["appearance"] as? String, "light")
        XCTAssertEqual(written["keepAwake"] as? Bool, false)
        XCTAssertNil(written["customShows"], "the shows have a file of their own")

        let list = try XCTUnwrap(json(shows) as? [[String: Any]])
        XCTAssertEqual(list.count, 1)
        XCTAssertEqual(list.first?["name"] as? String, "Evening")
    }

    func testOnlyThePersonCanOpenTheFolder() throws {
        let storage = storage()
        storage.appearance = .dark
        let attributes = try FileManager.default.attributesOfItem(atPath: settings.deletingLastPathComponent().path)
        XCTAssertEqual((attributes[.posixPermissions] as? NSNumber)?.intValue, 0o700)
    }

    func testTakingSomethingAwayTakesItOutOfTheFile() throws {
        let storage = storage()
        storage.bridge = PairedBridge(id: "001788fffe1a2b3c", host: "192.0.2.20", name: "Hue Bridge", fingerprint: "ab")
        storage.selectedGroupID = "room-1"
        storage.bridge = nil
        storage.selectedGroupID = nil
        XCTAssertEqual(try XCTUnwrap(json(settings) as? [String: Any]).keys.sorted(), [])
        XCTAssertNil(self.storage().bridge)
    }

    func testStartArgumentsWinForOneRunAndAreNeverWritten() throws {
        do {
            let stored = storage()
            stored.appearance = .light
        }
        let run = storage(arguments: ["appearance": "dark", "demo": "YES", "storeshots": "YES"])
        XCTAssertEqual(run.appearance, .dark)
        XCTAssertTrue(run.isDemo)
        // Something else set during that run is written; the arguments are not.
        run.keepAwake = false
        let written = try XCTUnwrap(json(settings) as? [String: Any])
        XCTAssertEqual(written["appearance"] as? String, "light")
        XCTAssertNil(written["demo"])
        XCTAssertNil(written["storeshots"])
        XCTAssertEqual(written["keepAwake"] as? Bool, false)

        let next = storage()
        XCTAssertEqual(next.appearance, .light)
        XCTAssertFalse(next.isDemo)
    }

    func testWithoutFilesNothingLeavesTheMemory() {
        let memory = Storage(defaults: FileDefaults(settings: nil, shows: nil, arguments: ["demo": "YES"]))
        memory.appearance = .dark
        memory.customShows = [CustomShow(id: CustomShow.idPrefix + "one", name: "Evening", steps: CustomShow.starterSteps)]
        XCTAssertEqual(memory.appearance, .dark)
        XCTAssertEqual(memory.customShows.count, 1)
        XCTAssertTrue(memory.isDemo)
        XCTAssertEqual((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [], [])
    }

    func testAFileThatIsNotOursIsReadAsEmptyAndReplacedWhenSomethingIsSet() throws {
        try FileManager.default.createDirectory(at: settings.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: shows.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("not json at all".utf8).write(to: settings)
        try Data(#"{"a":"list was expected"}"#.utf8).write(to: shows)

        let storage = storage()
        XCTAssertNil(storage.bridge)
        XCTAssertEqual(storage.customShows, [])
        storage.appearance = .dark
        XCTAssertEqual(try XCTUnwrap(json(settings) as? [String: Any])["appearance"] as? String, "dark")
    }
}
