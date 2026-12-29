import Foundation

/// A bridge found on the network, before pairing.
struct DiscoveredBridge: Identifiable, Equatable, Hashable, Sendable {
    /// Bridge id, lowercase hex (for example `ecb5fafffe1a2b3c`).
    let id: String
    var host: String
    var name: String
    var modelID: String?
}

/// A bridge this app has been paired with. The app key itself lives in the keychain.
struct PairedBridge: Codable, Equatable, Sendable {
    var id: String
    var host: String
    var name: String
    /// SHA-256 of the certificate the bridge presented at pairing, lowercase hex.
    var fingerprint: String
}

/// The part of `/api/0/config` the app uses. The bridge serves it without a key.
struct BridgeConfig: Equatable, Sendable {
    var id: String
    var name: String
    var modelID: String?
    var apiVersion: String?
}

struct HueLight: Codable, Identifiable, Equatable, Sendable {
    let id: String
    var name: String
    /// The device that owns this light service. Rooms list devices, not lights.
    var deviceID: String
    var supportsDimming: Bool
    var supportsColor: Bool
    var supportsColorTemperature: Bool
    var mirekMin = 153
    var mirekMax = 500
    var isOn = false
    /// Percent, 0...100.
    var brightness = 100.0
    var xy: XYPoint?
    /// Set only while the light is in colour-temperature mode.
    var mirek: Int?
    /// The light moves through the colours of a scene by itself (`dynamics.status` is `dynamic_palette`).
    /// How it looks then cannot be read back, only that it does (spec/on-the-bridge.md, section 8).
    var drifts = false
    /// The light can do that at all.
    var canDrift = false
}

struct HueGroup: Codable, Identifiable, Equatable, Sendable {
    enum Kind: Int, Codable, Sendable {
        case home, room, zone
    }

    /// What identifies the place in the app: the bridge's id together with the id the place has on that
    /// bridge, `<bridge>/<place>` (spec/bridges.md, section 2). The places of demo mode have their own
    /// ids alone.
    var id: String
    var name: String
    var kind: Kind
    /// Lights a show can drive, in display order.
    var lightIDs: [String]
    /// The bridge's `grouped_light` service for this group, when it has one.
    var groupedLightID: String?
    /// The bridge the place is on. Empty for a place as a bridge lists it, before it is marked as that
    /// bridge's, and in demo mode with its one bridge.
    var bridgeID = ""
}

extension HueGroup {
    private enum CodingKeys: String, CodingKey {
        case id, name, kind, lightIDs, groupedLightID, bridgeID
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            id: try values.decode(String.self, forKey: .id),
            name: try values.decode(String.self, forKey: .name),
            kind: try values.decode(Kind.self, forKey: .kind),
            lightIDs: try values.decode([String].self, forKey: .lightIDs),
            groupedLightID: try values.decodeIfPresent(String.self, forKey: .groupedLightID),
            // A place that was kept by a version that knew one bridge does not say which it is on.
            bridgeID: try values.decodeIfPresent(String.self, forKey: .bridgeID) ?? ""
        )
    }

    /// The id the place has on its bridge.
    var localID: String { PlaceID.local(id) }

    /// The place, marked as one of this bridge's.
    func on(bridge bridgeID: String) -> HueGroup {
        var marked = self
        marked.id = PlaceID.of(localID, on: bridgeID)
        marked.bridgeID = bridgeID
        return marked
    }
}

/// How a place is named to the app and to what is outside it: the bridge's id and the id the place has
/// there (spec/bridges.md, section 2).
enum PlaceID {
    static func of(_ local: String, on bridgeID: String) -> String { bridgeID + "/" + local }

    /// The bridge an identifier names; nil for one of demo mode, and for one that was kept before there
    /// could be several bridges.
    static func bridge(_ id: String) -> String? {
        id.firstIndex(of: "/").map { String(id[..<$0]) }
    }

    static func local(_ id: String) -> String {
        id.firstIndex(of: "/").map { String(id[id.index(after: $0)...]) } ?? id
    }
}

enum HueError: Error, Equatable, LocalizedError {
    case linkButtonNotPressed
    case unauthorized
    case rateLimited
    case identityChanged
    case unreachable(String)
    case badResponse(Int)
    case bridge(String)
    case malformed

    var errorDescription: String? {
        switch self {
        case .linkButtonNotPressed:
            return L10n.hueErrorButtonNotPressed
        case .unauthorized:
            return L10n.hueErrorNotAccepted
        case .rateLimited:
            return L10n.hueErrorBusy
        case .identityChanged:
            return L10n.hueErrorWrongBridge
        case .unreachable(let reason):
            return L10n.hueErrorUnreachableReason(reason)
        case .badResponse(let status):
            return L10n.hueErrorStatus(status)
        case .bridge(let message):
            return message
        case .malformed:
            return L10n.hueErrorNotUnderstood
        }
    }
}

/// The changes one command makes to a light or a group. Only the fields that are set are sent.
struct LightUpdate: Equatable, Sendable {
    var on: Bool?
    /// Percent, 1...100.
    var brightness: Double?
    var xy: XYPoint?
    var mirek: Int?
    /// Transition time for the change.
    var durationMs: Int?

    var hasChanges: Bool {
        on != nil || brightness != nil || xy != nil || mirek != nil
    }

    /// Folds a newer update for the same target into this one; newer values win.
    mutating func merge(_ newer: LightUpdate) {
        if newer.on == false {
            self = LightUpdate(on: false, durationMs: newer.durationMs ?? durationMs)
            return
        }
        if let value = newer.on { on = value }
        if let value = newer.brightness { brightness = value }
        if let value = newer.xy {
            xy = value
            mirek = nil
        }
        if let value = newer.mirek {
            mirek = value
            xy = nil
        }
        if let value = newer.durationMs { durationMs = value }
    }

    /// The request body for the bridge's v2 API.
    var json: [String: Any] {
        var body: [String: Any] = [:]
        if let on { body["on"] = ["on": on] }
        if let brightness { body["dimming"] = ["brightness": brightness] }
        if let xy { body["color"] = ["xy": ["x": xy.x, "y": xy.y]] }
        if let mirek { body["color_temperature"] = ["mirek": mirek] }
        if let durationMs { body["dynamics"] = ["duration": durationMs] }
        return body
    }
}

struct HueCommand: Equatable, Sendable {
    enum Resource: String, Sendable {
        case light
        case groupedLight = "grouped_light"
    }

    var resource: Resource
    var id: String
    var update: LightUpdate
    /// A second change for the same target that is sent once this one is through, as a command of its
    /// own. A light that is put back to "off" is first told its colour and brightness and only then
    /// switched off: the two cannot be one command (spec/on-the-bridge.md, section 6).
    var then: LightUpdate?

    var key: String { "\(resource.rawValue)/\(id)" }
    var isGroup: Bool { resource == .groupedLight }
}
