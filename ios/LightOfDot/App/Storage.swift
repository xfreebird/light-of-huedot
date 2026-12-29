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
        static let carriesOn = "carriesOn"
        static let refusedBridges = "refusedBridges"
        static let handOvers = "handOvers"
        static let playsSounds = "playsSounds"
        static let builtInSounds = "builtInSounds"
    }

    private let defaults: UserDefaults
    /// Where the places that were handed over to a bridge are remembered. Nil: among the other things,
    /// which is right where nothing of the app is ever in a backup (Apple TV) and for tests.
    private let handOverStore: (any HandOverStore)?

    init(defaults: UserDefaults = .standard, handOvers: (any HandOverStore)? = nil) {
        self.defaults = defaults
        handOverStore = handOvers
        defaults.register(defaults: [Key.restoreOnStop: true, Key.keepAwake: true, Key.showsInCloud: true, Key.carriesOn: true, Key.playsSounds: true])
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

    /// The switch "Shows go on without the app" (spec/on-the-bridge.md, section 6). On until the person
    /// turns it off.
    var carriesOn: Bool {
        get { defaults.bool(forKey: Key.carriesOn) }
        set { defaults.set(newValue, forKey: Key.carriesOn) }
    }

    /// The switch "Play sounds with shows" (spec/show-sound.md, section 5). It belongs to this device and
    /// is not synced. On until the person turns it off.
    var playsSounds: Bool {
        get { defaults.bool(forKey: Key.playsSounds) }
        set { defaults.set(newValue, forKey: Key.playsSounds) }
    }

    /// What was changed about the sounds the built-in shows came with, by the show's id. A show that is
    /// not here has its sound as it came.
    var builtInSounds: [String: BuiltInSoundSetting] {
        get {
            guard let data = defaults.data(forKey: Key.builtInSounds),
                  let decoded = try? JSONDecoder().decode([String: BuiltInSoundSetting].self, from: data) else { return [:] }
            return decoded.filter { BuiltInSounds.of($0.key) != nil }.mapValues(\.clamped)
        }
        set {
            if let data = try? JSONEncoder().encode(newValue) {
                defaults.set(data, forKey: Key.builtInSounds)
            }
        }
    }

    /// The bridges, by id, that could not take a show when the app last left. Settings says so.
    var refusedBridges: Set<String> {
        get { Set(defaults.stringArray(forKey: Key.refusedBridges) ?? []) }
        set { defaults.set(newValue.sorted(), forKey: Key.refusedBridges) }
    }

    /// The places the app handed over to a bridge and has not taken back or found over yet. Kept on the
    /// device only: not synced, and not in a backup. What cannot be read is as good as nothing.
    var handOvers: [HandOver] {
        get {
            let data = handOverStore.map { $0.load() } ?? defaults.data(forKey: Key.handOvers)
            return data.flatMap { try? JSONDecoder().decode([HandOver].self, from: $0) } ?? []
        }
        set {
            let data = newValue.isEmpty ? nil : try? JSONEncoder().encode(newValue)
            if let handOverStore {
                handOverStore.save(data)
            } else if let data {
                defaults.set(data, forKey: Key.handOvers)
            } else {
                defaults.removeObject(forKey: Key.handOvers)
            }
        }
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
