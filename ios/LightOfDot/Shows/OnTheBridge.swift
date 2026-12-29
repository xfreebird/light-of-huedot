import Foundation

// A show goes on without the app (spec/on-the-bridge.md): what the bridge is given for a show, and what
// the app decides when it is back. Nothing here talks to a bridge; `tools/on_the_bridge.py` is the
// reference for both, and `spec/on-the-bridge-vectors.json` has the cases every app runs.

/// One colour the lights drift through while the bridge carries a show on.
struct BridgeColour: Equatable, Sendable {
    /// On the colour wheel, 0…360.
    var hue: Double
    /// 0 is white, 1 is the full colour.
    var saturation: Double
    /// 0…1.
    var brightness: Double

    /// The colour at full strength; how bright the light is comes from `brightness`.
    var rgb: RGB { RGB(hue: hue / 360, saturation: saturation, value: 1) }
}

/// What the bridge is given for a show: its colours, drifting at its pace (section 3). The steps of a
/// show, its flashes and its beat are there only while the app plays.
struct BridgeShow: Equatable, Sendable {
    /// A scene's palette takes nine colours at most.
    static let mostColours = 9
    static let speedRange = 0.05...1.0

    var colours: [BridgeColour]
    /// From 0.05, the slowest drift, to 1.
    var speed: Double

    init(colours: [BridgeColour], speed: Double) {
        self.colours = colours
        self.speed = speed
    }

    /// For a show made in the editor, from a link or from the community gallery: the colours of its steps
    /// and a pace from how long a step lasts, with the show's own speed setting.
    init(steps: [TimelineStep], speedSetting: Double = 1) {
        colours = Self.colours(of: steps)
        speed = Self.speed(of: steps, setting: speedSetting)
    }

    /// The colours of the steps in the order they first appear. A colour counts as the same when hue,
    /// saturation and brightness all round to the same hundredth; a light that is off in a step adds
    /// none. Of more than nine, nine evenly spread over the list are kept, the first and the last among
    /// them.
    static func colours(of steps: [TimelineStep]) -> [BridgeColour] {
        func hundredth(_ value: Double) -> Int { Int((value * 100 + 0.5).rounded(.down)) }
        var seen = Set<[Int]>()
        var found: [BridgeColour] = []
        for colour in steps.flatMap(\.colors) {
            let hue = min(max(colour.hue, 0), 1)
            let saturation = min(max(colour.saturation, 0), 1)
            let brightness = min(max(colour.brightness, 0), 1)
            guard brightness > 0.001 else { continue }
            guard seen.insert([hundredth(hue), hundredth(saturation), hundredth(brightness)]).inserted else { continue }
            found.append(BridgeColour(hue: rounded(hue * 360, places: 1), saturation: rounded(saturation, places: 3), brightness: rounded(brightness, places: 3)))
        }
        guard !found.isEmpty else {
            // Nothing but darkness: there is nothing to drift to, so a dim white stands in.
            return [BridgeColour(hue: 0, saturation: 0, brightness: 0.5)]
        }
        guard found.count > mostColours else { return found }
        let last = Double(found.count - 1)
        return (0..<mostColours).map { found[Int((Double($0) * last / Double(mostColours - 1) + 0.5).rounded(.down))] }
    }

    /// The pace from the mean length of a step, `s` seconds: `1 − log2(s) / 5`, kept between 0.05 and 1.
    /// One second or less is 1, four seconds 0.6, thirty seconds 0.05. The show's speed setting
    /// multiplies it, and the result is kept in the same range.
    static func speed(of steps: [TimelineStep], setting: Double = 1) -> Double {
        guard !steps.isEmpty else { return speedRange.upperBound }
        let mean = steps.reduce(0) { $0 + $1.durationMs } / Double(steps.count) / 1_000
        let pace = mean > 0 ? clamped(1 - log2(mean) / 5) : speedRange.upperBound
        return rounded(clamped(pace * setting), places: 3)
    }

    /// The show as the person has set it: the speed setting multiplies the speed, the brightness
    /// setting every brightness.
    func tuned(speed speedSetting: Double, brightness brightnessSetting: Double) -> BridgeShow {
        BridgeShow(
            colours: colours.map { colour in
                var tuned = colour
                tuned.brightness = min(max(colour.brightness * brightnessSetting, 0), 1)
                return tuned
            },
            speed: Self.rounded(Self.clamped(speed * speedSetting), places: 3)
        )
    }

    /// The one brightness a show has on the bridge.
    var meanBrightness: Double {
        guard !colours.isEmpty else { return 0.5 }
        return colours.reduce(0) { $0 + $1.brightness } / Double(colours.count)
    }

    private static func clamped(_ speed: Double) -> Double {
        min(max(speed, speedRange.lowerBound), speedRange.upperBound)
    }

    /// Rounded as it is written out in decimals, which is how the reference rounds: the same value in
    /// every app, also where a product falls a hair's breadth beside a half.
    private static func rounded(_ value: Double, places: Int) -> Double {
        Double(String(format: "%.\(places)f", value)) ?? value
    }
}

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
