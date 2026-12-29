import Foundation

/// Keeping the shows a person made the same on all their Apple devices. The rules are set down in
/// spec/show-link.md, section 6; every Apple app of Light of Huedot follows them, so they all read one store.
///
/// Nothing here knows about iCloud itself or about the clock: both are handed in, so the merge can be tested
/// with two "devices" and one store that is only a dictionary.

/// Where the shows are kept between devices. In the app this is iCloud's key-value store.
protocol CloudStore: AnyObject {
    /// What is kept under `key`, as this device last received it.
    func data(forKey key: String) -> Data?
    func set(_ data: Data, forKey key: String)
}

/// One line of a ledger: a thing as it last was, with the time it changed, or the time it was removed.
protocol LedgerEntry: Equatable {
    /// When the thing was last changed, or when it was removed: milliseconds since 1970.
    var modified: Double { get }
    /// This entry says that the thing was removed.
    var isRemoval: Bool { get }
    /// Of two different versions of the same moment, neither of them a removal: whether this is the one
    /// to keep. Any choice will do, as long as every device makes the same one.
    func outranks(_ other: Self) -> Bool
}

/// The rules by which what two devices know becomes one (spec/show-link.md, section 6): for each thing
/// the newer entry wins, on a tie a removal wins, and removals are kept for 90 days. The shows are merged
/// by them, and so is what is kept about their sounds (spec/show-sound.md, section 4).
enum Ledger {
    /// A removal is kept this long, so that a device that was away does not bring the thing back.
    static let removalsKeptMs: Double = 90 * 24 * 60 * 60 * 1_000

    static func newer<Entry: LedgerEntry>(_ a: Entry, _ b: Entry) -> Entry {
        if a == b { return a }
        if a.modified != b.modified { return a.modified > b.modified ? a : b }
        if a.isRemoval != b.isRemoval { return a.isRemoval ? a : b }
        return a.outranks(b) ? a : b
    }

    /// The two as one.
    static func merged<Entry: LedgerEntry>(_ mine: [String: Entry], with theirs: [String: Entry]) -> [String: Entry] {
        var result = mine
        for (id, entry) in theirs {
            result[id] = result[id].map { newer($0, entry) } ?? entry
        }
        return result
    }

    /// The entries without the removals that are older than they need to be kept.
    static func pruned<Entry: LedgerEntry>(_ entries: [String: Entry], now: Double) -> [String: Entry] {
        entries.filter { !$0.value.isRemoval || now - $0.value.modified <= removalsKeptMs }
    }

    /// True when `mine` knows something that `theirs` does not, or knows it more recently.
    static func adds<Entry: LedgerEntry>(_ mine: [String: Entry], to theirs: [String: Entry]) -> Bool {
        mine.contains { id, entry in
            guard let other = theirs[id] else { return true }
            return entry != other && newer(entry, other) == entry
        }
    }
}

/// Every show a person made with the time it last changed, and every show they deleted with the time they
/// did. A device keeps one of these for itself, and iCloud keeps one for all of them.
struct ShowLedger: Equatable {
    struct Entry: LedgerEntry {
        /// When the show was last changed, or when it was deleted: milliseconds since 1970.
        var modified: Double
        /// The show, or nil when this entry says the show was deleted.
        var show: CustomShow?

        var isDeletion: Bool { show == nil }
        var isRemoval: Bool { isDeletion }

        func outranks(_ other: Entry) -> Bool {
            guard let mine = show, let theirs = other.show else { return true }
            return ShowLink.json(for: mine) >= ShowLink.json(for: theirs)
        }
    }

    /// A deletion is kept this long, so that a device that was away does not bring the show back.
    static let deletionsKeptMs = Ledger.removalsKeptMs

    var entries: [String: Entry] = [:]

    /// The two ledgers as one. For each show the entry that is newer wins; when both are of the same moment
    /// a deletion wins.
    func merged(with other: ShowLedger) -> ShowLedger {
        ShowLedger(entries: Ledger.merged(entries, with: other.entries))
    }

    /// This ledger without the deletions that are older than they need to be kept.
    func pruned(now: Double) -> ShowLedger {
        ShowLedger(entries: Ledger.pruned(entries, now: now))
    }

    /// Brings the ledger in line with the list on the device, which is what the screens changed: a show that
    /// is new or different gets the time `now`, and so does the deletion of one that is no longer in the list.
    mutating func note(_ local: [CustomShow], now: Double) {
        var seen = Set<String>()
        for show in local {
            seen.insert(show.id)
            if entries[show.id]?.show != show {
                entries[show.id] = Entry(modified: now, show: show)
            }
        }
        for (id, entry) in entries where !entry.isDeletion && !seen.contains(id) {
            entries[id] = Entry(modified: now, show: nil)
        }
    }

    /// The list a device shows once this ledger holds: shows keep their places, deleted ones go, and shows
    /// that came from another device follow at the end, the one made first before the others.
    func applied(to local: [CustomShow]) -> [CustomShow] {
        let known = Set(local.map(\.id))
        let kept = local.compactMap { show -> CustomShow? in
            guard let entry = entries[show.id] else { return show }
            return entry.show
        }
        let arrived = entries
            .filter { !known.contains($0.key) && !$0.value.isDeletion }
            .sorted { ($0.value.modified, $0.key) < ($1.value.modified, $1.key) }
            .compactMap(\.value.show)
        return kept + arrived
    }

    /// True when this ledger knows something that `other` does not, or knows it more recently.
    func adds(to other: ShowLedger) -> Bool {
        Ledger.adds(entries, to: other.entries)
    }
}

/// The form a ledger has in iCloud and on the device:
///
///     {"shows": {"<id>": {"m": 1766870000000, "show": {"id": …, "name": …, "steps": […]}},
///                "<id>": {"m": 1766870000000, "x": true}}}
extension ShowLedger {
    private struct Document: Codable {
        var shows: [String: Record]
    }

    private struct Record: Codable {
        var m: Double
        var show: CustomShow?
        var x: Bool?
    }

    /// One entry that cannot be read (written by a later version, say) must not take the others with it.
    private struct Lenient: Decodable {
        var shows: [String: Record]

        private struct Maybe: Decodable {
            let record: Record?
            init(from decoder: Decoder) throws {
                record = try? Record(from: decoder)
            }
        }

        private enum CodingKeys: String, CodingKey {
            case shows
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            shows = try container.decode([String: Maybe].self, forKey: .shows).compactMapValues(\.record)
        }
    }

    init?(data: Data) {
        guard let document = try? JSONDecoder().decode(Lenient.self, from: data) else { return nil }
        var entries: [String: Entry] = [:]
        for (id, record) in document.shows where id.hasPrefix(CustomShow.idPrefix) && record.m.isFinite {
            if record.x == true {
                entries[id] = Entry(modified: record.m, show: nil)
            } else if var show = record.show {
                show.id = id
                entries[id] = Entry(modified: record.m, show: show.sanitized)
            }
        }
        self.init(entries: entries)
    }

    var data: Data {
        let records = entries.mapValues { entry in
            Record(m: entry.modified.rounded(), show: entry.show, x: entry.isDeletion ? true : nil)
        }
        let encoder = JSONEncoder()
        // The same bytes for the same shows, so that nothing is written when nothing changed.
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return (try? encoder.encode(Document(shows: records))) ?? Data()
    }
}

/// One device's part in keeping the shows the same everywhere: it remembers when each show changed here,
/// takes in what the other devices wrote, and writes what this one has to add.
final class ShowSync {
    /// The one key in iCloud's key-value store.
    static let key = "shows.v1"
    /// iCloud's key-value store holds one megabyte for an app, the key's name included. A little under that.
    static let maxBytes = 1_000_000

    private let cloud: CloudStore
    private let now: () -> Date
    /// False on a device that only shows what the others made (Apple TV, Apple Watch): it never writes.
    private let writes: Bool
    /// What this device knows. It is kept on the device as well, see `onLedgerChanged`.
    private(set) var ledger: ShowLedger
    /// The switch in Settings. While it is off the store is neither read nor written.
    var isOn: Bool
    /// The shows did not fit the last time they were to be written, so they were not.
    private(set) var isFull = false
    /// Called with the ledger whenever it changed, to keep it on the device.
    var onLedgerChanged: ((ShowLedger) -> Void)?

    init(cloud: CloudStore, ledger: ShowLedger = ShowLedger(), isOn: Bool = true, writes: Bool = true, now: @escaping () -> Date = Date.init) {
        self.cloud = cloud
        self.ledger = ledger
        self.isOn = isOn
        self.writes = writes
        self.now = now
    }

    /// Call at launch, when the app comes to the front, when iCloud says the store changed, and after every
    /// save and delete, with the list as it is on the device. Returns the list as it should be now.
    func merge(_ local: [CustomShow]) -> [CustomShow] {
        let time = (now().timeIntervalSince1970 * 1_000).rounded()
        var mine = ledger
        if writes {
            mine.note(local, now: time)
        }
        guard isOn else {
            // What changes here while the switch is off is still remembered with its time, for when it is on again.
            isFull = false
            keep(mine)
            return local
        }
        let theirs = cloud.data(forKey: Self.key).flatMap(ShowLedger.init(data:)) ?? ShowLedger()
        let merged = mine.merged(with: theirs).pruned(now: time)
        keep(merged)
        if writes {
            let data = merged.data
            isFull = data.count > Self.maxBytes
            // Only when this device has something to add: two devices must not write the same thing back and forth.
            if !isFull, merged.adds(to: theirs) {
                cloud.set(data, forKey: Self.key)
            }
        }
        return merged.applied(to: local)
    }

    private func keep(_ next: ShowLedger) {
        guard next != ledger else { return }
        ledger = next
        onLedgerChanged?(next)
    }
}

#if canImport(Darwin)
/// iCloud's key-value store. It works without an iCloud account too: then it keeps what it is given on
/// the device and sends nothing anywhere.
final class ICloudShowStore: CloudStore {
    private let store: NSUbiquitousKeyValueStore
    private var observer: NSObjectProtocol?

    init(store: NSUbiquitousKeyValueStore = .default) {
        self.store = store
    }

    deinit {
        if let observer {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    /// Whether this device is signed in to iCloud at all.
    static var isAccountAvailable: Bool {
        FileManager.default.ubiquityIdentityToken != nil
    }

    func data(forKey key: String) -> Data? {
        // An app that wrote the JSON as text is read as well.
        store.data(forKey: key) ?? store.string(forKey: key).map { Data($0.utf8) }
    }

    func set(_ data: Data, forKey key: String) {
        store.set(data, forKey: key)
    }

    /// Starts listening for what other devices write and asks iCloud for the latest. `changed` is called on
    /// the main thread whenever something new has arrived.
    func start(changed: @escaping @MainActor () -> Void) {
        guard observer == nil else { return }
        observer = NotificationCenter.default.addObserver(
            forName: NSUbiquitousKeyValueStore.didChangeExternallyNotification,
            object: store,
            queue: .main
        ) { _ in
            MainActor.assumeIsolated { changed() }
        }
        store.synchronize()
    }
}
#endif
