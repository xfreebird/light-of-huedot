#if DEBUG
import Foundation

/// Stands in for the person's iCloud database when the app is started for its pictures, so that what
/// Settings and a show's screen say about sounds in iCloud can be seen without an iCloud account:
///
///     -soundcloud ok|full|large
///
/// `ok` takes every sound, `full` has no room for any, and `large` takes none for being too large. Only a
/// build made for development listens, and only beside `-demo YES`.
///
/// Nothing of such a run goes to any iCloud, and nothing of it is left where a later run would send it:
/// the key-value store is in memory too (`StandInCloudStore`), the sounds are kept in a folder of their
/// own among the temporary files, which is emptied when the run begins, and the device counts as signed in.
@MainActor
final class StandInSoundCloud: SoundCloud {
    enum Behaviour: String {
        case roomy = "ok", full, large
    }

    private let behaviour: Behaviour
    private var records: [String: (file: URL, sum: String)] = [:]
    private let folder: URL

    init(_ behaviour: Behaviour, folder: URL) {
        self.behaviour = behaviour
        self.folder = folder
    }

    /// What `-soundcloud` asked for; nil when it was not given, names nothing, or the app is not in demo mode.
    static func behaviour(in defaults: UserDefaults = .standard) -> Behaviour? {
        guard defaults.bool(forKey: "demo") else { return nil }
        return defaults.string(forKey: "soundcloud").flatMap(Behaviour.init(rawValue:))
    }

    /// Everything the app's model is handed in a run with `-soundcloud`; nil in any other run.
    static func forThisRun(_ defaults: UserDefaults = .standard) -> AppCloud? {
        guard let behaviour = behaviour(in: defaults) else { return nil }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("stand-in-icloud", isDirectory: true)
        try? FileManager.default.removeItem(at: folder)
        return AppCloud(
            store: StandInCloudStore(),
            sounds: StandInSoundCloud(behaviour, folder: folder.appendingPathComponent("Records", isDirectory: true)),
            library: SoundLibrary(directory: folder.appendingPathComponent("Sounds", isDirectory: true)),
            hasAccount: { true }
        )
    }

    func sum(of name: String) async throws -> String? {
        records[name]?.sum
    }

    func file(of name: String) async throws -> URL? {
        records[name]?.file
    }

    func save(_ file: URL, sum: String, as name: String) async throws {
        switch behaviour {
        case .full: throw SoundCloudError.noRoom
        case .large: throw SoundCloudError.tooLarge
        case .roomy: break
        }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let copy = folder.appendingPathComponent(UUID().uuidString)
        try FileManager.default.copyItem(at: file, to: copy)
        if let before = records[name] {
            try? FileManager.default.removeItem(at: before.file)
        }
        records[name] = (copy, sum)
    }

    func delete(_ name: String) async throws {
        if let record = records.removeValue(forKey: name) {
            try? FileManager.default.removeItem(at: record.file)
        }
    }
}

/// iCloud's key-value store for a run with `-soundcloud`: in memory, and gone when the app ends.
final class StandInCloudStore: CloudStore {
    private var values: [String: Data] = [:]

    func data(forKey key: String) -> Data? {
        values[key]
    }

    func set(_ data: Data, forKey key: String) {
        values[key] = data
    }
}

/// Stands in for the website when the app is started for its pictures: a file of this Mac or of the
/// device in place of the sound a community show comes with, or no answer at all.
///
///     -linksound <path>|offline|none
///
/// With `-screen import` the show on offer comes with that sound. With `-screen show` the show of `-show`
/// is as if it had just been added with it: a file that is there becomes its sound, and `offline` leaves
/// the offer to try again or to leave it on the show's screen. `none` takes such an offer away again.
@MainActor
final class StandInSoundSite: SoundFetcher {
    static let offline = "offline"
    static let none = "none"

    private let data: Data?
    /// The sound as a link would name it: the file's real size and sum, so that it passes the checks,
    /// or made-up ones when there is no file.
    let sound: CommunitySound?

    init(_ named: String) {
        let file = URL(fileURLWithPath: named)
        let data = named == Self.offline ? nil : try? Data(contentsOf: file)
        self.data = data
        let ending = file.pathExtension.lowercased() == "mp3" ? "mp3" : "m4a"
        if let data {
            sound = CommunitySound(file: "evening-glow." + ending, size: String(data.count), sum: SoundSum.of(data))
        } else {
            sound = CommunitySound(file: "evening-glow.m4a", size: "412345", sum: String(repeating: "0", count: 64))
        }
    }

    func fetch(_ url: URL, limit: Int) async throws -> Data {
        guard let data else { throw SoundFetchError.unreachable }
        guard data.count <= limit else { throw SoundFetchError.tooLarge }
        return data
    }
}
#endif
