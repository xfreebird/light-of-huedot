import XCTest
@testable import LightOfDot

/// Two bridges over the app's own connection (spec/bridges.md, sections 1 and 3): stand-ins on this machine,
/// each with its own certificate, id and name. What the app does with several bridges is covered by the
/// shared `SeveralBridgesTests`, without a network.
@MainActor
final class TwoBridgesTests: XCTestCase {
    private var up: StandInBridge!
    private var down: StandInBridge!
    private static let upID = "001788fffe000001", downID = "001788fffe000002"

    override func setUp() async throws {
        up = try StandInBridge(id: Self.upID, name: "Upstairs")
        down = try StandInBridge(id: Self.downID, name: "Downstairs")
    }

    override func tearDown() async throws {
        up?.stop()
        down?.stop()
    }

    private func model() -> AppModel {
        let ports = [Self.upID: up.port, Self.downID: down.port]
        return AppModel(
            storage: Storage(defaults: FileDefaults(settings: nil, shows: nil)),
            transport: { HueTransport(host: "127.0.0.1", port: ports[$0.id], pinnedFingerprint: $0.fingerprint) }
        )
    }

    private func paired(_ id: String, _ fingerprint: String) -> PairedBridge {
        PairedBridge(id: id, host: "127.0.0.1", name: "Hue Bridge", fingerprint: fingerprint)
    }

    func testEachIsAskedOnItsOwnConnectionAndCalledWhatItCallsItself() async {
        let model = model()
        await model.adopt(paired(Self.upID, up.fingerprint))
        await model.adopt(paired(Self.downID, down.fingerprint))
        XCTAssertEqual(model.bridges.map(\.name), ["Upstairs", "Downstairs"])
        XCTAssertEqual(model.bridges.map(\.state), [.reachable, .reachable])
        XCTAssertTrue(up.requests.contains("GET /clip/v2/resource/light"))
        XCTAssertTrue(down.requests.contains("GET /clip/v2/resource/light"))
    }

    /// A device that shows another certificate than the bridge did is sent nothing, and the other bridge
    /// is used as usual.
    func testAnotherCertificateConcernsThatBridgeOnly() async {
        let model = model()
        await model.adopt(paired(Self.upID, up.fingerprint))
        await model.adopt(paired(Self.downID, up.fingerprint))
        XCTAssertEqual(model.bridges.map(\.state), [.reachable, .needsPairing])
        XCTAssertEqual(model.troubles.map(\.id), [Self.downID])
        XCTAssertFalse(model.needsPairing)
        XCTAssertEqual(down.requests, [])
    }
}
