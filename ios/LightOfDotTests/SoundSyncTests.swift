#if canImport(CloudKit)
import CloudKit
#endif
import XCTest
@testable import LightOfDot

/// The sounds of shows on a person's Apple devices (spec/show-sound.md, section 4), tried out with
/// "devices" that share one key-value store and one database. The store is a dictionary, the database
/// keeps its records in memory and the clock is a number, so nothing here needs an iCloud account.
@MainActor
final class SoundSyncTests: XCTestCase {
    /// One device: the app's model, with a folder of sounds and settings of its own.
    @MainActor
    private final class Device {
        let model: AppModel
        let output = FakeSoundOutput()
        let library: SoundLibrary
        let defaults: UserDefaults

        init(
            _ name: String, in root: URL, store: FakeCloudStore?, cloud: FakeSoundCloud?, clock: TestClock,
            writes: Bool = true, defaults: UserDefaults? = nil
        ) {
            library = SoundLibrary(directory: root.appendingPathComponent(name).appendingPathComponent("Sounds", isDirectory: true))
            self.defaults = defaults ?? UserDefaults(suiteName: "sound-sync-\(UUID().uuidString)")!
            model = AppModel(
                storage: Storage(defaults: self.defaults), cloud: store, cloudWrites: writes, cloudAccount: { true },
                now: { clock.date }, sounds: library, soundCloud: cloud
            )
            model.soundOutput = output
            model.enterDemo()
        }

        /// What the app does at launch, in front again, and when iCloud says something changed, and
        /// everything that follows from it.
        func refresh() async {
            model.syncShows()
            await model.soundsSettled()
        }

        /// The person picks a file for a show.
        func give(_ file: URL, to showID: String) async {
            _ = await model.setSound(from: file, for: showID)
            await model.soundsSettled()
        }

        /// The bytes of the copy this device plays for a show.
        func copy(of showID: String) -> Data? {
            model.sounds[showID].flatMap { try? Data(contentsOf: library.url(for: $0)) }
        }

        /// The audio files in this device's folder.
        var copies: [String] {
            let found = (try? FileManager.default.contentsOfDirectory(atPath: library.directory.path)) ?? []
            return found.filter { !$0.hasSuffix(".json") }.sorted()
        }
    }

    private var root: URL!
    private let store = FakeCloudStore()
    private var cloud: FakeSoundCloud!
    private let clock = TestClock()

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("sound-sync-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        cloud = FakeSoundCloud(events: store.events)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: root)
    }

    private func device(_ name: String, store: FakeCloudStore? = nil, defaults: UserDefaults? = nil) -> Device {
        Device(name, in: root, store: store ?? self.store, cloud: cloud, clock: clock, defaults: defaults)
    }

    /// An audio file as a person would pick it. Another length is another file.
    private func audio(_ name: String = "Rain on the roof.wav", seconds: Double = 0.2) throws -> URL {
        let file = root.appendingPathComponent(name)
        try SoundLibrary.testTone(seconds: seconds).write(to: file)
        return file
    }

    private func sum(_ text: String) -> String {
        SoundSum.of(Data(text.utf8))
    }

    private func sound(_ text: String, volume: Double = 1, size: Int = 1_000) -> SoundLedger.Sound {
        SoundLedger.Sound(name: text + ".wav", volume: volume, size: size, sum: sum(text))
    }

    private var ms: Double { (clock.date.timeIntervalSince1970 * 1_000).rounded() }

    // MARK: - The merge of sounds.v1

    func testOfTwoEntriesForAShowTheNewerWinsWhicheverSideHasIt() {
        let old = SoundLedger(entries: ["aurora": .init(modified: 1_000, sound: sound("old"))])
        let new = SoundLedger(entries: ["aurora": .init(modified: 2_000, sound: sound("new"))])
        XCTAssertEqual(old.merged(with: new), new)
        XCTAssertEqual(new.merged(with: old), new)
        let removed = SoundLedger(entries: ["aurora": .init(modified: 3_000, sound: nil)])
        XCTAssertEqual(new.merged(with: removed), removed, "a later removal wins")
        XCTAssertEqual(removed.merged(with: new), removed)
        let back = SoundLedger(entries: ["aurora": .init(modified: 4_000, sound: sound("back"))])
        XCTAssertEqual(removed.merged(with: back), back, "a sound given after a removal is there again")
    }

    func testEachShowIsSettledByItself() {
        let mine = SoundLedger(entries: [
            "aurora": .init(modified: 2_000, sound: sound("a2")),
            "ocean": .init(modified: 1_000, sound: sound("o1")),
        ])
        let theirs = SoundLedger(entries: [
            "aurora": .init(modified: 1_000, sound: sound("a1")),
            "ocean": .init(modified: 2_000, sound: sound("o2")),
            "campfire": .init(modified: 500, sound: sound("c")),
        ])
        let merged = mine.merged(with: theirs)
        XCTAssertEqual(merged.entries["aurora"]?.sound, sound("a2"))
        XCTAssertEqual(merged.entries["ocean"]?.sound, sound("o2"))
        XCTAssertEqual(merged.entries["campfire"]?.sound, sound("c"))
        XCTAssertTrue(mine.adds(to: theirs))
        XCTAssertFalse(merged.adds(to: merged))
    }

    func testARemovalAndASoundOfTheSameMomentEndAsARemoval() {
        let kept = SoundLedger(entries: ["aurora": .init(modified: 2_000, sound: sound("kept"))])
        let removed = SoundLedger(entries: ["aurora": .init(modified: 2_000, sound: nil)])
        XCTAssertEqual(kept.merged(with: removed), removed)
        XCTAssertEqual(removed.merged(with: kept), removed)
    }

    func testTwoSoundsOfTheSameMomentEndTheSameOnBothSides() {
        let one = SoundLedger(entries: ["aurora": .init(modified: 2_000, sound: sound("one"))])
        let two = SoundLedger(entries: ["aurora": .init(modified: 2_000, sound: sound("two"))])
        XCTAssertEqual(one.merged(with: two), two.merged(with: one))
    }

    func testRemovalsAreKeptNinetyDaysAndThenLetGo() {
        let day = 24.0 * 60 * 60 * 1_000
        let ledger = SoundLedger(entries: [
            "custom-evening": .init(modified: 0, sound: nil),
            "ocean": .init(modified: 0, sound: sound("old but there")),
        ])
        XCTAssertNotNil(ledger.pruned(now: 90 * day).entries["custom-evening"], "kept for ninety days")
        XCTAssertNil(ledger.pruned(now: 90 * day + 1).entries["custom-evening"])
        XCTAssertNotNil(ledger.pruned(now: 400 * day).entries["ocean"], "a sound is never let go for its age")
    }

    func testADeviceThatWasAwayDoesNotBringARemovedSoundBack() async throws {
        let phone = device("phone"), mac = device("mac")
        let own = phone.model.save(CustomShow(id: CustomShow.idPrefix + "evening", name: "Evening", steps: CustomShow.starterSteps))
        await phone.give(try audio(), to: own.id)
        await mac.refresh()
        clock.pass(60)
        phone.model.removeSound(for: own.id)
        await phone.model.soundsSettled()

        // Eighty days later the Mac is opened again.
        clock.pass(80 * 24 * 60 * 60)
        await mac.refresh()
        XCTAssertNil(mac.model.sound(for: own.id))
        XCTAssertNil(cloud.records[own.id])
        XCTAssertEqual(store.sounds[own.id]?["x"] as? Bool, true)
    }

    func testTheStoreHoldsTheFormEveryAppleAppReads() throws {
        let ledger = SoundLedger(entries: [
            "aurora": .init(modified: 1_766_870_000_000, sound: SoundLedger.Sound(name: "Rain on the roof.m4a", volume: 0.8, size: 412_345, sum: sum("rain"))),
            "custom-evening": .init(modified: 1_766_870_000_001, sound: nil),
            "zen": .init(modified: 1_766_870_000_002, sound: nil, cameWithApp: true),
        ])
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: ledger.data) as? [String: Any])
        XCTAssertEqual(Array(object.keys), ["sounds"])
        let sounds = try XCTUnwrap(object["sounds"] as? [String: [String: Any]])
        XCTAssertEqual(Set(try XCTUnwrap(sounds["aurora"]).keys), ["m", "name", "volume", "size", "sum"])
        XCTAssertEqual(sounds["aurora"]?["m"] as? Double, 1_766_870_000_000)
        XCTAssertEqual(sounds["aurora"]?["name"] as? String, "Rain on the roof.m4a")
        XCTAssertEqual(sounds["aurora"]?["volume"] as? Double, 0.8)
        XCTAssertEqual(sounds["aurora"]?["size"] as? Int, 412_345)
        XCTAssertEqual(sounds["aurora"]?["sum"] as? String, sum("rain"))
        XCTAssertEqual(Set(try XCTUnwrap(sounds["custom-evening"]).keys), ["m", "x"])
        XCTAssertEqual(sounds["custom-evening"]?["x"] as? Bool, true)
        XCTAssertEqual(Set(try XCTUnwrap(sounds["zen"]).keys), ["m", "b"])
        XCTAssertEqual(sounds["zen"]?["b"] as? Bool, true)
        XCTAssertEqual(SoundLedger(data: ledger.data), ledger, "and it is read back as it was written")
        XCTAssertEqual(ledger.data, ledger.data, "the same bytes for the same sounds")
    }

    func testWhatCannotBeReadInTheStoreDoesNotTakeTheRestWithIt() throws {
        let good = sum("good")
        let json = """
        {"sounds": {
          "aurora": {"m": 1000, "name": "Rain.wav", "volume": 7, "size": 10, "sum": "\(good)"},
          "ocean": {"m": 1000, "name": "No sum.wav", "volume": 1, "size": 10},
          "campfire": {"m": 1000, "name": "Capitals.wav", "volume": 1, "size": 10, "sum": "\(good.uppercased())"},
          "sunset": {"m": 1000, "name": "Empty.wav", "volume": 1, "size": 0, "sum": "\(good)"},
          "forest": "not an entry",
          "storm": {"m": 2000, "x": true, "later": "a field of a later version"},
          "disco": {"m": 1000, "name": "No volume.wav", "size": 10, "sum": "\(good)"}
        }, "later": 1}
        """
        let ledger = try XCTUnwrap(SoundLedger(data: Data(json.utf8)))
        XCTAssertEqual(Set(ledger.entries.keys), ["aurora", "storm", "disco"])
        XCTAssertEqual(ledger.entries["aurora"]?.sound?.volume, 1, "a volume is brought into its range")
        XCTAssertEqual(ledger.entries["disco"]?.sound?.volume, 1)
        XCTAssertEqual(ledger.entries["storm"]?.isRemoval, true)
        XCTAssertNil(SoundLedger(data: Data("no JSON".utf8)))
    }

    // MARK: - Two devices

    func testASoundGivenOnOneDeviceArrivesOnTheOtherAndPlaysThere() async throws {
        let phone = device("phone"), mac = device("mac")
        let file = try audio("Rain on the roof.wav")
        await phone.give(file, to: "aurora")
        phone.model.setSoundVolume(0.4, for: "aurora")
        await phone.model.soundsSettled()
        await mac.refresh()

        let arrived = try XCTUnwrap(mac.model.sound(for: "aurora"))
        XCTAssertEqual(arrived.name, "Rain on the roof.wav", "under the name the file had where it was picked")
        XCTAssertEqual(arrived.volume, 0.4)
        XCTAssertEqual(mac.copy(of: "aurora"), try Data(contentsOf: file), "the very file")
        XCTAssertTrue(arrived.file.hasSuffix(".wav"), "the copy has the kind the file had")
        XCTAssertNil(mac.model.awaitedSound(for: "aurora"))

        await mac.model.start(try XCTUnwrap(ShowCatalog.show(id: "aurora")))
        XCTAssertEqual(mac.output.calls, [.play(file: arrived.file, volume: 0.4)])
        XCTAssertFalse(mac.model.soundIsMissing(for: "aurora"))
    }

    func testTheRecordIsSavedBeforeTheEntryIsWritten() async throws {
        let phone = device("phone")
        let file = try audio("Rain.wav")
        await phone.give(file, to: "aurora")

        XCTAssertEqual(store.events.list, ["save aurora", "write sounds.v1"])
        let record = try XCTUnwrap(cloud.records["aurora"], "the record is named by the show's id")
        XCTAssertEqual(record.data, try Data(contentsOf: file))
        XCTAssertEqual(record.sum, SoundSum.of(record.data), "with the file's SHA-256 beside it")
        let entry = try XCTUnwrap(store.sounds["aurora"])
        XCTAssertEqual(entry["sum"] as? String, record.sum)
        XCTAssertEqual(entry["size"] as? Int, record.data.count)
        XCTAssertEqual(entry["name"] as? String, "Rain.wav")
        XCTAssertEqual(entry["volume"] as? Double, 1)
        XCTAssertEqual(entry["m"] as? Double, ms)
    }

    func testABuiltInShowsSoundAndAnOwnShowsSoundHaveEntriesAlike() async throws {
        let phone = device("phone"), mac = device("mac")
        let own = phone.model.save(CustomShow(id: CustomShow.idPrefix + "evening", name: "Evening", steps: CustomShow.starterSteps))
        await phone.give(try audio("One.wav", seconds: 0.1), to: "ocean")
        await phone.give(try audio("Two.wav", seconds: 0.3), to: own.id)
        await mac.refresh()

        XCTAssertEqual(Set(store.sounds.keys), ["ocean", own.id])
        XCTAssertEqual(Set(cloud.records.keys), ["ocean", own.id])
        XCTAssertEqual(mac.model.sound(for: "ocean")?.name, "One.wav")
        XCTAssertEqual(mac.model.sound(for: own.id)?.name, "Two.wav")
    }

    func testADeviceWithAnotherFileForTheShowFetchesTheOneThatWasGivenLater() async throws {
        let phone = device("phone"), mac = device("mac")
        await mac.give(try audio("First.wav", seconds: 0.1), to: "aurora")
        mac.model.setSoundVolume(0.7, for: "aurora")
        await mac.model.soundsSettled()
        await phone.refresh()
        XCTAssertEqual(phone.model.sound(for: "aurora")?.name, "First.wav")

        clock.pass(60)
        let second = try audio("Second.wav", seconds: 0.3)
        await phone.give(second, to: "aurora")
        await mac.refresh()

        let arrived = try XCTUnwrap(mac.model.sound(for: "aurora"))
        XCTAssertEqual(arrived.name, "Second.wav")
        XCTAssertEqual(arrived.volume, 0.7, "another file for a show keeps the show's volume")
        XCTAssertEqual(mac.copy(of: "aurora"), try Data(contentsOf: second))
        XCTAssertEqual(mac.copies, [arrived.file], "the copy it replaces is deleted")
        XCTAssertEqual(cloud.records.count, 1, "one record for a show, whatever came before")
    }

    func testADeviceThatLostItsCopyFetchesItAgain() async throws {
        let phone = device("phone"), mac = device("mac")
        await phone.give(try audio(), to: "aurora")
        await mac.refresh()
        let copy = try XCTUnwrap(mac.model.sounds["aurora"])
        try FileManager.default.removeItem(at: mac.library.url(for: copy))
        XCTAssertTrue(mac.model.soundIsMissing(for: "aurora"))

        await mac.refresh()
        XCTAssertFalse(mac.model.soundIsMissing(for: "aurora"))
        XCTAssertEqual(mac.copy(of: "aurora"), cloud.records["aurora"]?.data)
    }

    func testARecordThatDoesNotMatchYetIsAskedForAgainAtTheNextMerge() async throws {
        let mac = device("mac")
        let old = Data("the file that was there before".utf8), new = try Data(contentsOf: try audio("New.wav"))
        // Another device has written the entry of a new file; the record the Mac finds is still the old one.
        cloud.records["aurora"] = .init(data: old, sum: SoundSum.of(old))
        try store.setSounds(["aurora": ["m": ms, "name": "New.wav", "volume": 0.5, "size": new.count, "sum": SoundSum.of(new)]])

        await mac.refresh()
        XCTAssertNil(mac.model.sound(for: "aurora"))
        XCTAssertEqual(mac.model.awaitedSound(for: "aurora"), "New.wav", "its screen can say that the sound is on its way")
        XCTAssertEqual(mac.copies, [])
        XCTAssertEqual(cloud.count("file"), 0, "a file that is not the one is not even downloaded")

        await mac.refresh()
        XCTAssertNil(mac.model.sound(for: "aurora"))
        XCTAssertEqual(cloud.count("sum"), 2, "asked for again")

        cloud.records["aurora"] = .init(data: new, sum: SoundSum.of(new))
        await mac.refresh()
        let arrived = try XCTUnwrap(mac.model.sound(for: "aurora"))
        XCTAssertEqual(arrived.name, "New.wav")
        XCTAssertEqual(arrived.volume, 0.5)
        XCTAssertEqual(mac.copy(of: "aurora"), new)
        XCTAssertNil(mac.model.awaitedSound(for: "aurora"))
        XCTAssertEqual(store.writes(of: SoundSync.key), 0, "a device that only took something in writes nothing")
    }

    func testAFileIsKeptOnlyIfItIsTheOneItsSumPromises() async throws {
        let mac = device("mac")
        let wanted = try Data(contentsOf: try audio("Wanted.wav"))
        // The record says it holds the file, and holds something else.
        cloud.records["aurora"] = .init(data: Data("something else".utf8), sum: SoundSum.of(wanted))
        try store.setSounds(["aurora": ["m": ms, "name": "Wanted.wav", "volume": 1, "size": wanted.count, "sum": SoundSum.of(wanted)]])

        await mac.refresh()
        XCTAssertEqual(cloud.count("file"), 1)
        XCTAssertNil(mac.model.sound(for: "aurora"))
        XCTAssertEqual(mac.copies, [], "nothing of it is kept")
    }

    func testChangingOnlyTheVolumeWritesOnlyTheEntry() async throws {
        let phone = device("phone"), mac = device("mac")
        await phone.give(try audio(), to: "aurora")
        await mac.refresh()
        await mac.model.start(try XCTUnwrap(ShowCatalog.show(id: "aurora")))
        let saves = cloud.count("save"), fetches = cloud.count("file")

        clock.pass(10)
        phone.model.setSoundVolume(0.9, for: "aurora")
        phone.model.setSoundVolume(0.6, for: "aurora")
        phone.model.setSoundVolume(0.3, for: "aurora")
        await phone.model.soundsSettled()
        XCTAssertEqual(cloud.count("save"), saves, "the file is not sent again")
        XCTAssertEqual(store.sounds["aurora"]?["volume"] as? Double, 0.3)
        XCTAssertEqual(store.writes(of: SoundSync.key), 2, "one write for where the slider came to rest")

        await mac.refresh()
        XCTAssertEqual(mac.model.sound(for: "aurora")?.volume, 0.3)
        XCTAssertEqual(cloud.count("file"), fetches, "and not fetched again")
        XCTAssertEqual(mac.output.calls.last, .volume(0.3), "a sound that plays there is turned down at once")
    }

    func testRemovingASoundWritesARemovalAndDeletesTheRecord() async throws {
        let phone = device("phone"), mac = device("mac")
        let own = phone.model.save(CustomShow(id: CustomShow.idPrefix + "evening", name: "Evening", steps: CustomShow.starterSteps))
        await phone.give(try audio(), to: own.id)
        await mac.refresh()
        XCTAssertEqual(mac.copies.count, 1)

        clock.pass(10)
        phone.model.removeSound(for: own.id)
        await phone.model.soundsSettled()
        XCTAssertEqual(store.sounds[own.id]?["x"] as? Bool, true)
        XCTAssertEqual(store.sounds[own.id]?["m"] as? Double, ms)
        XCTAssertNil(store.sounds[own.id]?["sum"])
        XCTAssertNil(cloud.records[own.id])

        await mac.refresh()
        XCTAssertNil(mac.model.sound(for: own.id))
        XCTAssertEqual(mac.copies, [], "its copy goes too")
        XCTAssertEqual(store.writes(of: SoundSync.key), 2, "the device that only followed wrote nothing")
        XCTAssertEqual(cloud.count("delete"), 1)
    }

    func testDeletingAShowTakesItsSoundFromEveryDevice() async throws {
        let phone = device("phone"), mac = device("mac")
        let own = phone.model.save(CustomShow(id: CustomShow.idPrefix + "evening", name: "Evening", steps: CustomShow.starterSteps))
        await phone.give(try audio(), to: own.id)
        await mac.refresh()
        XCTAssertNotNil(mac.model.sound(for: own.id))

        clock.pass(10)
        phone.model.deleteCustomShow(id: own.id)
        await phone.model.soundsSettled()
        XCTAssertNil(cloud.records[own.id])
        XCTAssertEqual(store.sounds[own.id]?["x"] as? Bool, true)

        await mac.refresh()
        XCTAssertNil(mac.model.customShow(id: own.id))
        XCTAssertNil(mac.model.sounds[own.id])
        XCTAssertEqual(mac.copies, [])
    }

    func testARecordThatAnotherDevicePutThereInTheMeantimeIsNotDeleted() async throws {
        let phone = device("phone")
        await phone.give(try audio("First.wav", seconds: 0.1), to: "aurora")

        // Without a network the removal is noted and the record stays for now.
        cloud.failure = .unavailable
        clock.pass(10)
        phone.model.removeSound(for: "aurora")
        await phone.model.soundsSettled()
        XCTAssertEqual(store.sounds["aurora"]?["b"] as? Bool, true)
        XCTAssertNotNil(cloud.records["aurora"])

        // Meanwhile another device gives the show another sound.
        clock.pass(10)
        let second = try Data(contentsOf: try audio("Second.wav", seconds: 0.3))
        cloud.records["aurora"] = .init(data: second, sum: SoundSum.of(second))
        try store.setSounds(["aurora": ["m": ms, "name": "Second.wav", "volume": 1, "size": second.count, "sum": SoundSum.of(second)]])

        cloud.failure = nil
        await phone.refresh()
        XCTAssertEqual(cloud.records["aurora"]?.data, second, "the other device's file is left alone")
        XCTAssertEqual(cloud.count("delete"), 0)
        XCTAssertEqual(phone.model.sound(for: "aurora")?.name, "Second.wav")
    }

    func testARecordThatCouldNotBeDeletedIsDeletedLaterEvenAfterARestart() async throws {
        let phone = device("phone")
        await phone.give(try audio(), to: "aurora")
        cloud.failure = .unavailable
        clock.pass(10)
        phone.model.removeSound(for: "aurora")
        await phone.model.soundsSettled()
        XCTAssertNotNil(cloud.records["aurora"])

        cloud.failure = nil
        let again = device("phone", defaults: phone.defaults)
        await again.refresh()
        XCTAssertNil(cloud.records["aurora"])
        XCTAssertNil(again.model.sound(for: "aurora"))
    }

    func testTheSoundOfAShowThatHasNotArrivedYetWaitsForIt() async throws {
        let phone = device("phone")
        let own = phone.model.save(CustomShow(id: CustomShow.idPrefix + "evening", name: "Evening", steps: CustomShow.starterSteps))
        await phone.give(try audio(), to: own.id)

        // On the Mac the key of the sounds arrives before the key of the shows.
        let early = FakeCloudStore()
        early.values[SoundSync.key] = store.values[SoundSync.key]
        let mac = device("mac", store: early)
        await mac.refresh()
        XCTAssertTrue(mac.model.sounds.isEmpty)
        XCTAssertEqual(cloud.count("file"), 0)

        early.values[ShowSync.key] = store.values[ShowSync.key]
        await mac.refresh()
        XCTAssertEqual(mac.model.customShows.map(\.id), [own.id])
        XCTAssertEqual(mac.model.sound(for: own.id)?.name, "Rain on the roof.wav")
        XCTAssertEqual(early.writes(of: SoundSync.key), 0)
    }

    func testWhatAPersonDoesHereWinsOverAnEntryFromAClockThatRunsAhead() async throws {
        let phone = device("phone")
        let data = try Data(contentsOf: try audio())
        // Written by a device whose clock is an hour ahead.
        let ahead = ms + 3_600_000
        cloud.records["aurora"] = .init(data: data, sum: SoundSum.of(data))
        try store.setSounds(["aurora": ["m": ahead, "name": "Rain.wav", "volume": 1, "size": data.count, "sum": SoundSum.of(data)]])
        await phone.refresh()
        XCTAssertNotNil(phone.model.sound(for: "aurora"))

        phone.model.setSoundVolume(0.5, for: "aurora")
        await phone.model.soundsSettled()
        XCTAssertEqual(store.sounds["aurora"]?["volume"] as? Double, 0.5)
        XCTAssertEqual(store.sounds["aurora"]?["m"] as? Double, ahead + 1)
        XCTAssertEqual(phone.model.sound(for: "aurora")?.volume, 0.5, "and it is not taken back at the next merge")
    }

    // MARK: - The sounds that come with the app (section 5)

    private func entry(_ showID: String) -> [String: AnyHashable]? {
        store.sounds[showID]?.compactMapValues { $0 as? AnyHashable }
    }

    func testABuiltInShowHasNoEntryUntilSomethingIsChanged() async throws {
        let phone = device("phone"), mac = device("mac")
        await phone.model.start(try XCTUnwrap(ShowCatalog.show(id: "campfire")))
        XCTAssertEqual(phone.output.played, ["campfire.mp3"])
        phone.model.setSoundVolume(0.4, for: "campfire")
        phone.model.setPlaysSounds(false)
        phone.model.setPlaysSounds(true)
        await phone.refresh()
        await mac.refresh()
        XCTAssertNil(store.values[SoundSync.key], "every device has these sounds; how loud, and the switch in Settings, belong to the device")
        XCTAssertEqual(cloud.asked, [], "and a sound that came with the app is never sent anywhere")
        XCTAssertEqual(mac.model.soundSetting(for: "campfire").volume, 1)
        phone.model.stopAll()
    }

    func testSwitchingABuiltInShowsSoundOffReachesTheOtherDevicesAndSoDoesSwitchingItOn() async throws {
        let phone = device("phone"), mac = device("mac")
        await mac.model.start(try XCTUnwrap(ShowCatalog.show(id: "zen")))
        phone.model.setSoundOn(false, for: "zen")
        await phone.refresh()
        XCTAssertEqual(entry("zen"), ["m": ms, "x": true])
        await mac.refresh()
        XCTAssertTrue(mac.model.soundSetting(for: "zen").isOff)
        XCTAssertEqual(mac.output.calls.last, .stop, "a show that plays there falls silent")

        clock.pass(10)
        mac.model.setSoundOn(true, for: "zen")
        await mac.refresh()
        XCTAssertEqual(entry("zen"), ["m": ms, "b": true], "it has the sound that came with the app")
        await phone.refresh()
        XCTAssertFalse(phone.model.soundSetting(for: "zen").isOff)
        XCTAssertEqual(store.writes(of: SoundSync.key), 2)
        XCTAssertEqual(cloud.asked, [], "no file is involved")
        mac.model.stopAll()
    }

    func testAnOwnFileThatIsSwitchedOffStaysForWhenItIsOnAgain() async throws {
        let phone = device("phone"), mac = device("mac")
        await phone.give(try audio("Rain.wav"), to: "ocean")
        await mac.refresh()
        clock.pass(10)
        phone.model.setSoundOn(false, for: "ocean")
        await phone.refresh()
        XCTAssertEqual(entry("ocean"), ["m": ms, "x": true])
        XCTAssertNotNil(cloud.records["ocean"], "off is not gone")
        await mac.refresh()
        XCTAssertTrue(mac.model.soundSetting(for: "ocean").isOff)
        XCTAssertEqual(mac.model.sound(for: "ocean")?.name, "Rain.wav")

        // Switched on again on the other device: the same file, and it need not travel again.
        clock.pass(10)
        mac.model.setSoundOn(true, for: "ocean")
        await mac.model.soundsSettled()
        XCTAssertEqual(store.sounds["ocean"]?["name"] as? String, "Rain.wav")
        await phone.refresh()
        XCTAssertFalse(phone.model.soundSetting(for: "ocean").isOff)
        XCTAssertEqual(phone.model.sound(for: "ocean")?.name, "Rain.wav")
        XCTAssertEqual(cloud.count("save"), 1)
        XCTAssertEqual(cloud.count("file"), 1)
        XCTAssertEqual(cloud.count("delete"), 0)
    }

    func testGoingBackToTheSoundThatCameWithTheAppDeletesTheRecordAndEveryCopy() async throws {
        let phone = device("phone"), mac = device("mac")
        await phone.give(try audio("Rain.wav"), to: "ocean")
        await mac.refresh()
        await mac.model.start(try XCTUnwrap(ShowCatalog.show(id: "ocean")))
        XCTAssertEqual(mac.copies.count, 1)

        clock.pass(10)
        phone.model.removeSound(for: "ocean")
        await phone.model.soundsSettled()
        XCTAssertEqual(entry("ocean"), ["m": ms, "b": true])
        XCTAssertNil(cloud.records["ocean"])
        XCTAssertEqual(phone.copies, [])

        await mac.refresh()
        XCTAssertEqual(mac.copies, [])
        XCTAssertEqual(mac.output.calls.last, .play(file: "ocean.mp3", volume: 1), "a show that plays there changes over at once")
        XCTAssertEqual(store.writes(of: SoundSync.key), 2, "the device that only followed wrote nothing")
        XCTAssertEqual(cloud.count("delete"), 1)
        mac.model.stopAll()
    }

    func testAFilePickedLaterOnAnotherDeviceWinsOverOffAndOverBack() async throws {
        let phone = device("phone"), mac = device("mac")
        phone.model.setSoundOn(false, for: "zen")
        phone.model.setSoundOn(false, for: "yoga")
        phone.model.setSoundOn(true, for: "yoga")
        await phone.refresh()
        await mac.refresh()
        clock.pass(10)
        await mac.give(try audio("Bells.wav"), to: "zen")
        await mac.give(try audio("Waves.wav", seconds: 0.3), to: "yoga")
        await phone.refresh()
        for (id, name) in ["zen": "Bells.wav", "yoga": "Waves.wav"] {
            XCTAssertEqual(phone.model.soundSetting(for: id).own?.name, name)
            XCTAssertFalse(phone.model.soundSetting(for: id).isOff, id)
        }
    }

    func testOffBackAndAFileOfTheSameMomentEndTheSameOnBothSides() {
        let off = SoundLedger(entries: ["zen": .init(modified: 2_000, sound: nil)])
        let back = SoundLedger(entries: ["zen": .init(modified: 2_000, sound: nil, cameWithApp: true)])
        let file = SoundLedger(entries: ["zen": .init(modified: 2_000, sound: sound("file"))])
        for (one, two, wins) in [(off, back, off), (off, file, off), (back, file, back)] {
            XCTAssertEqual(one.merged(with: two), wins)
            XCTAssertEqual(two.merged(with: one), wins)
        }
    }

    /// The entry says how the show is, and is not a removal to forget: without it the sound would be on.
    func testABuiltInShowThatIsSwitchedOffStaysOffForGood() async throws {
        let phone = device("phone")
        phone.model.setSoundOn(false, for: "zen")
        phone.model.setSoundOn(false, for: "yoga")
        phone.model.setSoundOn(true, for: "yoga")
        await phone.refresh()
        clock.pass(200 * 24 * 60 * 60)
        await phone.refresh()
        phone.model.setSoundOn(false, for: "ocean")
        await phone.refresh()
        XCTAssertEqual(Set(store.sounds.keys), ["zen", "ocean"], "that yoga has the sound it came with needs no entry after ninety days")
        let new = device("new")
        await new.refresh()
        XCTAssertTrue(new.model.soundSetting(for: "zen").isOff)
        XCTAssertFalse(new.model.soundSetting(for: "yoga").isOff)
    }

    func testAnOwnFileOnItsWayIsNotReplacedByTheSoundThatCameWithTheApp() async throws {
        let phone = device("phone"), mac = device("mac")
        await phone.give(try audio("Rain.wav"), to: "ocean")
        cloud.failure = .unavailable
        await mac.refresh()
        await mac.model.start(try XCTUnwrap(ShowCatalog.show(id: "ocean")))
        XCTAssertEqual(mac.output.calls, [], "the person chose another")
        XCTAssertEqual(mac.model.awaitedSound(for: "ocean"), "Rain.wav")

        // They need not wait for it.
        clock.pass(10)
        mac.model.removeSound(for: "ocean")
        XCTAssertEqual(mac.output.played, ["ocean.mp3"])
        XCTAssertNil(mac.model.awaitedSound(for: "ocean"))
        cloud.failure = nil
        await mac.refresh()
        XCTAssertNil(cloud.records["ocean"])
        mac.model.stopAll()
    }

    func testWhatIsSwitchedOffWhileICloudIsOffIsToldWhenItIsOnAgain() async throws {
        let phone = device("phone"), mac = device("mac")
        phone.model.setKeepsShowsInCloud(false)
        phone.model.setSoundOn(false, for: "zen")
        await phone.refresh()
        XCTAssertNil(store.values[SoundSync.key])
        phone.model.setKeepsShowsInCloud(true)
        await phone.model.soundsSettled()
        await mac.refresh()
        XCTAssertTrue(mac.model.soundSetting(for: "zen").isOff)
    }

    // MARK: - Beside a version of the app without those sounds

    /// The entries as such a version reads them: it knows no `b`, so an entry with it is none, and it
    /// leaves out what it cannot read when it writes.
    private func asReadBefore(_ sounds: [String: [String: Any]]) -> [String: [String: Any]] {
        sounds.filter { $0.value["x"] as? Bool == true || $0.value["sum"] != nil }
    }

    func testAnOlderVersionThatWritesItsOldEntryAgainIsAnsweredOnceAndNotForever() async throws {
        let phone = device("phone")
        await phone.give(try audio("Rain.wav"), to: "ocean")
        phone.model.setSoundOn(false, for: "zen")
        await phone.refresh()
        let old = try XCTUnwrap(store.sounds["ocean"]), record = try XCTUnwrap(cloud.records["ocean"])
        clock.pass(10)
        phone.model.removeSound(for: "ocean")
        await phone.model.soundsSettled()

        // The older app cannot read the entry, still has the file and tells of it again, as before.
        func olderAppMerges() throws {
            var sounds = asReadBefore(store.sounds)
            sounds["ocean"] = old
            try store.setSounds(sounds)
            cloud.records["ocean"] = record
        }
        try olderAppMerges()
        let writes = store.writes(of: SoundSync.key)
        for _ in 0..<5 {
            await phone.refresh()
            XCTAssertNil(phone.model.sound(for: "ocean"), "what the person did here holds here")
            XCTAssertEqual(phone.copies, [])
        }
        XCTAssertEqual(store.writes(of: SoundSync.key), writes, "two apps that are open do not write against each other for good")
        XCTAssertNotNil(cloud.records["ocean"], "and the older one is not left with an entry without a file")
        XCTAssertEqual(entry("zen")?["x"], true, "what it can read it keeps")

        // The next start of this app says it once more.
        let again = device("phone", defaults: phone.defaults)
        await again.refresh()
        XCTAssertEqual(store.sounds["ocean"]?["b"] as? Bool, true)
        XCTAssertNil(cloud.records["ocean"])
        XCTAssertNil(again.model.sound(for: "ocean"))
    }

    func testASoundAnOlderVersionRemovedIsSilenceHereAndNothingIsLost() async throws {
        let phone = device("phone")
        await phone.give(try audio("Rain.wav"), to: "ocean")
        clock.pass(10)
        // The older app has only "Remove the sound": a removal, and the record goes.
        try store.setSounds(["ocean": ["m": ms, "x": true]])
        cloud.records["ocean"] = nil
        await phone.refresh()
        XCTAssertTrue(phone.model.soundSetting(for: "ocean").isOff)
        XCTAssertEqual(phone.copies.count, 1)

        clock.pass(10)
        phone.model.setSoundOn(true, for: "ocean")
        await phone.model.soundsSettled()
        XCTAssertNotNil(cloud.records["ocean"], "the file is sent again before the entry says it is there")
        XCTAssertEqual(store.sounds["ocean"]?["name"] as? String, "Rain.wav")
    }

    // MARK: - When iCloud cannot take it

    func testWithoutRoomInICloudTheSoundStaysOnThisDeviceAndSettingsSaysSo() async throws {
        let phone = device("phone")
        cloud.saveFailure = .noRoom
        await phone.give(try audio(), to: "aurora")

        XCTAssertTrue(phone.model.cloudSoundsHaveNoRoom)
        XCTAssertFalse(phone.model.cloudSoundsTooLarge)
        XCTAssertNil(store.values[SoundSync.key], "no entry for a file that is not there")
        XCTAssertTrue(cloud.records.isEmpty)
        let kept = try XCTUnwrap(phone.model.sound(for: "aurora"))
        await phone.model.start(try XCTUnwrap(ShowCatalog.show(id: "aurora")))
        XCTAssertEqual(phone.output.played, [kept.file], "nothing else changes: the sound plays here")

        await phone.refresh()
        await phone.refresh()
        XCTAssertEqual(cloud.count("save"), 1, "the file is not sent again and again")
        XCTAssertTrue(phone.model.cloudSoundsHaveNoRoom)

        // The person made room, and turns the switch off and on.
        cloud.saveFailure = nil
        phone.model.setKeepsShowsInCloud(false)
        XCTAssertFalse(phone.model.cloudSoundsHaveNoRoom)
        phone.model.setKeepsShowsInCloud(true)
        await phone.model.soundsSettled()
        XCTAssertNotNil(cloud.records["aurora"])
        XCTAssertNotNil(store.sounds["aurora"])
        XCTAssertFalse(phone.model.cloudSoundsHaveNoRoom)
    }

    func testAnotherFileForTheShowIsOfferedToICloudAgain() async throws {
        let phone = device("phone")
        cloud.saveFailure = .noRoom
        await phone.give(try audio("Long.wav", seconds: 0.4), to: "aurora")
        XCTAssertTrue(phone.model.cloudSoundsHaveNoRoom)

        cloud.saveFailure = nil
        clock.pass(10)
        await phone.give(try audio("Short.wav", seconds: 0.1), to: "aurora")
        XCTAssertFalse(phone.model.cloudSoundsHaveNoRoom)
        XCTAssertEqual(store.sounds["aurora"]?["name"] as? String, "Short.wav")
    }

    func testAFileICloudDoesNotTakeStaysOnThisDeviceAndSettingsSaysSo() async throws {
        let phone = device("phone")
        cloud.saveFailure = .tooLarge
        await phone.give(try audio(), to: "aurora")
        XCTAssertTrue(phone.model.cloudSoundsTooLarge)
        XCTAssertFalse(phone.model.cloudSoundsHaveNoRoom)
        XCTAssertNil(store.values[SoundSync.key])
        XCTAssertNotNil(phone.model.sound(for: "aurora"))
    }

    func testASoundLargerThanICloudTakesIsNeverSent() {
        let sync = SoundSync(cloud: store, now: { self.clock.date })
        let large = sound("large", size: SoundSync.maxRecordBytes + 1)
        sync.noteSet(large, for: "aurora")
        let work = sync.merge(held: ["aurora": large], knows: { _ in true })
        XCTAssertTrue(work.isEmpty, "nothing to send")
        XCTAssertTrue(sync.hasTooLarge)
        XCTAssertNil(store.values[SoundSync.key], "and no entry for it")

        // One byte less is sent.
        let fits = sound("fits", size: SoundSync.maxRecordBytes)
        clock.pass(1)
        sync.noteSet(fits, for: "aurora")
        XCTAssertEqual(sync.merge(held: ["aurora": fits], knows: { _ in true }).save, ["aurora": fits])
        XCTAssertFalse(sync.hasTooLarge)
        XCTAssertLessThanOrEqual(SoundSync.maxRecordBytes, ShowSound.maxBytes)
        // What Settings says names the limit.
        XCTAssertEqual(SoundSync.maxRecordBytes, 50_000_000)
        XCTAssertTrue(L10n.syncSoundsTooLarge.contains("50 MB"))
    }

    func testWithoutAnAccountOrANetworkTheSoundStaysHereAndGoesLater() async throws {
        for failure in [SoundCloudError.noAccount, .unavailable] {
            let store = FakeCloudStore()
            cloud = FakeSoundCloud(events: store.events)
            let phone = Device("phone-\(failure)", in: root, store: store, cloud: cloud, clock: clock)
            cloud.failure = failure
            await phone.give(try audio(), to: "aurora")
            XCTAssertNil(store.values[SoundSync.key], "\(failure)")
            XCTAssertFalse(phone.model.cloudSoundsHaveNoRoom)
            XCTAssertFalse(phone.model.cloudSoundsTooLarge)
            let kept = try XCTUnwrap(phone.model.sound(for: "aurora"))
            await phone.model.start(try XCTUnwrap(ShowCatalog.show(id: "aurora")))
            XCTAssertEqual(phone.output.played, [kept.file], "the app works as before")

            cloud.failure = nil
            await phone.refresh()
            XCTAssertNotNil(cloud.records["aurora"], "\(failure)")
            XCTAssertNotNil(store.sounds["aurora"], "\(failure)")
        }
    }

    func testWithoutANetworkNothingIsFetchedAndNothingIsLost() async throws {
        let phone = device("phone"), mac = device("mac")
        await phone.give(try audio(), to: "aurora")
        cloud.failure = .unavailable
        await mac.refresh()
        XCTAssertNil(mac.model.sound(for: "aurora"))
        XCTAssertEqual(mac.model.awaitedSound(for: "aurora"), "Rain on the roof.wav")
        await mac.model.start(try XCTUnwrap(ShowCatalog.show(id: "aurora")))
        XCTAssertTrue(mac.model.isPlaying, "the show plays, silently")

        cloud.failure = nil
        await mac.refresh()
        XCTAssertNotNil(mac.model.sound(for: "aurora"))
        XCTAssertEqual(mac.output.played.count, 1, "and its sound joins when it is there")
    }

    // MARK: - The switch

    func testWithTheSwitchOffASoundStaysOnTheDeviceItWasAddedOn() async throws {
        let phone = device("phone"), mac = device("mac")
        phone.model.setKeepsShowsInCloud(false)
        await phone.give(try audio(), to: "aurora")
        XCTAssertNil(store.values[SoundSync.key])
        XCTAssertTrue(cloud.asked.isEmpty)
        XCTAssertFalse(phone.model.soundsGoToCloud)

        // Switched on, it goes; a device whose switch is off takes nothing in.
        clock.pass(60)
        phone.model.setKeepsShowsInCloud(true)
        await phone.model.soundsSettled()
        XCTAssertNotNil(cloud.records["aurora"])
        XCTAssertNotNil(store.sounds["aurora"])
        XCTAssertTrue(phone.model.soundsGoToCloud)

        mac.model.setKeepsShowsInCloud(false)
        let asked = cloud.asked.count
        await mac.refresh()
        XCTAssertNil(mac.model.sound(for: "aurora"))
        XCTAssertEqual(cloud.asked.count, asked)
        mac.model.setKeepsShowsInCloud(true)
        await mac.model.soundsSettled()
        XCTAssertNotNil(mac.model.sound(for: "aurora"))
    }

    func testARemovalMadeWhileTheSwitchWasOffIsToldWhenItIsOnAgain() async throws {
        let phone = device("phone"), mac = device("mac")
        await phone.give(try audio(), to: "aurora")
        await mac.refresh()
        phone.model.setKeepsShowsInCloud(false)
        clock.pass(60)
        phone.model.removeSound(for: "aurora")
        await phone.model.soundsSettled()
        XCTAssertNotNil(cloud.records["aurora"], "nothing is touched while the switch is off")

        phone.model.setKeepsShowsInCloud(true)
        await phone.model.soundsSettled()
        XCTAssertNil(cloud.records["aurora"])
        await mac.refresh()
        XCTAssertNil(mac.model.sound(for: "aurora"))
    }

    func testAnAppWithoutAPlaceForSoundsInICloudKeepsThemOnTheDevice() async throws {
        let phone = Device("phone", in: root, store: store, cloud: nil, clock: clock)
        await phone.give(try audio(), to: "aurora")
        XCTAssertNil(store.values[SoundSync.key])
        XCTAssertFalse(phone.model.syncsSounds)
        XCTAssertFalse(phone.model.soundsGoToCloud)
        XCTAssertNotNil(phone.model.sound(for: "aurora"))
    }

    // MARK: - What a device remembers

    func testASoundFromBeforeTheyWereSyncedIsTakenAlong() async throws {
        // Added by a version of the app that kept neither sum nor size.
        let library = SoundLibrary(directory: root.appendingPathComponent("phone").appendingPathComponent("Sounds", isDirectory: true))
        var before = try library.adopt(try audio("From before.wav"), for: "aurora")
        before.sum = nil
        before.size = nil
        library.save(["aurora": before])

        let phone = device("phone")
        await phone.model.soundsSettled()
        XCTAssertEqual(phone.model.sounds["aurora"]?.sum, cloud.records["aurora"]?.sum)
        XCTAssertNotNil(phone.model.sounds["aurora"]?.size)
        XCTAssertEqual(store.sounds["aurora"]?["name"] as? String, "From before.wav")
        XCTAssertEqual(library.load()["aurora"]?.sum, cloud.records["aurora"]?.sum, "and they are kept from now on")
    }

    func testWhatTheDeviceRemembersSurvivesARestart() async throws {
        let phone = device("phone")
        await phone.give(try audio(), to: "aurora")
        let again = device("phone", defaults: phone.defaults)
        await again.refresh()
        XCTAssertEqual(again.model.sound(for: "aurora"), phone.model.sound(for: "aurora"))
        XCTAssertEqual(cloud.count("save"), 1, "nothing is sent twice")
        XCTAssertEqual(store.writes(of: SoundSync.key), 1)
    }

    func testARecordThatWasSavedIsNotSentAgainWhenTheAppWasClosedBeforeItsEntryWasWritten() {
        var kept: Data?
        let sync = SoundSync(cloud: store, now: { self.clock.date })
        sync.onStateChanged = { kept = $0 }
        let rain = sound("rain")
        sync.noteSet(rain, for: "aurora")
        XCTAssertEqual(sync.merge(held: ["aurora": rain], knows: { _ in true }).save, ["aurora": rain])
        sync.recordSaved(for: "aurora", sum: rain.sum)

        let again = SoundSync(cloud: store, state: kept, now: { self.clock.date })
        XCTAssertTrue(again.merge(held: ["aurora": rain], knows: { _ in true }).isEmpty)
        XCTAssertEqual(store.sounds["aurora"]?["sum"] as? String, rain.sum)
    }

    func testADeviceThatOnlyPlaysNotesNothingAndWritesNothing() throws {
        let rain = sound("rain")
        try store.setSounds(["aurora": ["m": ms, "name": rain.name, "volume": 1, "size": rain.size, "sum": rain.sum]])
        let sync = SoundSync(cloud: store, writes: false, now: { self.clock.date })
        clock.pass(60)
        sync.noteSet(sound("other"), for: "aurora")
        sync.noteRemoved(for: "aurora")
        let work = sync.merge(held: ["ocean": sound("kept here")], knows: { _ in true })
        XCTAssertEqual(work, SoundSync.Work(fetch: ["aurora": rain]))
        XCTAssertEqual(store.writes(of: SoundSync.key), 0)
    }

    // MARK: - CloudKit, as far as it can be tried without an account
    #if canImport(CloudKit)

    func testAnAppIsAllowedCloudKitOnlyWithTheServiceAndThisContainer() {
        let container = CloudKitSounds.container
        XCTAssertEqual(container, "iCloud.com.xfreebird.lightofhuedot")
        XCTAssertTrue(CloudEntitlement.allows([
            CloudEntitlement.services: ["CloudKit"], CloudEntitlement.containers: [container],
        ], container: container))
        XCTAssertTrue(CloudEntitlement.allows([
            CloudEntitlement.services: "*", CloudEntitlement.containers: ["iCloud.other", container],
        ], container: container), "a development profile grants every service")
        XCTAssertFalse(CloudEntitlement.allows([:], container: container), "an unsigned build")
        XCTAssertFalse(CloudEntitlement.allows([CloudEntitlement.services: ["CloudKit"]], container: container))
        XCTAssertFalse(CloudEntitlement.allows([
            CloudEntitlement.services: ["CloudKit"], CloudEntitlement.containers: ["iCloud.com.example.theirs"],
        ], container: container), "somebody else's container")
        XCTAssertFalse(CloudEntitlement.allows([
            CloudEntitlement.services: ["CloudDocuments"], CloudEntitlement.containers: [container],
        ], container: container))
    }

    func testTheEntitlementsOfAProvisioningProfileAreReadFromInsideItsEnvelope() throws {
        let list: [String: Any] = ["Name": "A profile", "Entitlements": [
            CloudEntitlement.services: "*", CloudEntitlement.containers: [CloudKitSounds.container],
        ]]
        var profile = Data([0x30, 0x82, 0x1f, 0x00, 0xff, 0x00])
        profile.append(try PropertyListSerialization.data(fromPropertyList: list, format: .xml, options: 0))
        profile.append(Data([0x00, 0xa0, 0x82, 0xff]))
        XCTAssertTrue(CloudEntitlement.allows(CloudEntitlement.entitlements(inProfile: profile), container: CloudKitSounds.container))
        XCTAssertTrue(CloudEntitlement.entitlements(inProfile: Data("no profile".utf8)).isEmpty)
    }

    func testCloudKitsErrorsBecomeWhatTheAppDoesAboutThem() {
        XCTAssertEqual(CloudKitSounds.translated(.quotaExceeded), .noRoom)
        XCTAssertEqual(CloudKitSounds.translated(.limitExceeded), .tooLarge)
        XCTAssertEqual(CloudKitSounds.translated(.notAuthenticated), .noAccount)
        XCTAssertEqual(CloudKitSounds.translated(.accountTemporarilyUnavailable), .noAccount)
        XCTAssertEqual(CloudKitSounds.translated(.networkUnavailable), .unavailable)
        XCTAssertEqual(CloudKitSounds.translated(.networkFailure), .unavailable)
        XCTAssertEqual(CloudKitSounds.translated(.serviceUnavailable), .unavailable)
        XCTAssertEqual(CloudKitSounds.translated(.partialFailure, inner: CKError(.quotaExceeded)), .noRoom)
        XCTAssertEqual(CloudKitSounds.translated(CKError(.quotaExceeded)), .noRoom)
        XCTAssertEqual(CloudKitSounds.translated(URLError(.notConnectedToInternet)), .unavailable)
        XCTAssertEqual(CloudKitSounds.recordType, "ShowSound")
        XCTAssertEqual([CloudKitSounds.fileField, CloudKitSounds.sumField], ["file", "sum"])
    }
    #endif
}
