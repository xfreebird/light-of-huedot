import Foundation

/// Keeping the sounds of shows the same on a person's Apple devices. The rules are set down in
/// spec/show-sound.md, section 4.
///
/// Two things are in iCloud. Its key-value store says which shows have a sound: one entry for each, merged
/// by the rules the shows are merged by (`Ledger`). The audio file is a record in the person's private
/// iCloud database, named by the show's id. A device saves the record first and writes the entry after
/// it, so an entry never promises a file that was not sent.
///
/// Nothing here knows iCloud, the clock or the files: the store and the time are handed in, and what is
/// to be fetched, saved and deleted comes out as work for the app to do (`SoundSync.Work`). So the whole
/// of it is tested with two "devices", a dictionary for the store and a stand-in for the database.

/// The person's private iCloud database, as far as the sounds of shows use it: one record for each show
/// that has a sound, named by the show's id, holding the audio file and its SHA-256. Records are fetched,
/// saved and deleted by name and in no other way. In the app this is CloudKit; tests put a stand-in here.
@MainActor
protocol SoundCloud: AnyObject {
    /// The SHA-256 the record of this name carries, without its file. Nil when there is no such record.
    func sum(of name: String) async throws -> String?
    /// The audio file of the record of this name, in a place that is not the app's to keep: it is copied
    /// at once. Nil when there is no such record.
    func file(of name: String) async throws -> URL?
    /// Saves the record of this name with this file and its SHA-256, in place of whatever was there.
    func save(_ file: URL, sum: String, as name: String) async throws
    /// Deletes the record of this name. That there was none is no error.
    func delete(_ name: String) async throws
}

/// Why iCloud did not do what it was asked.
enum SoundCloudError: Error, Equatable {
    /// This device is not signed in to iCloud.
    case noAccount
    /// The person's iCloud storage has no room for the file.
    case noRoom
    /// iCloud does not take a file of this size.
    case tooLarge
    /// Anything else: no network, or iCloud does not answer.
    case unavailable
}

/// Which shows have a sound, each with the time that last changed, and which had theirs removed, with
/// the time that was done. A device keeps one of these for itself, and iCloud keeps one for all of them.
struct SoundLedger: Equatable {
    /// A show's sound as the devices tell each other about it. The file is not here: it is the record
    /// named by the show's id.
    struct Sound: Equatable, Sendable {
        /// The name the file had when it was picked. Only for showing.
        var name: String
        /// From 0 to 1.
        var volume: Double
        /// The file's size in bytes.
        var size: Int
        /// The file's SHA-256, as 64 hexadecimal digits in lower case.
        var sum: String
    }

    struct Entry: LedgerEntry {
        /// When the sound was last changed, or when it was removed: milliseconds since 1970.
        var modified: Double
        /// The sound, or nil when this entry says that the show's sound was removed. For a built-in show
        /// that is: its sound was switched off (section 5).
        var sound: Sound?
        /// The person went back to the sound a built-in show came with. There is no `sound` then.
        var cameWithApp = false

        private var rank: Int { sound != nil ? 0 : cameWithApp ? 1 : 2 }

        /// There is no file of the person's own for this show any more, or it is switched off.
        var isRemoval: Bool { sound == nil }

        func outranks(_ other: Entry) -> Bool {
            // In the same moment off wins over back to the sound that came with the app, and that over a
            // file.
            guard let mine = sound, let theirs = other.sound else { return rank >= other.rank }
            return (mine.sum, mine.name, mine.size, mine.volume) >= (theirs.sum, theirs.name, theirs.size, theirs.volume)
        }
    }

    /// By the show's id.
    var entries: [String: Entry] = [:]

    /// The two ledgers as one: for each show the newer entry wins, and on a tie a removal wins.
    func merged(with other: SoundLedger) -> SoundLedger {
        SoundLedger(entries: Ledger.merged(entries, with: other.entries))
    }

    /// This ledger without the removals that are older than they need to be kept. That a built-in
    /// show's sound is switched off is no removal to forget: without its entry the sound would be on again.
    func pruned(now: Double) -> SoundLedger {
        let off = entries.filter { $0.value.isRemoval && !$0.value.cameWithApp && BuiltInSounds.of($0.key) != nil }
        return SoundLedger(entries: Ledger.pruned(entries, now: now).merging(off) { kept, _ in kept })
    }

    /// True when this ledger knows something that `other` does not, or knows it more recently.
    func adds(to other: SoundLedger) -> Bool {
        Ledger.adds(entries, to: other.entries)
    }
}

/// The form a ledger has in iCloud:
///
///     {"sounds": {"<show id>": {"m": 1766870000000, "name": "Rain.m4a", "volume": 0.8, "size": 412345, "sum": "<sha256>"},
///                 "<show id>": {"m": 1766870000000, "x": true},
///                 "<built-in show's id>": {"m": 1766870000000, "b": true}}}
extension SoundLedger {
    fileprivate struct Record: Codable {
        var m: Double
        var name: String?
        var volume: Double?
        var size: Int?
        var sum: String?
        var x: Bool?
        var b: Bool?

        init(_ entry: Entry) {
            m = entry.modified.rounded()
            name = entry.sound?.name
            volume = entry.sound?.volume
            size = entry.sound?.size
            sum = entry.sound?.sum
            x = entry.isRemoval && !entry.cameWithApp ? true : nil
            b = entry.cameWithApp ? true : nil
        }

        /// What this record says, or nil when it is not as the contract has it.
        var entry: Entry? {
            guard m.isFinite else { return nil }
            if x == true { return Entry(modified: m, sound: nil) }
            if b == true { return Entry(modified: m, sound: nil, cameWithApp: true) }
            guard let name, let size, let sum, size > 0, size <= ShowSound.maxBytes, ShowSound.isSum(sum) else { return nil }
            let volume = volume.flatMap { $0.isFinite ? $0 : nil } ?? 1
            return Entry(modified: m, sound: Sound(
                name: String(name.prefix(255)),
                volume: min(max(volume, ShowSound.volumeRange.lowerBound), ShowSound.volumeRange.upperBound),
                size: size,
                sum: sum
            ))
        }
    }

    /// One entry that cannot be read (written by a later version, say) must not take the others with it.
    fileprivate struct Maybe: Decodable {
        let record: Record?

        init(from decoder: Decoder) throws {
            record = try? Record(from: decoder)
        }
    }

    private struct Document: Encodable {
        var sounds: [String: Record]
    }

    private struct Lenient: Decodable {
        var sounds: [String: Maybe]
    }

    fileprivate init(records: [String: Maybe]) {
        var entries: [String: Entry] = [:]
        for (id, maybe) in records where !id.isEmpty && id.count <= 120 {
            entries[id] = maybe.record?.entry
        }
        self.init(entries: entries)
    }

    fileprivate var records: [String: Record] {
        entries.mapValues(Record.init)
    }

    init?(data: Data) {
        guard let document = try? JSONDecoder().decode(Lenient.self, from: data) else { return nil }
        self.init(records: document.sounds)
    }

    var data: Data {
        let encoder = JSONEncoder()
        // The same bytes for the same sounds, so that nothing is written when nothing changed.
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return (try? encoder.encode(Document(sounds: records))) ?? Data()
    }
}

/// One device's part in keeping the sounds the same everywhere: it remembers when each sound changed
/// here, takes in what the other devices wrote, writes what this one has to add, and says which files
/// are to be fetched, saved and deleted.
final class SoundSync {
    /// The one key in iCloud's key-value store.
    static let key = "sounds.v1"
    /// The largest file that is sent to iCloud. The one figure Apple has published for the file of a
    /// record's asset field is 50 MB (CloudKit Web Services Reference, "Data Size Limits"); the
    /// documentation of CloudKit itself names none. A larger sound stays on the device it was added on.
    static let maxRecordBytes = 50_000_000
    /// The entries share iCloud's key-value store with the shows, which may take up to `ShowSync.maxBytes`
    /// of its megabyte. This is room for some two hundred and fifty sounds.
    static let maxBytes = 40_000

    /// Why a sound stays on this device although the switch is on.
    enum Refusal: Equatable {
        case noRoom, tooLarge
    }

    /// What the app has to do after a merge. Every piece of it may be done later or fail: it comes out
    /// again at the next merge for as long as it is still to be done.
    struct Work: Equatable {
        /// The shows whose sound was removed on another device: it goes here too.
        var remove: Set<String> = []
        /// The built-in shows whose sound was switched off on another device, and the ones where it was
        /// switched on again.
        var switchOff: Set<String> = []
        var switchOn: Set<String> = []
        /// The built-in shows that have the sound they came with again: a file of the person's own that
        /// is still here goes.
        var goBack: Set<String> = []
        /// The same file under another name or at another volume, by show id.
        var describe: [String: SoundLedger.Sound] = [:]
        /// The sounds this device has no file for, or a file with another sum: their records are fetched.
        var fetch: [String: SoundLedger.Sound] = [:]
        /// The sounds whose records are to be saved. Their entries are written once that is done
        /// (`saved`).
        var save: [String: SoundLedger.Sound] = [:]
        /// The records to delete, by show id, each with the sum it must still have to be deleted: the
        /// sounds that were removed here.
        var delete: [String: String] = [:]

        var isEmpty: Bool { self == Work() }
    }

    private let cloud: CloudStore
    private let now: () -> Date
    /// False on a device that only plays what the others made (Apple TV): it writes no entry, saves no
    /// record and deletes none.
    private let writes: Bool
    /// What this device knows.
    private(set) var ledger: SoundLedger
    /// The records this device saved whose entries are not written yet: the show's id and the file's sum.
    private var saved: [String: String]
    /// The records this device still has to delete, each with the sum it had.
    private var deletes: [String: String]
    /// The sounds iCloud refused since the switch was last turned or the app was started, each with the
    /// sum of the file that was refused. They are not offered again until then.
    private var refused: [String: (sum: String, why: Refusal)] = [:]
    /// The entries that say "the sound that came with the app" and that this run of the app has written,
    /// by show id, with their time. A version of the app from before those sounds cannot read such an
    /// entry and writes its old one again; it is answered once, not for as long as both are open.
    private var wentBack: [String: Double] = [:]
    /// The sounds that were too large to send at the last merge.
    private var tooLarge: Set<String> = []
    /// The switch in Settings, the one the shows have. While it is off nothing is read or written.
    var isOn: Bool {
        didSet {
            if isOn != oldValue {
                refused = [:]
                tooLarge = []
            }
        }
    }
    /// Called with what this device has to remember (`state`) whenever that changed.
    var onStateChanged: ((Data) -> Void)?

    /// `state` is what an earlier run of the app handed to `onStateChanged`.
    init(cloud: CloudStore, state: Data? = nil, isOn: Bool = true, writes: Bool = true, now: @escaping () -> Date = Date.init) {
        self.cloud = cloud
        self.isOn = isOn
        self.writes = writes
        self.now = now
        let kept = state.flatMap { try? JSONDecoder().decode(Kept.self, from: $0) }
        ledger = SoundLedger(records: kept?.sounds ?? [:])
        saved = kept?.saved ?? [:]
        deletes = kept?.deletes ?? [:]
    }

    // MARK: - What the person does on this device

    /// The person gave a show a sound, another file, or another volume. Call `merge` afterwards.
    func noteSet(_ sound: SoundLedger.Sound, for showID: String) {
        guard writes, ledger.entries[showID]?.sound != sound else { return }
        change { $0.ledger.entries[showID] = SoundLedger.Entry(modified: $0.stamp(for: showID), sound: sound) }
    }

    /// The person removed a show's sound, or deleted the show. Call `merge` afterwards.
    func noteRemoved(for showID: String) {
        guard writes else { return }
        // What iCloud may hold for this show: the file the entry names, or one whose entry was never written.
        let sum = ledger.entries[showID]?.sound?.sum ?? saved[showID]
        guard let sum else { return }
        change {
            $0.ledger.entries[showID] = SoundLedger.Entry(modified: $0.stamp(for: showID), sound: nil)
            $0.deletes[showID] = sum
            $0.saved[showID] = nil
        }
    }

    /// The person switched a built-in show's sound off. A file of their own stays where it is, on this
    /// device and in iCloud, for when the sound is switched on again. Call `merge` afterwards.
    func noteOff(for showID: String) {
        guard writes else { return }
        if let known = ledger.entries[showID], known.isRemoval, !known.cameWithApp { return }
        change {
            $0.ledger.entries[showID] = SoundLedger.Entry(modified: $0.stamp(for: showID), sound: nil)
            $0.saved[showID] = nil
        }
    }

    /// The person went back to the sound a built-in show came with, or switched it on again. `sum` is
    /// that of the file of their own the show had here: its record goes. Call `merge` afterwards.
    func noteCameWithApp(for showID: String, instead sum: String? = nil) {
        guard writes else { return }
        let gone = sum ?? ledger.entries[showID]?.sound?.sum ?? saved[showID]
        change {
            $0.ledger.entries[showID] = SoundLedger.Entry(modified: $0.stamp(for: showID), sound: nil, cameWithApp: true)
            $0.saved[showID] = nil
            if let gone {
                $0.deletes[showID] = gone
            }
        }
    }

    /// The record of this show was saved with this file. Its entry is written at the next `merge`.
    func recordSaved(for showID: String, sum: String) {
        change { $0.saved[showID] = sum }
    }

    /// The record of this show was deleted, or turned out to be gone or another device's by now.
    func recordDeleted(for showID: String) {
        change { $0.deletes[showID] = nil }
    }

    /// iCloud refused the file of this show. It stays on this device, and Settings says so.
    func refuse(_ showID: String, sum: String, _ why: Refusal) {
        refused[showID] = (sum, why)
    }

    // MARK: - What Settings and the screens are told

    /// iCloud had no room for a sound of this device, so it stays here.
    var hasNoRoom: Bool {
        isOn && refused.contains { $0.value.why == .noRoom && ledger.entries[$0.key]?.sound?.sum == $0.value.sum }
    }

    /// A sound of this device is larger than iCloud takes, so it stays here.
    var hasTooLarge: Bool {
        isOn && (!tooLarge.isEmpty || refused.contains { $0.value.why == .tooLarge && ledger.entries[$0.key]?.sound?.sum == $0.value.sum })
    }

    /// The sound a show has according to the devices, whether or not its file is here yet.
    func sound(for showID: String) -> SoundLedger.Sound? {
        ledger.entries[showID]?.sound
    }

    // MARK: - The merge

    /// Call at launch, when the app comes to the front, when iCloud says the store changed, and after
    /// everything noted above. `held` is what this device has: for each show the file's sum and size, and
    /// the name and volume it is kept with. `own` names the shows with a file of the person's own, also
    /// where the copy is gone, and `off` the built-in shows whose sound is switched off here. `knows` says
    /// whether a show is one of this device's that can have a sound; the sound of a show that has not
    /// arrived yet waits for it.
    func merge(
        held: [String: SoundLedger.Sound], own: Set<String> = [], off: Set<String> = [], knows: (String) -> Bool
    ) -> Work {
        let time = (now().timeIntervalSince1970 * 1_000).rounded()
        var mine = ledger
        if writes {
            // A sound from before the sounds were synced, or one this device lost track of.
            for (id, sound) in held where mine.entries[id] == nil && !off.contains(id) {
                mine.entries[id] = SoundLedger.Entry(modified: time, sound: sound)
            }
        }
        guard isOn else {
            // What changes here while the switch is off is still remembered with its time, for when it is on again.
            change { $0.ledger = mine }
            return Work()
        }
        let theirs = cloud.data(forKey: Self.key).flatMap(SoundLedger.init(data:)) ?? SoundLedger()
        if writes {
            // The same for a sound that is off here, unless iCloud knows more about that show.
            for id in off where mine.entries[id] == nil && theirs.entries[id] == nil {
                mine.entries[id] = SoundLedger.Entry(modified: time, sound: nil)
            }
        }
        let merged = mine.merged(with: theirs).pruned(now: time)
        /// The records of files that a show no longer has, because it has the sound it came with again.
        var leftBehind: [String: String] = [:]

        var work = Work()
        for (id, entry) in merged.entries {
            guard let sound = entry.sound else {
                let hasOwn = held[id] != nil || own.contains(id)
                if BuiltInSounds.of(id) == nil {
                    if hasOwn { work.remove.insert(id) }
                } else if entry.cameWithApp {
                    if hasOwn || off.contains(id) { work.goBack.insert(id) }
                    if wentBack[id] != entry.modified {
                        leftBehind[id] = held[id]?.sum ?? theirs.entries[id]?.sound?.sum
                    }
                } else if !off.contains(id) {
                    work.switchOff.insert(id)
                }
                continue
            }
            guard knows(id) else { continue }
            if off.contains(id) { work.switchOn.insert(id) }
            if held[id]?.sum != sound.sum {
                work.fetch[id] = sound
            } else if held[id] != sound {
                work.describe[id] = sound
            }
        }

        var large: Set<String> = []
        var remaining = deletes.merging(leftBehind) { known, _ in known }.filter { merged.entries[$0.key]?.sound?.sum != $0.value }
        var stillSaved = saved
        if writes {
            // What this device has to add. A sound's entry waits until its record is saved.
            var ready = SoundLedger()
            for (id, entry) in merged.entries where theirs.entries[id] != entry {
                guard let sound = entry.sound else {
                    if !entry.cameWithApp || wentBack[id] != entry.modified || theirs.entries[id] == nil {
                        ready.entries[id] = entry
                    }
                    continue
                }
                if theirs.entries[id]?.sound?.sum == sound.sum || saved[id] == sound.sum {
                    // Only the name or the volume changed, or the file is there already.
                    ready.entries[id] = entry
                } else if sound.size > Self.maxRecordBytes {
                    large.insert(id)
                } else if refused[id]?.sum != sound.sum, held[id]?.sum == sound.sum {
                    work.save[id] = sound
                }
            }
            var wrote = false
            if !ready.entries.isEmpty {
                let document = theirs.merged(with: ready).pruned(now: time).data
                if document.count <= Self.maxBytes {
                    cloud.set(document, forKey: Self.key)
                    wrote = true
                    for (id, entry) in ready.entries where entry.cameWithApp {
                        wentBack[id] = entry.modified
                    }
                }
            }
            // A saved record is remembered until its entry is written, and only while the show still
            // has that file.
            stillSaved = saved.filter { id, sum in
                merged.entries[id]?.sound?.sum == sum && !(wrote && ready.entries[id] != nil)
            }
            work.delete = remaining
        } else {
            remaining = [:]
            stillSaved = [:]
        }
        tooLarge = large
        change {
            $0.ledger = merged
            $0.deletes = remaining
            $0.saved = stillSaved
        }
        return work
    }

    // MARK: - What this device remembers

    /// What the device has to remember between launches: its ledger, the records it saved whose entries
    /// are still to be written, and the records it still has to delete.
    private struct Kept: Decodable {
        var sounds: [String: SoundLedger.Maybe]
        var saved: [String: String]?
        var deletes: [String: String]?
    }

    private struct Keeping: Encodable {
        var sounds: [String: SoundLedger.Record]
        var saved: [String: String]
        var deletes: [String: String]
    }

    var state: Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return (try? encoder.encode(Keeping(sounds: ledger.records, saved: saved, deletes: deletes))) ?? Data()
    }

    /// A time for a change made here that is later than the entry it replaces, whatever the clock of the
    /// device that wrote that entry said: what the person does on this device wins over what it has seen.
    private func stamp(for showID: String) -> Double {
        let time = (now().timeIntervalSince1970 * 1_000).rounded()
        return max(time, (ledger.entries[showID]?.modified ?? 0) + 1)
    }

    private func change(_ body: (SoundSync) -> Void) {
        let before = (ledger, saved, deletes)
        body(self)
        if before.0 != ledger || before.1 != saved || before.2 != deletes {
            onStateChanged?(state)
        }
    }
}

extension ShowSound {
    /// This sound as the person's devices tell each other about it. Nil until the sum and size of its
    /// copy are known.
    var shared: SoundLedger.Sound? {
        guard let sum, let size else { return nil }
        return SoundLedger.Sound(name: name, volume: clamped.volume, size: size, sum: sum)
    }
}
