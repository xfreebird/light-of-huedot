import Foundation

/// Everything the app remembers between launches, apart from the app key (that is in the keychain).
final class Storage {
    private enum Key {
        static let bridge = "bridge"
        static let demo = "demo"
        static let selectedGroup = "selectedGroup"
        static let tunings = "tunings"
        static let restoreOnStop = "restoreOnStop"
        static let keepAwake = "keepAwake"
        static let customShows = "customShows"
        static let appearance = "appearance"
        static let showLedger = "showLedger"
        static let showsInCloud = "showsInCloud"
        static let storeShots = "storeshots"
    }

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        defaults.register(defaults: [Key.restoreOnStop: true, Key.keepAwake: true, Key.showsInCloud: true])
    }

    var bridge: PairedBridge? {
        get {
            guard let data = defaults.data(forKey: Key.bridge) else { return nil }
            return try? JSONDecoder().decode(PairedBridge.self, from: data)
        }
        set {
            if let newValue, let data = try? JSONEncoder().encode(newValue) {
                defaults.set(data, forKey: Key.bridge)
            } else {
                defaults.removeObject(forKey: Key.bridge)
            }
        }
    }

    var isDemo: Bool {
        get { defaults.bool(forKey: Key.demo) }
        set { defaults.set(newValue, forKey: Key.demo) }
    }

    var selectedGroupID: String? {
        get { defaults.string(forKey: Key.selectedGroup) }
        set { defaults.set(newValue, forKey: Key.selectedGroup) }
    }

    var tunings: [String: ShowTuning] {
        get {
            guard let data = defaults.data(forKey: Key.tunings),
                  let decoded = try? JSONDecoder().decode([String: ShowTuning].self, from: data) else { return [:] }
            return decoded.mapValues(\.clamped)
        }
        set {
            if let data = try? JSONEncoder().encode(newValue) {
                defaults.set(data, forKey: Key.tunings)
            }
        }
    }

    /// The shows made in the editor. Anything unreadable is dropped rather than shown broken.
    var customShows: [CustomShow] {
        get {
            guard let data = defaults.data(forKey: Key.customShows),
                  let decoded = try? JSONDecoder().decode([CustomShow].self, from: data) else { return [] }
            return decoded.filter { $0.id.hasPrefix(CustomShow.idPrefix) }.map(\.sanitized)
        }
        set {
            if let data = try? JSONEncoder().encode(newValue) {
                defaults.set(data, forKey: Key.customShows)
            }
        }
    }

    var restoreOnStop: Bool {
        get { defaults.bool(forKey: Key.restoreOnStop) }
        set { defaults.set(newValue, forKey: Key.restoreOnStop) }
    }

    var keepAwake: Bool {
        get { defaults.bool(forKey: Key.keepAwake) }
        set { defaults.set(newValue, forKey: Key.keepAwake) }
    }

    /// When each show was last changed or deleted on this device, for keeping the shows the same on the
    /// person's other devices (see `ShowSync`).
    var showLedger: ShowLedger {
        get { defaults.data(forKey: Key.showLedger).flatMap(ShowLedger.init(data:)) ?? ShowLedger() }
        set { defaults.set(newValue.data, forKey: Key.showLedger) }
    }

    /// The switch "Keep my shows in iCloud". On until the person turns it off.
    var showsInCloud: Bool {
        get { defaults.bool(forKey: Key.showsInCloud) }
        set { defaults.set(newValue, forKey: Key.showsInCloud) }
    }

    /// True when the app was started with `-storeshots YES` to have its pictures taken for the stores: the
    /// stage then does not say that the show plays in demo mode. Only builds made for development listen
    /// to it; in the app people get, the caption is always there.
    var isTakingStorePictures: Bool {
        #if DEBUG
        defaults.bool(forKey: Key.storeShots)
        #else
        false
        #endif
    }

    /// Kept as the plain word (`system`, `light`, `dark`), so `-appearance dark` on the command line sets it
    /// for one launch. Anything else counts as following the device.
    var appearance: Appearance {
        get { defaults.string(forKey: Key.appearance).flatMap(Appearance.init(rawValue:)) ?? .system }
        set { defaults.set(newValue.rawValue, forKey: Key.appearance) }
    }
}
