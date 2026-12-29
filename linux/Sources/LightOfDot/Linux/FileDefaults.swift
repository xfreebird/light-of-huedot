import Foundation

/// What the app remembers, kept as two small files instead of in the system's defaults:
///
///     $XDG_CONFIG_HOME/lightofhuedot/settings.json   the bridges, the current place, the settings
///     $XDG_DATA_HOME/lightofhuedot/shows.json        the shows made in the editor
///
/// Beside them, and not written here, are the audio files of shows (`$XDG_DATA_HOME/lightofhuedot/Sounds`)
/// and which places the Hue Bridge was left with (`$XDG_STATE_HOME/lightofhuedot/handed-over.json`).
///
/// The shared `Storage` reads and writes a `UserDefaults`; this is one, so that file is the same in the iOS
/// app and here. Foundation's own defaults on Linux are not kept between runs for a name of the app's
/// choosing, and their file is not one a person can read. Here every value is plain JSON: what `Storage`
/// stores as encoded JSON is written into the file as JSON, not as bytes.
///
/// Start arguments count as on Apple's systems: they win over what is stored, for one run, and are never
/// written. Without files (both nil) everything lives only as long as the app runs.
final class FileDefaults: UserDefaults {
    /// The shows have a file of their own, which is the JSON list itself.
    static let showsKey = "customShows"

    private let settingsFile: URL?
    private let showsFile: URL?
    private let arguments: [String: String]
    private let lock = NSLock()
    private var stored: [String: Any] = [:]
    private var registered: [String: Any] = [:]

    /// - Parameter arguments: values for this run only, by the names `Storage` and `PictureArguments` use.
    init(settings: URL?, shows: URL?, arguments: [String: String] = [:]) {
        settingsFile = settings
        showsFile = shows
        self.arguments = arguments
        // Nothing is ever read from or written to Foundation's own store: every call is answered below.
        super.init(suiteName: "io.github.xfreebird.LightOfHuedot.unused")!
        if let settings, let object = Self.read(settings) as? [String: Any] {
            for (name, value) in object where name != Self.showsKey {
                stored[name] = Self.fromFile(value)
            }
        }
        if let shows, let list = Self.read(shows) as? [Any], let data = try? JSONSerialization.data(withJSONObject: list) {
            stored[Self.showsKey] = data
        }
    }

    /// Where the files are for the person who is logged in, by the XDG base directory rules.
    static func standardFiles(
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> (settings: URL, shows: URL, sounds: URL, handedOver: URL) {
        func base(_ variable: String, _ fallback: String) -> URL {
            // A relative path in these variables is to be ignored.
            if let value = environment[variable], value.hasPrefix("/") {
                return URL(fileURLWithPath: value, isDirectory: true)
            }
            let home = environment["HOME"].flatMap { $0.isEmpty ? nil : $0 } ?? NSHomeDirectory()
            return URL(fileURLWithPath: home, isDirectory: true).appendingPathComponent(fallback, isDirectory: true)
        }
        let folder = "lightofhuedot"
        return (
            base("XDG_CONFIG_HOME", ".config").appendingPathComponent(folder, isDirectory: true).appendingPathComponent("settings.json"),
            base("XDG_DATA_HOME", ".local/share").appendingPathComponent(folder, isDirectory: true).appendingPathComponent("shows.json"),
            base("XDG_DATA_HOME", ".local/share").appendingPathComponent(folder, isDirectory: true).appendingPathComponent("Sounds", isDirectory: true),
            base("XDG_STATE_HOME", ".local/state").appendingPathComponent(folder, isDirectory: true).appendingPathComponent("handed-over.json")
        )
    }

    // MARK: - What UserDefaults is asked

    override func object(forKey defaultName: String) -> Any? {
        if let argument = arguments[defaultName] {
            return argument
        }
        return lock.withLock { stored[defaultName] ?? registered[defaultName] }
    }

    override func set(_ value: Any?, forKey defaultName: String) {
        guard let value else {
            removeObject(forKey: defaultName)
            return
        }
        lock.withLock {
            stored[defaultName] = value
            write(changed: defaultName)
        }
    }

    override func removeObject(forKey defaultName: String) {
        lock.withLock {
            guard stored.removeValue(forKey: defaultName) != nil else { return }
            write(changed: defaultName)
        }
    }

    override func register(defaults registrationDictionary: [String: Any]) {
        lock.withLock {
            registered.merge(registrationDictionary) { _, new in new }
        }
    }

    // The typed calls below are answered from `object(forKey:)` and `set(_:forKey:)` above. Foundation's own
    // versions do the same today; saying it here keeps this class from depending on that.

    override func string(forKey defaultName: String) -> String? {
        object(forKey: defaultName) as? String
    }

    override func data(forKey defaultName: String) -> Data? {
        object(forKey: defaultName) as? Data
    }

    override func stringArray(forKey defaultName: String) -> [String]? {
        switch object(forKey: defaultName) {
        case let list as [String]: return list
        // As it comes out of the file, where a list is a list, whatever it was stored as.
        case let data as Data: return (try? JSONSerialization.jsonObject(with: data)) as? [String]
        default: return nil
        }
    }

    override func bool(forKey defaultName: String) -> Bool {
        switch object(forKey: defaultName) {
        case let number as NSNumber: return number.boolValue
        case let flag as Bool: return flag
        // As a start argument is written: YES, true, 1.
        case let text as String: return NSString(string: text).boolValue
        default: return false
        }
    }

    override func integer(forKey defaultName: String) -> Int {
        switch object(forKey: defaultName) {
        case let number as NSNumber: return number.intValue
        case let number as Int: return number
        // As a start argument is written.
        case let text as String: return Int(text) ?? 0
        default: return 0
        }
    }

    override func set(_ value: Bool, forKey defaultName: String) {
        set(NSNumber(value: value), forKey: defaultName)
    }

    @discardableResult
    override func synchronize() -> Bool {
        true
    }

    // MARK: - The files

    /// Writes the file `name` belongs to. A file is replaced as a whole, so a crash in the middle of writing
    /// leaves the old one.
    private func write(changed name: String) {
        if name == Self.showsKey {
            guard let showsFile else { return }
            let list = (stored[name] as? Data).flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [Any] ?? []
            Self.write(list, to: showsFile)
        } else {
            guard let settingsFile else { return }
            var object: [String: Any] = [:]
            for (key, value) in stored where key != Self.showsKey {
                object[key] = Self.toFile(value)
            }
            Self.write(object, to: settingsFile)
        }
    }

    private static func read(_ file: URL) -> Any? {
        guard let data = try? Data(contentsOf: file) else { return nil }
        return try? JSONSerialization.jsonObject(with: data)
    }

    private static func write(_ value: Any, to file: URL) {
        guard let data = try? JSONSerialization.data(withJSONObject: value, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]) else { return }
        let folder = file.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try? data.write(to: file, options: .atomic)
    }

    /// Bytes that are JSON go into the file as that JSON; any other bytes as `{"$bytes": "<base64>"}`.
    private static func toFile(_ value: Any) -> Any {
        guard let data = value as? Data else { return value }
        if let json = try? JSONSerialization.jsonObject(with: data), json is [Any] || json is [String: Any] {
            return json
        }
        return [bytesKey: data.base64EncodedString()]
    }

    private static func fromFile(_ value: Any) -> Any {
        if let object = value as? [String: Any] {
            if object.count == 1, let encoded = object[bytesKey] as? String, let data = Data(base64Encoded: encoded) {
                return data
            }
            return (try? JSONSerialization.data(withJSONObject: object)) ?? Data()
        }
        if let list = value as? [Any] {
            return (try? JSONSerialization.data(withJSONObject: list)) ?? Data()
        }
        return value
    }

    private static let bytesKey = "$bytes"
}
