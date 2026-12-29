import XCTest
@testable import LightOfDot

/// What the app does with the arguments it is started with. The ones that open a screen for a picture count
/// only in a build made for development, and only next to `--demo`, so that no argument can make the app a
/// person installed play on real lights by itself.
final class LaunchArgumentsTests: XCTestCase {
    func testWithoutArgumentsTheAppStartsAsUsualWithItsIntro() {
        for development in [true, false] {
            let arguments = LaunchArguments([], development: development)
            XCTAssertFalse(arguments.demo)
            XCTAssertEqual(arguments.storage, [:])
            XCTAssertEqual(arguments.links, [])
            XCTAssertEqual(arguments.intro(opensWithLink: false), .plays)
        }
    }

    func testDemoModeAndNoIntroAreForEveryBuild() {
        let arguments = LaunchArguments(["--demo", "--no-intro"], development: false)
        XCTAssertTrue(arguments.demo)
        XCTAssertEqual(arguments.storage, ["demo": "YES"])
        XCTAssertEqual(arguments.intro(opensWithLink: false), .none)
    }

    func testAnythingWithoutADashIsALink() {
        let arguments = LaunchArguments(["lightofhuedot://import/1abc", "--gapplication-service", "https://example.com/x"], development: false)
        XCTAssertEqual(arguments.links, ["lightofhuedot://import/1abc", "https://example.com/x"])
        XCTAssertFalse(arguments.demo)
    }

    func testAShowLinkIsNotKeptWaitingBehindTheIntro() {
        let arguments = LaunchArguments(["lightofhuedot://import/1abc"], development: false)
        XCTAssertEqual(arguments.intro(opensWithLink: true), .none)
    }

    func testPictureArgumentsCountInADevelopmentBuildNextToDemo() {
        let arguments = LaunchArguments(
            ["--demo", "--appearance", "dark", "--screen", "show", "--show", "aurora", "--autoplay", "--storeshots"], development: true
        )
        XCTAssertEqual(arguments.storage, ["demo": "YES", "appearance": "dark", "screen": "show", "show": "aurora", "autoplay": "YES", "storeshots": "YES"])
        XCTAssertTrue(arguments.isForPictures)
        XCTAssertEqual(arguments.intro(opensWithLink: false), .none, "a picture of one screen has no intro in front of it")
    }

    func testPlacesAndSoundsCanBeSetUpForAPicture() {
        let arguments = LaunchArguments(
            ["--demo", "--place", "kitchen", "--playing", "room=aurora,kitchen=campfire", "--carried", "bedroom=ocean", "--refused",
             "--sound", "off", "--linksound", "offline"], development: true
        )
        XCTAssertEqual(arguments.storage, [
            "demo": "YES", "place": "kitchen", "playing": "room=aurora,kitchen=campfire", "carried": "bedroom=ocean", "refused": "YES",
            "sound": "off", "linksound": "offline",
        ])
        XCTAssertTrue(arguments.isForPictures)
        XCTAssertFalse(LaunchArguments(["--demo", "--appearance", "dark"], development: true).isForPictures, "a look is no picture")
    }

    @MainActor
    func testDemoModeCanHaveTwoBridges() {
        let arguments = LaunchArguments(["--demo", "--demo-bridges", "2"], development: true)
        XCTAssertEqual(arguments.storage, ["demo": "YES", "demoBridges": "2"])
        XCTAssertFalse(arguments.isForPictures, "that is no screen of its own")
        let storage = Storage(defaults: FileDefaults(settings: nil, shows: nil, arguments: arguments.storage))
        XCTAssertEqual(storage.demoBridgeCount, 2)
        for nonsense in ["many", "-3", "0"] {
            XCTAssertEqual(Storage(defaults: FileDefaults(settings: nil, shows: nil, arguments: ["demoBridges": nonsense])).demoBridgeCount, 1, nonsense)
        }
        XCTAssertEqual(LaunchArguments(["--demo", "--demo-bridges", "2"], development: false).storage, ["demo": "YES"])
        XCTAssertEqual(LaunchArguments(["--demo-bridges", "2"], development: true).storage, [:])
    }

    func testPictureArgumentsAreDroppedInTheAppPeopleGet() {
        let arguments = LaunchArguments(
            ["--demo", "--appearance", "dark", "--screen", "show", "--show", "aurora", "--autoplay", "--storeshots", "--intro-at", "2.2", "--motion", "off",
             "--playing", "room=aurora", "--carried", "kitchen=zen", "--refused", "--sound", "/tmp/a.mp3", "--linksound", "offline"],
            development: false
        )
        XCTAssertEqual(arguments.storage, ["demo": "YES"])
        XCTAssertNil(arguments.introAt)
        XCTAssertNil(arguments.motion)
        XCTAssertFalse(arguments.isForPictures)
        XCTAssertEqual(arguments.intro(opensWithLink: false), .plays)
    }

    func testPictureArgumentsAreDroppedWithoutDemoEvenInADevelopmentBuild() {
        let arguments = LaunchArguments(["--screen", "show", "--show", "aurora", "--autoplay", "--intro-at", "1"], development: true)
        XCTAssertFalse(arguments.demo)
        XCTAssertEqual(arguments.storage, [:])
        XCTAssertNil(arguments.introAt)
        XCTAssertEqual(arguments.intro(opensWithLink: false), .plays)
    }

    func testTheIntroCanBeHeldAtOneMoment() {
        let held = LaunchArguments(["--demo", "--intro-at", "2.2"], development: true)
        XCTAssertEqual(held.introAt, 2.2)
        XCTAssertEqual(held.intro(opensWithLink: false), .held(2.2))
        // Held even where it would not play: it was asked for.
        XCTAssertEqual(LaunchArguments(["--demo", "--no-intro", "--intro-at", "0.5"], development: true).intro(opensWithLink: false), .held(0.5))
        for nonsense in ["-1", "nan", "inf", "soon"] {
            XCTAssertNil(LaunchArguments(["--demo", "--intro-at", nonsense], development: true).introAt, nonsense)
        }
    }

    func testMotionCanBeSetApartFromTheDesktop() {
        XCTAssertEqual(LaunchArguments(["--demo", "--motion", "on"], development: true).motion, true)
        XCTAssertEqual(LaunchArguments(["--demo", "--motion", "off"], development: true).motion, false)
        XCTAssertNil(LaunchArguments(["--demo", "--motion", "maybe"], development: true).motion)
        XCTAssertNil(LaunchArguments(["--demo"], development: true).motion)
    }

    func testAnArgumentThatWantsAValueAndGetsNoneIsDropped() {
        let arguments = LaunchArguments(["--demo", "--screen"], development: true)
        XCTAssertEqual(arguments.storage, ["demo": "YES"])
    }
}
