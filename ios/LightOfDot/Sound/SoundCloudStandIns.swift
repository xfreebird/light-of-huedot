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
#endif
