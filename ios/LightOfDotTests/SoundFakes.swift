import XCTest
@testable import LightOfDot

// What the tests of sounds put in place of the player, of iCloud and of the website, so that none of
// them needs a loudspeaker, an iCloud account or a network.

/// Stands in for the player: it notes what it is told.
@MainActor
final class FakeSoundOutput: ShowSoundOutput {
    enum Call: Equatable {
        case play(file: String, volume: Double)
        case pause, resume, stop
        case volume(Double)
    }

    var calls: [Call] = []
    /// Whether this "device" can play the files it is asked about.
    var playable = true
    var onEvent: ((ShowSoundEvent) -> Void)?
    private var hasCue = false
    private var isPaused = false
    private var volume = 1.0

    var isSounding: Bool { hasCue && !isPaused && volume > 0 }

    /// The files that were played, in order.
    var played: [String] {
        calls.compactMap { call in
            if case .play(let file, _) = call { return file }
            return nil
        }
    }

    func canPlay(_ url: URL) async -> Bool { playable }

    func play(_ url: URL, volume: Double, title: String, place: String) {
        calls.append(.play(file: url.lastPathComponent, volume: volume))
        hasCue = true
        isPaused = false
        self.volume = volume
    }

    func pause() {
        calls.append(.pause)
        isPaused = true
    }

    func resume() {
        calls.append(.resume)
        isPaused = false
    }

    func setVolume(_ volume: Double) {
        calls.append(.volume(volume))
        self.volume = volume
    }

    func describe(title: String, place: String) {}

    func stop() {
        calls.append(.stop)
        hasCue = false
    }
}

/// Holds something back until the test lets it through, as a slow network would.
@MainActor
final class Gate {
    private var waiting: CheckedContinuation<Void, Never>?
    private var isOpen = false

    /// Returns once the gate is open.
    func pass() async {
        guard !isOpen else { return }
        await withCheckedContinuation { waiting = $0 }
    }

    /// Lets through what waits, once something does, and everything after it.
    func open() async {
        while waiting == nil {
            await Task.yield()
        }
        isOpen = true
        waiting?.resume()
        waiting = nil
    }
}

/// What happened to iCloud, in the order it happened: "write sounds.v1", "save aurora", "delete aurora".
final class CloudEvents {
    var list: [String] = []
}

/// iCloud's key-value store, as far as the app uses it: a dictionary that all "devices" of a test share.
final class FakeCloudStore: CloudStore {
    var values: [String: Data] = [:]
    let events: CloudEvents

    init(events: CloudEvents = CloudEvents()) {
        self.events = events
    }

    func data(forKey key: String) -> Data? {
        values[key]
    }

    func set(_ data: Data, forKey key: String) {
        values[key] = data
        events.list.append("write " + key)
    }

    /// How often this key was written.
    func writes(of key: String) -> Int {
        events.list.filter { $0 == "write " + key }.count
    }

    /// The entries under `sounds.v1`, as any app would read them.
    var sounds: [String: [String: Any]] {
        guard let data = values[SoundSync.key],
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let sounds = object["sounds"] as? [String: [String: Any]] else { return [:] }
        return sounds
    }

    /// Writes the entries under `sounds.v1` as another device would have.
    func setSounds(_ sounds: [String: [String: Any]]) throws {
        values[SoundSync.key] = try JSONSerialization.data(withJSONObject: ["sounds": sounds])
    }
}

/// The person's private iCloud database, as far as the sounds use it: records by name, in memory.
@MainActor
final class FakeSoundCloud: SoundCloud {
    struct Record: Equatable {
        var data: Data
        var sum: String
    }

    var records: [String: Record] = [:]
    /// Everything that was asked, in order: "sum aurora", "file aurora", "save aurora", "delete aurora".
    var asked: [String] = []
    /// What every request fails with while this is set: no account, no network.
    var failure: SoundCloudError?
    /// What saving fails with while this is set: no room, too large.
    var saveFailure: SoundCloudError?
    /// While this is set a file waits here before it is handed over.
    var gate: Gate?
    let events: CloudEvents
    private let staging: URL

    init(events: CloudEvents = CloudEvents()) {
        self.events = events
        staging = FileManager.default.temporaryDirectory.appendingPathComponent("fake-icloud-\(UUID().uuidString)", isDirectory: true)
    }

    deinit {
        try? FileManager.default.removeItem(at: staging)
    }

    func count(_ request: String) -> Int {
        asked.filter { $0.hasPrefix(request + " ") }.count
    }

    func sum(of name: String) async throws -> String? {
        asked.append("sum " + name)
        if let failure { throw failure }
        return records[name]?.sum
    }

    func file(of name: String) async throws -> URL? {
        asked.append("file " + name)
        await gate?.pass()
        if let failure { throw failure }
        guard let record = records[name] else { return nil }
        // As CloudKit does: in a place that is not the app's to keep.
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
        let file = staging.appendingPathComponent(UUID().uuidString)
        try record.data.write(to: file)
        return file
    }

    func save(_ file: URL, sum: String, as name: String) async throws {
        asked.append("save " + name)
        if let failure = failure ?? saveFailure { throw failure }
        records[name] = Record(data: try Data(contentsOf: file), sum: sum)
        events.list.append("save " + name)
    }

    func delete(_ name: String) async throws {
        asked.append("delete " + name)
        if let failure { throw failure }
        records[name] = nil
        events.list.append("delete " + name)
    }
}

/// Stands in for the website: it answers with what it was given, and notes what it was asked.
@MainActor
final class FakeSoundFetcher: SoundFetcher {
    /// What the "website" has under each address.
    var files: [URL: Data] = [:]
    /// What every fetch fails with while this is set.
    var failure: SoundFetchError?
    /// Every fetch that was asked for: the address, and the number of bytes after which to stop.
    var asked: [(url: URL, limit: Int)] = []
    /// While this is set a fetch waits here, as a slow network would make it.
    var gate: Gate?

    func fetch(_ url: URL, limit: Int) async throws -> Data {
        asked.append((url, limit))
        await gate?.pass()
        if let failure { throw failure }
        guard let data = files[url] else { throw SoundFetchError.notFound }
        return data
    }
}

final class TestClock {
    var date = Date(timeIntervalSince1970: 1_800_000_000)

    func pass(_ seconds: TimeInterval) {
        date += seconds
    }
}
