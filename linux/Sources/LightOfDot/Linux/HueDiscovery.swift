import Foundation
import Observation

/// Finds Hue Bridges: the local network first (mDNS, service `_hue._tcp`), the Hue cloud lookup only if
/// that finds nothing, and a typed address as the last resort.
///
/// The same as the iOS app's class of this name, which asks Bonjour through Apple's Network framework.
@MainActor
@Observable
final class HueDiscovery {
    private(set) var bridges: [DiscoveredBridge] = []
    private(set) var isSearching = false

    @ObservationIgnored private var listener: MdnsListener?
    @ObservationIgnored private var asked: Set<String> = []
    @ObservationIgnored private var timers: [Task<Void, Never>] = []
    @ObservationIgnored private var generation = 0

    /// Starts a fresh search. It ends by itself after about ten seconds. In demo mode nothing is searched
    /// for on the network: the two bridges of demo mode are what is found.
    func start(demo: Bool = false) {
        stop()
        guard !demo else {
            bridges = DemoBridge.allCases.map(\.discovered)
            return
        }
        bridges = []
        isSearching = true
        generation += 1
        let current = generation

        let listener = MdnsListener()
        listener.start { [weak self] announced in
            Task { @MainActor in
                await self?.heard(announced, generation: current)
            }
        }
        self.listener = listener

        timers.append(Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled else { return }
            await self?.askCloudIfEmpty(generation: current)
        })
        timers.append(Task { [weak self] in
            try? await Task.sleep(for: .seconds(10))
            guard !Task.isCancelled else { return }
            self?.finish(generation: current)
        })
    }

    func stop() {
        listener?.stop()
        listener = nil
        timers.forEach { $0.cancel() }
        timers = []
        asked = []
        isSearching = false
    }

    /// Searches for up to `timeout` seconds for one particular bridge and returns its current address.
    func locate(bridgeID: String, timeout: TimeInterval = 6) async -> String? {
        start()
        defer { stop() }
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if let match = bridges.first(where: { $0.id == bridgeID }) {
                return match.host
            }
            try? await Task.sleep(for: .milliseconds(250))
        }
        return nil
    }

    /// Checks that `input` is the address of a bridge and returns what it says about itself.
    static func probe(_ input: String) async throws -> DiscoveredBridge {
        guard let host = normalizedHost(input) else {
            throw HueError.unreachable(L10n.connectAddressInvalid)
        }
        let config = try await HueAPI(http: HueTransport(host: host, pinnedFingerprint: nil), appKey: nil).config()
        return DiscoveredBridge(id: config.id, host: host, name: config.name, modelID: config.modelID)
    }

    /// Accepts what people actually type or paste: spaces, a scheme, a trailing path.
    nonisolated static func normalizedHost(_ input: String) -> String? {
        var host = input.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        for scheme in ["https://", "http://"] where host.hasPrefix(scheme) {
            host.removeFirst(scheme.count)
        }
        if let slash = host.firstIndex(of: "/") {
            host = String(host[..<slash])
        }
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789.-")
        guard !host.isEmpty, host.unicodeScalars.allSatisfy(allowed.contains) else { return nil }
        return host
    }

    /// A bridge announces itself as `<mac address>.local`, and its id is that address with `fffe` in the middle.
    nonisolated static func localHostname(forBridgeID id: String) -> String? {
        let hex = id.lowercased()
        guard hex.count == 16, hex.dropFirst(6).hasPrefix("fffe") else { return nil }
        return "\(hex.prefix(6))\(hex.suffix(6)).local"
    }

    /// An announcement is repeated while the search runs; each address is looked at once.
    private func heard(_ announced: AnnouncedBridge, generation current: Int) async {
        guard current == generation, !asked.contains(announced.address) else { return }
        asked.insert(announced.address)
        let name = announced.name ?? L10n.hueBridge
        if let bridgeID = announced.bridgeID {
            add(DiscoveredBridge(id: bridgeID, host: announced.address, name: name, modelID: announced.modelID))
        } else if let found = try? await Self.probe(announced.address) {
            // It said it is a bridge and not which one: it is asked.
            guard current == generation else { return }
            add(DiscoveredBridge(id: found.id, host: announced.address, name: name, modelID: found.modelID))
        }
    }

    private func askCloudIfEmpty(generation current: Int) async {
        guard current == generation, bridges.isEmpty else { return }
        let lookup = HTTPSClient(trust: nil)
        guard let answer = try? await lookup.send(
            method: "GET", url: "https://discovery.meethue.com/", headers: ["Accept": "application/json"], body: nil, timeout: 5
        ), answer.status == 200, current == generation else { return }
        HueParser.cloudDiscovery(answer.data).forEach(add)
    }

    private func finish(generation current: Int) {
        guard current == generation else { return }
        listener?.stop()
        listener = nil
        isSearching = false
    }

    private func add(_ bridge: DiscoveredBridge) {
        if let index = bridges.firstIndex(where: { $0.id == bridge.id }) {
            // The bridge's own announcement knows its name; keep it over the generic cloud entry.
            if bridges[index].name == L10n.hueBridge {
                bridges[index] = bridge
            }
        } else {
            bridges.append(bridge)
        }
    }
}
