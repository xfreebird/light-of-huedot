import Foundation

/// Turns the bridge's JSON into the app's models. Kept free of networking so it can be unit tested.
enum HueParser {
    /// Unwraps the `{"errors": [...], "data": [...]}` envelope every v2 resource call returns.
    static func resources(_ data: Data) throws -> [[String: Any]] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let items = root["data"] as? [[String: Any]] else {
            throw HueError.malformed
        }
        return items
    }

    static func config(_ data: Data) throws -> BridgeConfig {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let id = root["bridgeid"] as? String, !id.isEmpty else {
            throw HueError.malformed
        }
        return BridgeConfig(
            id: id.lowercased(),
            name: (root["name"] as? String) ?? L10n.hueBridge,
            modelID: root["modelid"] as? String,
            apiVersion: root["apiversion"] as? String
        )
    }

    /// Reads the answer to a pairing request and returns the new app key.
    static func pairing(_ data: Data) throws -> String {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]],
              let first = root.first else {
            throw HueError.malformed
        }
        if let success = first["success"] as? [String: Any], let key = success["username"] as? String, !key.isEmpty {
            return key
        }
        if let error = first["error"] as? [String: Any] {
            if (error["type"] as? NSNumber)?.intValue == 101 {
                throw HueError.linkButtonNotPressed
            }
            throw HueError.bridge((error["description"] as? String) ?? L10n.hueErrorRefusedToPair)
        }
        throw HueError.malformed
    }

    /// Reads the cloud discovery list (`[{"id", "internalipaddress"}]`).
    static func cloudDiscovery(_ data: Data) -> [DiscoveredBridge] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return [] }
        return root.compactMap { item in
            guard let id = item["id"] as? String, let host = item["internalipaddress"] as? String,
                  !id.isEmpty, !host.isEmpty else { return nil }
            return DiscoveredBridge(id: id.lowercased(), host: host, name: L10n.hueBridge, modelID: nil)
        }
    }

    static func lights(_ data: Data) throws -> [HueLight] {
        try resources(data).compactMap(light).sorted {
            $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
    }

    private static func light(_ item: [String: Any]) -> HueLight? {
        guard let id = item["id"] as? String else { return nil }
        let owner = item["owner"] as? [String: Any]
        let metadata = item["metadata"] as? [String: Any]
        let dimming = item["dimming"] as? [String: Any]
        let color = item["color"] as? [String: Any]
        let temperature = item["color_temperature"] as? [String: Any]
        let schema = temperature?["mirek_schema"] as? [String: Any]

        var light = HueLight(
            id: id,
            name: (metadata?["name"] as? String) ?? L10n.hueLight,
            deviceID: (owner?["rid"] as? String) ?? "",
            supportsDimming: dimming != nil,
            supportsColor: color != nil,
            supportsColorTemperature: temperature != nil
        )
        light.isOn = ((item["on"] as? [String: Any])?["on"] as? Bool) ?? false
        if let level = (dimming?["brightness"] as? NSNumber)?.doubleValue {
            light.brightness = level
        }
        if let point = color?["xy"] as? [String: Any],
           let x = (point["x"] as? NSNumber)?.doubleValue,
           let y = (point["y"] as? NSNumber)?.doubleValue {
            light.xy = XYPoint(x: x, y: y)
        }
        light.mirek = (temperature?["mirek"] as? NSNumber)?.intValue
        let dynamics = item["dynamics"] as? [String: Any]
        light.drifts = dynamics?["status"] as? String == TakeOver.drifting
        light.canDrift = (dynamics?["status_values"] as? [String])?.contains(TakeOver.drifting) ?? false
        if let lower = (schema?["mirek_minimum"] as? NSNumber)?.intValue,
           let upper = (schema?["mirek_maximum"] as? NSNumber)?.intValue, lower < upper {
            light.mirekMin = lower
            light.mirekMax = upper
        }
        return light
    }

    /// The scenes of a bridge, as far as the app looks at them.
    static func scenes(_ data: Data) throws -> [HueScene] {
        try resources(data).compactMap { item in
            guard let id = item["id"] as? String else { return nil }
            let actions = (item["actions"] as? [[String: Any]]) ?? []
            return HueScene(
                id: id,
                groupID: ((item["group"] as? [String: Any])?["rid"] as? String) ?? "",
                appdata: ((item["metadata"] as? [String: Any])?["appdata"] as? String) ?? "",
                active: ((item["status"] as? [String: Any])?["active"] as? String) ?? "inactive",
                lightIDs: actions.compactMap { ($0["target"] as? [String: Any])?["rid"] as? String }
            )
        }
    }

    /// The id of what a `POST` made: `{"data": [{"rid": …}]}`.
    static func madeResource(_ data: Data) -> String? {
        guard let made = (try? resources(data))?.first else { return nil }
        return (made["rid"] as? String) ?? (made["id"] as? String)
    }

    /// What the bridge says it refused, when an answer carries errors; nil when it carries none.
    static func refusal(_ data: Data) -> String? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let errors = root["errors"] as? [[String: Any]], let first = errors.first else { return nil }
        return (first["description"] as? String) ?? L10n.hueErrorNotUnderstood
    }

    /// Builds the list a person picks a target from: all lights, then rooms, then zones.
    /// Only dimmable lights count; on/off plugs are never driven by a show.
    static func groups(
        rooms: [[String: Any]],
        zones: [[String: Any]],
        home: [[String: Any]],
        lights: [HueLight]
    ) -> [HueGroup] {
        let showLights = lights.filter(\.supportsDimming)
        var result: [HueGroup] = []

        if !showLights.isEmpty {
            result.append(HueGroup(
                id: "home",
                name: L10n.hueAllLights,
                kind: .home,
                lightIDs: showLights.map(\.id),
                groupedLightID: home.lazy.compactMap(groupedLight).first
            ))
        }
        for (items, kind) in [(rooms, HueGroup.Kind.room), (zones, HueGroup.Kind.zone)] {
            let groups: [HueGroup] = items.compactMap { item in
                guard let id = item["id"] as? String else { return nil }
                let children = (item["children"] as? [[String: Any]]) ?? []
                let devices = Set(children.filter { $0["rtype"] as? String == "device" }.compactMap { $0["rid"] as? String })
                let direct = Set(children.filter { $0["rtype"] as? String == "light" }.compactMap { $0["rid"] as? String })
                let members = showLights.filter { direct.contains($0.id) || devices.contains($0.deviceID) }
                guard !members.isEmpty else { return nil }
                let name = ((item["metadata"] as? [String: Any])?["name"] as? String) ?? (kind == .room ? L10n.placeRoom : L10n.placeZone)
                return HueGroup(id: id, name: name, kind: kind, lightIDs: members.map(\.id), groupedLightID: groupedLight(item))
            }
            result += groups.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        }
        return result
    }

    private static func groupedLight(_ item: [String: Any]) -> String? {
        let services = (item["services"] as? [[String: Any]]) ?? []
        return services.first { $0["rtype"] as? String == "grouped_light" }?["rid"] as? String
    }
}
