import Foundation

/// The one thing the API layer needs from the network. Tests supply a fake.
protocol HueHTTP: Sendable {
    func send(
        method: String,
        path: String,
        headers: [String: String],
        body: Data?,
        timeout: TimeInterval
    ) async throws -> (status: Int, data: Data)
}

/// The calls this app makes to a Hue Bridge.
struct HueAPI: Sendable {
    /// What the bridge files the app's key under: the app, and which kind of device it runs on.
    #if os(Linux)
    static let deviceType = "light_of_dot#linux"
    #else
    static let deviceType = "light_of_dot#ios"
    #endif

    let http: any HueHTTP
    var appKey: String?

    /// Works without a key. Used to check that an address really is a bridge.
    func config() async throws -> BridgeConfig {
        let response = try await http.send(method: "GET", path: "/api/0/config", headers: [:], body: nil, timeout: 5)
        guard (200..<300).contains(response.status) else { throw HueError.badResponse(response.status) }
        return try HueParser.config(response.data)
    }

    /// Asks the bridge for an app key. Throws `linkButtonNotPressed` until someone presses the button.
    func createAppKey() async throws -> String {
        let body = try JSONSerialization.data(withJSONObject: ["devicetype": Self.deviceType])
        let response = try await http.send(method: "POST", path: "/api", headers: [:], body: body, timeout: 5)
        guard (200..<300).contains(response.status) else { throw HueError.badResponse(response.status) }
        return try HueParser.pairing(response.data)
    }

    func lights() async throws -> [HueLight] {
        try HueParser.lights(try await get("light"))
    }

    func groups(for lights: [HueLight]) async throws -> [HueGroup] {
        let rooms = try HueParser.resources(try await get("room"))
        let zones = try HueParser.resources(try await get("zone"))
        // Older bridge software may lack this resource; the app then falls back to per-light commands.
        let home = (try? HueParser.resources(try await get("bridge_home"))) ?? []
        return HueParser.groups(rooms: rooms, zones: zones, home: home, lights: lights)
    }

    func send(_ command: HueCommand) async throws {
        let body = try JSONSerialization.data(withJSONObject: command.update.json)
        let path = "/clip/v2/resource/\(command.resource.rawValue)/\(command.id)"
        let response = try await http.send(method: "PUT", path: path, headers: keyHeaders(), body: body, timeout: 3)
        try check(response.status)
    }

    // MARK: - Scenes (spec/on-the-bridge.md)

    /// Every scene of the bridge, the app's own and the others.
    func scenes() async throws -> [HueScene] {
        try HueParser.scenes(try await get("scene"))
    }

    /// Makes a scene and returns its id. `content` is the request's body as JSON.
    func makeScene(_ content: Data) async throws -> String {
        let data = try await sendScene(method: "POST", id: nil, content: content)
        guard let id = HueParser.madeResource(data) else { throw HueError.malformed }
        return id
    }

    /// Writes into a scene: a show's colours and pace, or a recall.
    func writeScene(id: String, _ content: Data) async throws {
        _ = try await sendScene(method: "PUT", id: id, content: content)
    }

    func deleteScene(id: String) async throws {
        _ = try await sendScene(method: "DELETE", id: id, content: nil)
    }

    /// Making a scene took a real bridge more than a second, so these get longer than a light command.
    private func sendScene(method: String, id: String?, content: Data?) async throws -> Data {
        let path = "/clip/v2/resource/scene" + (id.map { "/" + $0 } ?? "")
        let response = try await http.send(method: method, path: path, headers: keyHeaders(), body: content, timeout: 5)
        try check(response.status)
        // The bridge also answers "done in part", with what it refused.
        if let refusal = HueParser.refusal(response.data) {
            throw HueError.bridge(refusal)
        }
        return response.data
    }

    private func get(_ resource: String) async throws -> Data {
        let path = "/clip/v2/resource/\(resource)"
        let response = try await http.send(method: "GET", path: path, headers: keyHeaders(), body: nil, timeout: 5)
        try check(response.status)
        return response.data
    }

    private func keyHeaders() throws -> [String: String] {
        guard let appKey else { throw HueError.unauthorized }
        return ["hue-application-key": appKey]
    }

    private func check(_ status: Int) throws {
        switch status {
        case 200..<300: return
        case 401, 403: throw HueError.unauthorized
        case 429, 503: throw HueError.rateLimited
        default: throw HueError.badResponse(status)
        }
    }
}
