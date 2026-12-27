import XCTest
@testable import LightOfDot

/// Keeping shows the same on a person's devices (spec/show-link.md, section 6), tried out with "devices"
/// that share one store. The store is a dictionary and the clock is a number, so nothing here needs iCloud.
final class ShowSyncTests: XCTestCase {
    /// iCloud's key-value store, as far as the app uses it.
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

        /// What is in the store, as any app would read it.
        var document: [String: [String: Any]] {
            guard let data = values[ShowSync.key],
                  let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let shows = object["shows"] as? [String: [String: Any]] else { return [:] }
            return shows
        }
    }

    private final class Clock {
        var date = Date(timeIntervalSince1970: 1_800_000_000)

        func pass(_ seconds: TimeInterval) {
            date += seconds
        }
    }

    /// One device: its list of shows and its part in the syncing.
    private final class Device {
        var shows: [CustomShow] = []
        let sync: ShowSync

        init(cloud: CloudStore, clock: Clock, isOn: Bool = true, writes: Bool = true) {
            sync = ShowSync(cloud: cloud, isOn: isOn, writes: writes, now: { clock.date })
        }

        /// What the app does at launch, in front again, and when iCloud says something changed.
        func refresh() {
            shows = sync.merge(shows)
        }

        func save(_ show: CustomShow) {
            if let index = shows.firstIndex(where: { $0.id == show.id }) {
                shows[index] = show
            } else {
                shows.append(show)
            }
            refresh()
        }

        func delete(_ id: String) {
            shows.removeAll { $0.id == id }
            refresh()
        }

        var names: [String] { shows.map(\.name) }
    }

    private let day: TimeInterval = 24 * 60 * 60

    private func show(_ id: String, _ name: String, hue: Double = 0.5) -> CustomShow {
        CustomShow(id: "custom-" + id, name: name, steps: [
            TimelineStep(durationMs: 2_000, fadeMs: 500, colors: [StepColor(hue: hue, saturation: 1, brightness: 0.8)]),
        ])
    }

    // MARK: - Two devices

    func testAShowMadeOnOneDeviceAppearsOnTheOther() {
        let cloud = FakeCloud(), clock = Clock()
        let phone = Device(cloud: cloud, clock: clock), mac = Device(cloud: cloud, clock: clock)

        phone.save(show("a", "Dawn"))
        mac.refresh()

        XCTAssertEqual(mac.shows, phone.shows)
        XCTAssertEqual(mac.names, ["Dawn"])
    }

    func testShowsMadeOnBothDevicesEndUpOnBoth() {
        let cloud = FakeCloud(), clock = Clock()
        let phone = Device(cloud: cloud, clock: clock), mac = Device(cloud: cloud, clock: clock)

        phone.save(show("a", "Dawn"))
        clock.pass(60)
        mac.save(show("b", "Dusk"))
        phone.refresh()

        XCTAssertEqual(Set(phone.names), ["Dawn", "Dusk"])
        XCTAssertEqual(Set(mac.names), ["Dawn", "Dusk"])
        XCTAssertEqual(phone.names, ["Dawn", "Dusk"], "a show from elsewhere goes after the ones that were here")
    }

    func testOfTwoEditsTheLaterOneWinsOnBothDevices() {
        let cloud = FakeCloud(), clock = Clock()
        let phone = Device(cloud: cloud, clock: clock), mac = Device(cloud: cloud, clock: clock)
        phone.save(show("a", "Dawn"))
        mac.refresh()

        // Both change the show before either hears of the other's change: the phone has no network for a
        // while, which for this is the same as its switch being off. The Mac is the later one.
        phone.sync.isOn = false
        clock.pass(10)
        phone.save(show("a", "Dawn, from the phone", hue: 0.1))
        clock.pass(10)
        mac.save(show("a", "Dawn, from the Mac", hue: 0.9))
        phone.sync.isOn = true
        phone.refresh()
        mac.refresh()

        XCTAssertEqual(phone.names, ["Dawn, from the Mac"])
        XCTAssertEqual(mac.shows, phone.shows)

        // And the other way round: now the phone is the later one.
        phone.sync.isOn = false
        clock.pass(10)
        mac.save(show("a", "Dusk, from the Mac"))
        clock.pass(10)
        phone.save(show("a", "Dusk, from the phone"))
        phone.sync.isOn = true
        phone.refresh()
        mac.refresh()

        XCTAssertEqual(mac.names, ["Dusk, from the phone"])
        XCTAssertEqual(mac.shows, phone.shows)
    }

    func testAnEarlierEditThatArrivesLaterDoesNotWin() {
        let cloud = FakeCloud(), clock = Clock()
        let phone = Device(cloud: cloud, clock: clock)
        phone.save(show("a", "Dawn"))

        // A ledger that says the show was changed a minute ago, handed in now.
        var late = ShowLedger()
        late.entries["custom-a"] = .init(modified: (clock.date.timeIntervalSince1970 - 60) * 1_000, show: show("a", "Old news"))
        let merged = ShowLedger(entries: phone.sync.ledger.entries).merged(with: late)

        XCTAssertEqual(merged.entries["custom-a"]?.show?.name, "Dawn")
        XCTAssertEqual(late.merged(with: phone.sync.ledger), merged, "whichever side does the merging")
    }

    func testADeletionOnOneDeviceTakesTheShowFromTheOther() {
        let cloud = FakeCloud(), clock = Clock()
        let phone = Device(cloud: cloud, clock: clock), mac = Device(cloud: cloud, clock: clock)
        phone.save(show("a", "Dawn"))
        phone.save(show("b", "Dusk"))
        mac.refresh()

        clock.pass(60)
        mac.delete("custom-a")
        phone.refresh()

        XCTAssertEqual(phone.names, ["Dusk"])
        XCTAssertEqual(mac.names, ["Dusk"])
        XCTAssertEqual(cloud.document["custom-a"]?["x"] as? Bool, true, "the deletion is kept in the store")
        XCTAssertNil(cloud.document["custom-a"]?["show"])
    }

    func testADeletionAndAnEditOfTheSameMomentEndAsADeletion() {
        let time = 1_800_000_000_000.0
        let edited = ShowLedger(entries: ["custom-a": .init(modified: time, show: show("a", "Dawn"))])
        let deleted = ShowLedger(entries: ["custom-a": .init(modified: time, show: nil)])

        XCTAssertEqual(edited.merged(with: deleted).entries["custom-a"]?.isDeletion, true)
        XCTAssertEqual(deleted.merged(with: edited).entries["custom-a"]?.isDeletion, true)
    }

    func testAnEditAfterADeletionBringsTheShowBack() {
        let cloud = FakeCloud(), clock = Clock()
        let phone = Device(cloud: cloud, clock: clock), mac = Device(cloud: cloud, clock: clock)
        phone.save(show("a", "Dawn"))
        mac.refresh()
        clock.pass(60)
        mac.delete("custom-a")

        // The phone has not heard of the deletion and saves the show again, later.
        clock.pass(60)
        phone.save(show("a", "Dawn, again"))
        mac.refresh()

        XCTAssertEqual(phone.names, ["Dawn, again"])
        XCTAssertEqual(mac.names, ["Dawn, again"])
    }

    func testTwoVersionsOfTheSameMomentEndTheSameOnBothDevices() {
        let time = 1_800_000_000_000.0
        let one = ShowLedger(entries: ["custom-a": .init(modified: time, show: show("a", "One"))])
        let other = ShowLedger(entries: ["custom-a": .init(modified: time, show: show("a", "Other"))])

        XCTAssertEqual(one.merged(with: other), other.merged(with: one))
    }

    // MARK: - A device that was away

    func testADeviceThatWasAwayDoesNotBringADeletedShowBack() {
        let cloud = FakeCloud(), clock = Clock()
        let phone = Device(cloud: cloud, clock: clock), pad = Device(cloud: cloud, clock: clock)
        phone.save(show("a", "Dawn"))
        pad.refresh()
        XCTAssertEqual(pad.names, ["Dawn"])

        // The iPad goes into a drawer. The show is deleted on the phone a week later.
        clock.pass(7 * day)
        phone.delete("custom-a")

        // A month on the iPad is switched on again, still holding the show.
        clock.pass(30 * day)
        pad.refresh()
        phone.refresh()

        XCTAssertTrue(pad.shows.isEmpty)
        XCTAssertTrue(phone.shows.isEmpty, "the show did not come back")
    }

    func testDeletionsAreKeptNinetyDaysAndThenLetGo() {
        let cloud = FakeCloud(), clock = Clock()
        let phone = Device(cloud: cloud, clock: clock)
        phone.save(show("a", "Dawn"))
        phone.save(show("b", "Dusk"))
        clock.pass(day)
        phone.delete("custom-a")

        clock.pass(89 * day)
        phone.save(show("b", "Dusk, later"))
        XCTAssertNotNil(cloud.document["custom-a"], "89 days on the deletion is still there")
        XCTAssertNotNil(phone.sync.ledger.entries["custom-a"])

        clock.pass(2 * day)
        phone.save(show("b", "Dusk, later still"))
        XCTAssertNil(cloud.document["custom-a"], "after 90 days it is written no more")
        XCTAssertNil(phone.sync.ledger.entries["custom-a"])
        XCTAssertEqual(Array(cloud.document.keys), ["custom-b"])
    }

    func testAnOldDeletionInTheStoreIsNotAReasonToWrite() {
        let cloud = FakeCloud(), clock = Clock()
        let phone = Device(cloud: cloud, clock: clock), mac = Device(cloud: cloud, clock: clock)
        phone.save(show("a", "Dawn"))
        mac.refresh()
        phone.delete("custom-a")
        mac.refresh()

        clock.pass(91 * day)
        let before = cloud.writes
        phone.refresh()
        mac.refresh()
        phone.refresh()

        XCTAssertEqual(cloud.writes, before, "two devices that let go of a deletion do not write it back and forth")
        XCTAssertNil(phone.sync.ledger.entries["custom-a"])
    }

    // MARK: - Quiet when nothing changed

    func testDevicesThatAgreeDoNotWrite() {
        let cloud = FakeCloud(), clock = Clock()
        let phone = Device(cloud: cloud, clock: clock), mac = Device(cloud: cloud, clock: clock)
        phone.save(show("a", "Dawn"))
        mac.save(show("b", "Dusk"))
        phone.refresh()
        let settled = cloud.writes

        for _ in 0..<5 {
            clock.pass(60)
            phone.refresh()
            mac.refresh()
        }

        XCTAssertEqual(cloud.writes, settled)
        XCTAssertEqual(Set(phone.names), Set(mac.names))
    }

    // MARK: - The switch

    func testWithTheSwitchOffNothingIsReadOrWritten() {
        let cloud = FakeCloud(), clock = Clock()
        let phone = Device(cloud: cloud, clock: clock), mac = Device(cloud: cloud, clock: clock, isOn: false)
        phone.save(show("a", "Dawn"))

        mac.refresh()
        XCTAssertTrue(mac.shows.isEmpty, "nothing is read")
        let before = cloud.writes
        mac.save(show("b", "Dusk"))
        XCTAssertEqual(cloud.writes, before, "nothing is written")
        XCTAssertEqual(mac.names, ["Dusk"], "what is on the device stays")
        XCTAssertFalse(mac.sync.isFull)
    }

    func testSwitchingOnAgainBringsBothSidesTogether() {
        let cloud = FakeCloud(), clock = Clock()
        let phone = Device(cloud: cloud, clock: clock), mac = Device(cloud: cloud, clock: clock)
        phone.save(show("a", "Dawn"))
        phone.save(show("c", "Noon"))
        mac.refresh()

        mac.sync.isOn = false
        clock.pass(60)
        mac.save(show("b", "Dusk"))
        mac.delete("custom-c")
        clock.pass(60)
        phone.save(show("a", "Dawn, changed"))
        mac.refresh()
        XCTAssertEqual(mac.names, ["Dawn", "Dusk"], "off: the Mac keeps what it has")

        mac.sync.isOn = true
        mac.refresh()
        phone.refresh()

        XCTAssertEqual(mac.names, ["Dawn, changed", "Dusk"])
        XCTAssertEqual(Set(phone.names), ["Dawn, changed", "Dusk"], "what was made and deleted while off is handed on with its time")
    }

    func testSwitchingOffLeavesTheShowsOnTheDevice() {
        let cloud = FakeCloud(), clock = Clock()
        let phone = Device(cloud: cloud, clock: clock)
        phone.save(show("a", "Dawn"))

        phone.sync.isOn = false
        phone.refresh()

        XCTAssertEqual(phone.names, ["Dawn"])
        XCTAssertNotNil(cloud.document["custom-a"], "and what is in iCloud is left as it is")
    }

    // MARK: - Devices that only read

    func testADeviceThatOnlyReadsNeverWrites() {
        let cloud = FakeCloud(), clock = Clock()
        let phone = Device(cloud: cloud, clock: clock), television = Device(cloud: cloud, clock: clock, writes: false)
        phone.save(show("a", "Dawn"))
        phone.save(show("b", "Dusk"))
        let before = cloud.writes

        television.refresh()
        XCTAssertEqual(television.names, ["Dawn", "Dusk"])

        clock.pass(60)
        phone.delete("custom-a")
        phone.save(show("b", "Dusk, changed"))
        let afterPhone = cloud.writes
        television.refresh()
        television.refresh()

        XCTAssertEqual(television.names, ["Dusk, changed"])
        XCTAssertEqual(cloud.writes, afterPhone, "it wrote nothing")
        XCTAssertGreaterThan(afterPhone, before)
    }

    // MARK: - More than fits

    func testShowsThatDoNotFitStayOnTheDeviceAndAreNotWritten() {
        let cloud = FakeCloud(), clock = Clock()
        let phone = Device(cloud: cloud, clock: clock)
        phone.save(show("small", "Small"))
        XCTAssertFalse(phone.sync.isFull)
        let stored = cloud.values[ShowSync.key]

        // Shows as large as the editor allows, until they pass the megabyte.
        let large = (0..<CustomShow.maxSteps).map { step in
            TimelineStep(durationMs: 1_234.5 + Double(step), fadeMs: 617.25, colors: (0..<TimelineStep.maxColors).map {
                StepColor(hue: Double(step * 6 + $0) / 149.0, saturation: 0.123456789, brightness: 0.987654321)
            })
        }
        var count = 0
        while !phone.sync.isFull, count < 400 {
            count += 1
            phone.shows.append(CustomShow(id: "custom-large-\(count)", name: String(repeating: "N", count: 30), steps: large))
            phone.refresh()
        }

        XCTAssertTrue(phone.sync.isFull, "\(count) of the largest shows did not pass the limit")
        XCTAssertEqual(phone.shows.count, count + 1, "every show is still on the device")
        XCTAssertLessThanOrEqual(cloud.values[ShowSync.key]?.count ?? 0, ShowSync.maxBytes, "what is in the store fits")
        XCTAssertNotEqual(cloud.values[ShowSync.key], stored, "what fitted was written")

        // Making room: once it fits again it is written again.
        phone.shows.removeLast(count / 2)
        phone.refresh()
        XCTAssertFalse(phone.sync.isFull)
        XCTAssertEqual(cloud.document.values.filter { $0["show"] != nil }.count, phone.shows.count)
    }

    // MARK: - The form in the store

    func testTheStoreHoldsTheFormEveryAppleAppReads() throws {
        let cloud = FakeCloud(), clock = Clock()
        let phone = Device(cloud: cloud, clock: clock)
        phone.save(show("a", "Dawn", hue: 0.25))
        phone.save(show("b", "Dusk"))
        phone.delete("custom-b")

        XCTAssertEqual(Array(cloud.values.keys), ["shows.v1"])
        let kept = try XCTUnwrap(cloud.document["custom-a"])
        XCTAssertEqual(kept["m"] as? Double, clock.date.timeIntervalSince1970 * 1_000, "milliseconds since 1970")
        let stored = try XCTUnwrap(kept["show"] as? [String: Any])
        XCTAssertEqual(stored["id"] as? String, "custom-a")
        XCTAssertEqual(stored["name"] as? String, "Dawn")
        let step = try XCTUnwrap((stored["steps"] as? [[String: Any]])?.first)
        XCTAssertEqual(step["durationMs"] as? Double, 2_000)
        XCTAssertEqual(step["fadeMs"] as? Double, 500)
        XCTAssertEqual((step["colors"] as? [[String: Double]])?.first, ["h": 0.25, "s": 1, "b": 0.8])
        XCTAssertNil(kept["x"])

        let gone = try XCTUnwrap(cloud.document["custom-b"])
        XCTAssertEqual(gone["x"] as? Bool, true)
        XCTAssertNil(gone["show"])
    }

    func testWhatAnotherAppWroteIsRead() throws {
        let json = """
        {"shows": {
          "custom-1": {"m": 1800000000000, "show": {"id": "custom-1", "name": "From elsewhere", "steps": [{"durationMs": 1000, "fadeMs": 0, "colors": [{"h": 0.5, "s": 1, "b": 1}]}]}},
          "custom-2": {"m": 1800000000000, "x": true},
          "custom-3": {"m": "yesterday", "show": 7},
          "custom-4": {"m": 1800000000000, "show": {"id": "custom-4", "name": "  Wild  ", "steps": [{"durationMs": 5, "fadeMs": 90000, "colors": [{"h": 7, "s": -1, "b": 2}]}]}, "later": [1, 2]},
          "aurora": {"m": 1800000000000, "show": {"id": "aurora", "name": "Not mine to change", "steps": []}}
        }, "more": true}
        """
        let ledger = try XCTUnwrap(ShowLedger(data: Data(json.utf8)))

        XCTAssertEqual(Set(ledger.entries.keys), ["custom-1", "custom-2", "custom-4"], "one entry that cannot be read does not take the others with it")
        XCTAssertEqual(ledger.entries["custom-1"]?.show?.name, "From elsewhere")
        XCTAssertEqual(ledger.entries["custom-2"]?.isDeletion, true)
        let wild = try XCTUnwrap(ledger.entries["custom-4"]?.show)
        XCTAssertEqual(wild.name, "Wild", "a show from the store is cleaned up like any other")
        XCTAssertEqual(wild.steps.first?.durationMs, 300)
        XCTAssertEqual(wild.steps.first?.fadeMs, 300)
        XCTAssertEqual(wild.steps.first?.colors.first, StepColor(hue: 1, saturation: 0, brightness: 1))

        XCTAssertNil(ShowLedger(data: Data("not json".utf8)))
        XCTAssertEqual(ShowLedger(data: ledger.data), ledger, "what is written is read back the same")
    }

    func testWhatCannotBeReadInTheStoreDoesNotStopTheApp() {
        let cloud = FakeCloud(), clock = Clock()
        cloud.values[ShowSync.key] = Data("something else".utf8)
        let phone = Device(cloud: cloud, clock: clock)

        phone.save(show("a", "Dawn"))

        XCTAssertEqual(phone.names, ["Dawn"])
        XCTAssertNotNil(cloud.document["custom-a"])
    }

    // MARK: - The app

    @MainActor
    private func model(cloud: CloudStore?, clock: Clock, signedIn: Bool = true) -> (AppModel, Storage) {
        let storage = Storage(defaults: UserDefaults(suiteName: "sync-\(UUID().uuidString)")!)
        let model = AppModel(storage: storage, cloud: cloud, cloudAccount: { signedIn }, now: { clock.date })
        model.enterDemo()
        return (model, storage)
    }

    @MainActor
    func testTheAppWritesAfterEverySaveAndDelete() {
        let cloud = FakeCloud(), clock = Clock()
        let (phone, _) = model(cloud: cloud, clock: clock)

        let saved = phone.save(phone.newCustomShow())
        XCTAssertNotNil(cloud.document[saved.id]?["show"])

        clock.pass(60)
        phone.deleteCustomShow(id: saved.id)
        XCTAssertEqual(cloud.document[saved.id]?["x"] as? Bool, true)
    }

    @MainActor
    func testASecondDeviceHasTheShowsAtLaunchAndFollowsChanges() {
        let cloud = FakeCloud(), clock = Clock()
        let (phone, _) = model(cloud: cloud, clock: clock)
        let saved = phone.save(phone.newCustomShow())

        let (mac, macStorage) = model(cloud: cloud, clock: clock)
        XCTAssertEqual(mac.customShows, [saved], "merged at launch")
        XCTAssertEqual(macStorage.customShows, [saved], "and kept on the device")

        var shown = 0
        mac.onShowsChanged = { shown += 1 }
        mac.path = [.show(saved.id)]
        mac.setTuning(ShowTuning(speed: 1.5, brightness: 0.5), for: saved.id)

        clock.pass(60)
        var renamed = saved
        renamed.name = "Renamed on the phone"
        phone.save(renamed)
        mac.syncShows()
        XCTAssertEqual(mac.customShows.map(\.name), ["Renamed on the phone"])
        XCTAssertEqual(mac.path, [.show(saved.id)], "its screen stays open")
        XCTAssertEqual(shown, 1, "Siri and Spotlight are told")

        clock.pass(60)
        phone.deleteCustomShow(id: saved.id)
        mac.syncShows()
        XCTAssertTrue(mac.customShows.isEmpty)
        XCTAssertTrue(mac.path.isEmpty, "the screen of a show that is gone closes")
        XCTAssertEqual(mac.tuning(for: saved.id), ShowTuning(), "and its settings go with it")
        XCTAssertTrue(macStorage.customShows.isEmpty)
    }

    @MainActor
    func testAShowChangedElsewhereStopsPlayingHere() async {
        let cloud = FakeCloud(), clock = Clock()
        let (phone, _) = model(cloud: cloud, clock: clock)
        let saved = phone.save(phone.newCustomShow())
        let (mac, _) = model(cloud: cloud, clock: clock)

        await mac.start(saved.config)
        XCTAssertEqual(mac.activeShowID, saved.id)
        mac.syncShows()
        XCTAssertEqual(mac.activeShowID, saved.id, "nothing changed, so it plays on")

        clock.pass(60)
        var changed = saved
        changed.steps[0].durationMs = 9_000
        phone.save(changed)
        mac.syncShows()

        XCTAssertNil(mac.activeShowID)
        mac.stopShow()
    }

    @MainActor
    func testTheSwitchIsOnUntilThePersonTurnsItOffAndIsRemembered() {
        let cloud = FakeCloud(), clock = Clock()
        let (phone, storage) = model(cloud: cloud, clock: clock)
        XCTAssertTrue(phone.keepsShowsInCloud)

        phone.setKeepsShowsInCloud(false)
        let before = cloud.writes
        let saved = phone.save(phone.newCustomShow())
        XCTAssertEqual(cloud.writes, before)
        XCTAssertFalse(storage.showsInCloud)
        XCTAssertFalse(AppModel(storage: storage, cloud: cloud).keepsShowsInCloud)

        phone.setKeepsShowsInCloud(true)
        XCTAssertNotNil(cloud.document[saved.id], "switching on hands on what was made in the meantime")
    }

    @MainActor
    func testWhatTheDeviceRemembersSurvivesARestart() {
        let cloud = FakeCloud(), clock = Clock()
        let (phone, storage) = model(cloud: cloud, clock: clock)
        let kept = phone.save(phone.newCustomShow())
        let gone = phone.save(phone.newCustomShow())
        phone.deleteCustomShow(id: gone.id)
        let settled = cloud.writes

        // The app is closed and opened again, a week later.
        clock.pass(7 * day)
        let again = AppModel(storage: storage, cloud: cloud, now: { clock.date })

        XCTAssertEqual(again.customShows, [kept])
        XCTAssertEqual(cloud.writes, settled, "nothing changed, so nothing is written")
        XCTAssertEqual(storage.showLedger.entries[gone.id]?.isDeletion, true, "the deletion is remembered on the device")
    }

    @MainActor
    func testShowsFromBeforeSyncingAreTakenAlong() {
        let cloud = FakeCloud(), clock = Clock()
        let storage = Storage(defaults: UserDefaults(suiteName: "sync-\(UUID().uuidString)")!)
        // An earlier version of the app stored shows and knew nothing of iCloud.
        storage.customShows = [show("old", "From before")]

        let model = AppModel(storage: storage, cloud: cloud, now: { clock.date })

        XCTAssertEqual(model.customShows.map(\.name), ["From before"])
        XCTAssertNotNil(cloud.document["custom-old"]?["show"])
    }

    @MainActor
    func testWithoutAStoreTheAppWorksAsBefore() {
        let clock = Clock()
        let (phone, _) = model(cloud: nil, clock: clock)
        let saved = phone.save(phone.newCustomShow())
        phone.syncShows()
        XCTAssertEqual(phone.customShows, [saved])
        XCTAssertFalse(phone.cloudIsFull)
    }

    @MainActor
    func testSettingsKnowsWhetherTheDeviceIsSignedIn() {
        let clock = Clock()
        XCTAssertTrue(model(cloud: FakeCloud(), clock: clock, signedIn: true).0.cloudAccountAvailable)
        XCTAssertFalse(model(cloud: FakeCloud(), clock: clock, signedIn: false).0.cloudAccountAvailable)
    }
}
