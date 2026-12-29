import Foundation
import Network
import Observation

/// Finds Hue Bridges: Bonjour first, the Hue cloud lookup only if Bonjour finds nothing,
/// and a manual address as the last resort.
@MainActor
@Observable
final class HueDiscovery {
    private(set) var bridges: [DiscoveredBridge] = []
    private(set) var isSearching = false

    @ObservationIgnored private var browser: NWBrowser?
    @ObservationIgnored private var resolving: Set<String> = []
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
        // The app that hosts the unit tests must not go and look for a real bridge.
        guard NSClassFromString("XCTestCase") == nil else { return }
        bridges = []
        isSearching = true
        generation += 1
        let current = generation

        let browser = NWBrowser(for: .bonjourWithTXTRecord(type: "_hue._tcp", domain: nil), using: NWParameters())
        browser.browseResultsChangedHandler = { [weak self] results, _ in
            Task { @MainActor in
                self?.handle(results, generation: current)
            }
        }
        browser.start(queue: .main)
        self.browser = browser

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
        browser?.cancel()
        browser = nil
        timers.forEach { $0.cancel() }
        timers = []
        resolving = []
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

    private func handle(_ results: Set<NWBrowser.Result>, generation current: Int) {
        guard current == generation else { return }
        for result in results {
            guard case let .service(name, _, _, _) = result.endpoint, !resolving.contains(name) else { continue }
            resolving.insert(name)
            let record: NWTXTRecord?
            if case let .bonjour(found) = result.metadata {
                record = found
            } else {
                record = nil
            }
            let bridgeID = record?["bridgeid"]?.lowercased()
            let modelID = record?["modelid"]
            let endpoint = result.endpoint
            Task { [weak self] in
                let address = await Self.resolveIPv4(endpoint)
                await self?.resolved(name: name, bridgeID: bridgeID, modelID: modelID, address: address, generation: current)
            }
        }
    }

    private func resolved(name: String, bridgeID: String?, modelID: String?, address: String?, generation current: Int) async {
        guard current == generation else { return }
        if let bridgeID, let host = address ?? Self.localHostname(forBridgeID: bridgeID) {
            add(DiscoveredBridge(id: bridgeID, host: host, name: name, modelID: modelID))
        } else if let address, let found = try? await Self.probe(address) {
            guard current == generation else { return }
            add(DiscoveredBridge(id: found.id, host: address, name: name, modelID: found.modelID))
        }
    }

    private func askCloudIfEmpty(generation current: Int) async {
        guard current == generation, bridges.isEmpty, let url = URL(string: "https://discovery.meethue.com/") else { return }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 5)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200,
              current == generation else { return }
        HueParser.cloudDiscovery(data).forEach(add)
    }

    private func finish(generation current: Int) {
        guard current == generation else { return }
        browser?.cancel()
        browser = nil
        isSearching = false
    }

    private func add(_ bridge: DiscoveredBridge) {
        if let index = bridges.firstIndex(where: { $0.id == bridge.id }) {
            // Bonjour knows the bridge's own name; keep it over the generic cloud entry.
            if bridges[index].name == L10n.hueBridge {
                bridges[index] = bridge
            }
        } else {
            bridges.append(bridge)
        }
    }

    /// Bonjour hands back a service name, not an address. Opening a connection is how
    /// Network.framework resolves it; the connection is closed as soon as the address is known.
    private nonisolated static func resolveIPv4(_ endpoint: NWEndpoint, timeout: TimeInterval = 4) async -> String? {
        let parameters = NWParameters.tcp
        if let ip = parameters.defaultProtocolStack.internetProtocol as? NWProtocolIP.Options {
            ip.version = .v4
        }
        let connection = NWConnection(to: endpoint, using: parameters)
        let queue = DispatchQueue(label: "com.xfreebird.lightofhuedot.resolve")
        return await withCheckedContinuation { (continuation: CheckedContinuation<String?, Never>) in
            let once = ResumeOnce(continuation)
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    var address: String?
                    if case let .hostPort(host, _)? = connection.currentPath?.remoteEndpoint, case let .ipv4(ipv4) = host {
                        address = ipv4.rawValue.map { String($0) }.joined(separator: ".")
                    }
                    once.resume(address)
                    connection.cancel()
                case .failed, .cancelled:
                    once.resume(nil)
                default:
                    break
                }
            }
            connection.start(queue: queue)
            queue.asyncAfter(deadline: .now() + timeout) {
                once.resume(nil)
                connection.cancel()
            }
        }
    }
}

/// Lets several callbacks race to answer one continuation; only the first answer counts.
private final class ResumeOnce: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<String?, Never>?

    init(_ continuation: CheckedContinuation<String?, Never>) {
        self.continuation = continuation
    }

    func resume(_ value: String?) {
        lock.lock()
        let pending = continuation
        continuation = nil
        lock.unlock()
        pending?.resume(returning: value)
    }
}
