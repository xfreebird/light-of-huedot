import Foundation

// A show goes on without the app (spec/on-the-bridge.md): the marks, and what the app decides when it is
// back. What the bridge is given for a show is in BridgeShow.swift. Nothing here talks to a bridge; `tools/on_the_bridge.py` is the
// reference for both, and `spec/on-the-bridge-vectors.json` has the cases every app runs.

/// The eleven characters that tell which show was last put into a scene (section 2). They are chosen
/// anew each time a show starts in a place, so that a device can tell its own show from the one another
/// device put there since.
enum BridgeMark {
    static let length = 11
    private static let characters = Array("abcdefghijklmnopqrstuvwxyz0123456789")

    static func new() -> String {
        var generator = SystemRandomNumberGenerator()
        return String((0..<length).map { _ in characters.randomElement(using: &generator) ?? "a" })
    }

    static func isMark(_ text: String) -> Bool {
        text.count == length && text.allSatisfy { characters.contains($0) }
    }
}

/// Taking a place over when the app is back (section 5): what is decided from what the bridge says.
enum TakeOver {
    /// The app's scene of the place as the bridge has it now.
    struct Scene: Equatable, Sendable {
        /// `metadata.appdata`.
        var appdata: String
        /// `status.active`: `inactive`, `static` or `dynamic_palette`.
        var active: String
    }

    /// One light of the place, as the bridge reports it.
    struct Light: Equatable, Sendable {
        var isOn: Bool
        /// It still drifts: `dynamics.status` is `dynamic_palette`.
        var drifts: Bool
        /// It can drift at all.
        var canDrift: Bool
    }

    enum Decision: Equatable, Sendable {
        /// The show never left: the app plays it again, from its beginning.
        case playing
        /// Someone has used the lights since. The lights at these positions still drift and are given
        /// the colour and brightness they had before the show; nothing else is touched.
        case over(still: [Int])
    }

    /// What the bridge calls a scene, and a light, that drifts through a palette.
    static let drifting = "dynamic_palette"

    /// `mark` is the one the app remembered. `scene` is nil when the scene is gone. `otherDrifts` says
    /// whether another scene that has one of these lights reports that it drifts.
    static func decide(mark: String, scene: Scene?, otherDrifts: Bool, lights: [Light]) -> Decision {
        // Another device has put its own show there.
        if let scene, scene.appdata != SceneContent.prefix + mark {
            return .over(still: [])
        }
        if let scene, scene.active == drifting {
            return .playing
        }
        if otherDrifts {
            return .over(still: [])
        }
        let stillDrifting = lights.indices.filter { lights[$0].drifts }
        let allOn = lights.allSatisfy(\.isOn)
        let allThatCan = lights.allSatisfy { !$0.canDrift || $0.drifts }
        // A room that was switched off and on again: the lights went back to drifting by themselves.
        if !lights.isEmpty, allOn, allThatCan, !stillDrifting.isEmpty {
            return .playing
        }
        return .over(still: stillDrifting)
    }
}

/// What the app remembers of a place it handed over to the bridge (section 4). It is kept on the device
/// only: not synced, and not in a backup.
struct HandOver: Codable, Equatable, Sendable {
    /// The bridge that carries the show. Demo mode, which has none, says `HandOver.demo`.
    var bridgeID: String
    /// The place, with the lights the show drove there, in their order.
    var place: HueGroup
    var showID: String
    /// The mark the show was put into the scene with.
    var mark: String
    var startedAt: Date
    /// What the lights were before the show.
    var lights: [HueLight]
    /// The marks this one took the place of, which the bridge may still show. Older versions wrote none.
    var replaced: SceneKeeper.Replaced?

    /// Stands for the bridge in demo mode: nothing carries a show there, and one that played when the
    /// app was left plays again when the app is back.
    static let demo = "demo"

    /// The record with its place marked as the bridge's. A version that knew one bridge did not write
    /// down which bridge a place is on.
    var marked: HandOver {
        guard bridgeID != Self.demo, place.bridgeID.isEmpty else { return self }
        var record = self
        record.place = place.on(bridge: bridgeID)
        return record
    }
}

/// Where the hand-overs are remembered between two runs of the app.
protocol HandOverStore: Sendable {
    func load() -> Data?
    /// Nil when there is nothing to remember.
    func save(_ data: Data?)
}

/// A file of the app's own that no backup takes along.
struct HandOverFile: HandOverStore {
    let url: URL

    /// `Application Support/<bundle id>/OnTheBridge/handed-over.json`.
    static var standard: HandOverFile {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let folder = base
            .appendingPathComponent(Bundle.main.bundleIdentifier ?? "LightOfHuedot", isDirectory: true)
            .appendingPathComponent("OnTheBridge", isDirectory: true)
        return HandOverFile(url: folder.appendingPathComponent("handed-over.json"))
    }

    func load() -> Data? {
        try? Data(contentsOf: url)
    }

    func save(_ data: Data?) {
        guard let data else {
            try? FileManager.default.removeItem(at: url)
            return
        }
        let folder = url.deletingLastPathComponent()
        guard (try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)) != nil else { return }
        #if canImport(Darwin)
        // The folder, because a file that is written anew loses what was said about it.
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var marked = folder
        try? marked.setResourceValues(values)
        #endif
        try? data.write(to: url, options: .atomic)
    }
}
