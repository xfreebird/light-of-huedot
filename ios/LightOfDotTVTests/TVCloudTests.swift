import XCTest
@testable import LightOfDot

/// The shows a person made on their other devices, on Apple TV (spec/show-link.md, section 6): they arrive
/// through iCloud, they play, and the Apple TV never writes there. The store is a dictionary that counts
/// what is written to it, the "iPhone" is the same model as the iOS app starts it, and the "Apple TV" is
/// the model as the Apple TV app starts it (`TVCloud.model`).
@MainActor
final class TVCloudTests: XCTestCase {
    private final class FakeCloud: CloudStore {
        var values: [String: Data] = [:]
        private(set) var writes = 0

        func data(forKey key: String) -> Data? {
            values[key]
        }

        func set(_ data: Data, forKey key: String) {
            values[key] = data
            writes += 1
        }
    }

    private final class Clock {
        var date = Date(timeIntervalSince1970: 1_800_000_000)
    }

    private let cloud = FakeCloud()
    private let clock = Clock()

    private func storage() -> Storage {
        Storage(defaults: UserDefaults(suiteName: "tv-cloud-\(UUID().uuidString)")!)
    }

    private func show(_ id: String, _ name: String, hue: Double = 0.6) -> CustomShow {
        CustomShow(id: CustomShow.idPrefix + id, name: name, steps: [
            TimelineStep(durationMs: 2_000, fadeMs: 500, colors: [StepColor(hue: hue, saturation: 0.8, brightness: 0.5)]),
        ])
    }

    /// The person's iPhone: it writes what is made on it.
    private func phone() -> AppModel {
        AppModel(storage: storage(), cloud: cloud, cloudAccount: { true }, now: { [clock] in clock.date })
    }

    private func television(_ storage: Storage? = nil, reading store: FakeCloud? = nil) -> AppModel {
        TVCloud.model(reading: store ?? cloud, storage: storage ?? self.storage(), now: { [clock] in clock.date })
    }

    func testShowsMadeOnTheIPhoneAreThereAtLaunchAndPlay() async {
        let phone = phone()
        phone.save(show("movie", "Movie night"))
        phone.save(show("dinner", "Dinner"))
        let written = cloud.writes
        XCTAssertGreaterThan(written, 0)

        let television = television()
        XCTAssertEqual(television.customShows.map(\.name).sorted(), ["Dinner", "Movie night"])

        television.enterDemo()
        let outcome = await television.play(showID: CustomShow.idPrefix + "movie")
        XCTAssertEqual(outcome, .started(show: "Movie night", place: nil, lights: AppModel.demoDotCount))
        television.stopShow()
        XCTAssertEqual(cloud.writes, written, "Listing and playing wrote nothing")
    }

    func testAShowMadeLaterArrivesWhenICloudSaysSo() {
        let phone = phone()
        let television = television()
        XCTAssertTrue(television.customShows.isEmpty)

        phone.save(show("movie", "Movie night"))
        // What the app does when iCloud says the store changed, and when it comes back on screen.
        television.syncShows()
        XCTAssertEqual(television.customShows.map(\.name), ["Movie night"])
    }

    func testAChangeMadeOnTheIPhoneArrives() {
        let phone = phone()
        phone.save(show("movie", "Movie night"))
        let television = television()

        clock.date += 60
        phone.save(show("movie", "Film night", hue: 0.1))
        television.syncShows()
        XCTAssertEqual(television.customShows, phone.customShows)
        XCTAssertEqual(television.customShows.map(\.name), ["Film night"])
    }

    func testADeletionArrivesAndEndsTheShowThatPlays() async {
        let phone = phone()
        phone.save(show("movie", "Movie night"))
        phone.save(show("dinner", "Dinner"))
        let television = television()
        television.enterDemo()
        let id = CustomShow.idPrefix + "movie"
        _ = await television.play(showID: id)
        XCTAssertEqual(television.activeShowID, id)
        XCTAssertEqual(television.path, [.show(id)])

        clock.date += 60
        phone.deleteCustomShow(id: id)
        let written = cloud.writes
        television.syncShows()

        XCTAssertEqual(television.customShows.map(\.name), ["Dinner"])
        XCTAssertNil(television.activeShowID, "A show that is gone does not go on playing")
        XCTAssertEqual(television.path, [], "The screen of a show that is gone closes")
        XCTAssertNil(television.show(id: id))
        XCTAssertEqual(cloud.writes, written)
    }

    func testTheAppleTVNeverWrites() async {
        let phone = phone()
        phone.save(show("movie", "Movie night"))
        let written = cloud.writes, stored = cloud.values

        let television = television()
        television.enterDemo()
        // Nothing on the Apple TV's screens does these two; even so, they must not reach iCloud.
        television.save(show("local", "Only here"))
        television.deleteCustomShow(id: CustomShow.idPrefix + "movie")
        television.syncShows()
        _ = await television.play(showID: CustomShow.idPrefix + "local")
        television.stopShow()
        television.syncShows()

        XCTAssertEqual(cloud.writes, written, "Not one write")
        XCTAssertEqual(cloud.values, stored, "The store is as the iPhone left it")
        XCTAssertTrue(television.customShows.contains { $0.name == "Movie night" }, "What iCloud holds is what the Apple TV lists")

        phone.syncShows()
        XCTAssertEqual(phone.customShows.map(\.name), ["Movie night"], "The iPhone saw nothing of it")
    }

    func testAnEmptyStoreIsLeftEmpty() {
        let television = television()
        television.syncShows()
        XCTAssertEqual(cloud.writes, 0)
        XCTAssertTrue(cloud.values.isEmpty)
        XCTAssertTrue(television.customShows.isEmpty)
    }

    func testWhatArrivedIsKeptOnTheAppleTV() {
        let phone = phone()
        phone.save(show("movie", "Movie night"))
        let kept = storage()
        XCTAssertEqual(television(kept).customShows.map(\.name), ["Movie night"])
        XCTAssertEqual(kept.customShows.map(\.name), ["Movie night"])
        XCTAssertEqual(kept.showLedger.entries.count, 1, "With the time it changed, for the next merge")

        // The next launch, before iCloud has answered: the store this device sees is still empty.
        let early = television(kept, reading: FakeCloud())
        XCTAssertEqual(early.customShows.map(\.name), ["Movie night"])

        // A deletion made in the meantime still takes the show away.
        clock.date += 60
        phone.deleteCustomShow(id: CustomShow.idPrefix + "movie")
        XCTAssertTrue(television(kept).customShows.isEmpty)
        XCTAssertTrue(kept.customShows.isEmpty)
    }

    func testTheHintUnderYourShowsSaysWhenTheAppleTVIsNotSignedIn() {
        XCTAssertEqual(TVCloud.emptyHint(signedIn: true), L10n.tvHomeOwnShowsHint)
        XCTAssertEqual(TVCloud.emptyHint(signedIn: false), L10n.tvHomeSignInHint)
        XCTAssertNotEqual(L10n.tvHomeOwnShowsHint, L10n.tvHomeSignInHint)
    }
}
