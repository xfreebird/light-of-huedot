import XCTest
@testable import LightOfDot

/// The connection to a bridge: the app decides itself which certificate it accepts. Before pairing it takes
/// whatever is shown and remembers it; afterwards only that one, and nothing is sent to anything else.
final class TransportTests: XCTestCase {
    private var bridge: StandInBridge!
    private let another = String(repeating: "00", count: 32)

    override func setUpWithError() throws {
        bridge = try StandInBridge()
    }

    override func tearDown() {
        bridge?.stop()
        bridge = nil
    }

    private func transport(pinned: String?, checksAtHandshake: Bool = true) -> HueTransport {
        HueTransport(host: "127.0.0.1", port: bridge.port, pinnedFingerprint: pinned, checksAtHandshake: checksAtHandshake)
    }

    private func expectError(_ expected: HueError, _ what: String, from work: () async throws -> (status: Int, data: Data)) async {
        do {
            let answer = try await work()
            XCTFail("\(what): got an answer with status \(answer.status)")
        } catch let error as HueError {
            XCTAssertEqual(error, expected, what)
        } catch {
            XCTFail("\(what): \(error)")
        }
    }

    func testBeforePairingAnyCertificateIsAcceptedAndRemembered() async throws {
        let transport = transport(pinned: nil)
        XCTAssertNil(transport.observedFingerprint)
        let answer = try await transport.send(method: "GET", path: "/api/0/config", headers: [:], body: nil, timeout: 5)
        XCTAssertEqual(answer.status, 200)
        XCTAssertEqual(try HueParser.config(answer.data).id, "001788fffe000001")
        XCTAssertEqual(transport.observedFingerprint, bridge.fingerprint)
        XCTAssertEqual(transport.observedFingerprint?.count, 64)
        XCTAssertEqual(bridge.requests, ["GET /api/0/config"])
    }

    func testThePinnedCertificateIsAccepted() async throws {
        // However the pin is written.
        let transport = transport(pinned: bridge.fingerprint.uppercased())
        let config = try await HueAPI(http: transport, appKey: nil).config()
        XCTAssertEqual(config.name, "Stand-in")
        XCTAssertEqual(config.modelID, "BSB002")
        let key = try await HueAPI(http: transport, appKey: nil).createAppKey()
        XCTAssertEqual(key, "stand-in-key")
        XCTAssertEqual(bridge.requests, ["GET /api/0/config", "POST /api"])
    }

    func testAnotherCertificateIsRefusedAndNothingIsSent() async throws {
        let transport = transport(pinned: another)
        await expectError(.identityChanged, "the first request") {
            try await transport.send(method: "GET", path: "/api/0/config", headers: [:], body: nil, timeout: 5)
        }
        // And again: a refusal is not forgotten because a connection was tried before.
        await expectError(.identityChanged, "the second request") {
            try await transport.send(method: "PUT", path: "/clip/v2/resource/light/1", headers: ["hue-application-key": "secret"], body: Data("{}".utf8), timeout: 5)
        }
        // What it showed is still known, so the app can say that the bridge changed.
        XCTAssertEqual(transport.observedFingerprint, bridge.fingerprint)
        XCTAssertEqual(bridge.requests, [], "nothing reaches a device that shows another certificate")
    }

    func testTheCheckBeforeSendingHoldsOnItsOwn() async throws {
        // Without the check while the connection is made, the one before each request still refuses.
        let transport = transport(pinned: another, checksAtHandshake: false)
        await expectError(.identityChanged, "the request") {
            try await transport.send(method: "PUT", path: "/clip/v2/resource/light/1", headers: ["hue-application-key": "secret"], body: Data("{}".utf8), timeout: 5)
        }
        XCTAssertEqual(bridge.requests, [])
        // And lets the right one through.
        let right = self.transport(pinned: bridge.fingerprint, checksAtHandshake: false)
        let answer = try await right.send(method: "GET", path: "/api/0/config", headers: [:], body: nil, timeout: 5)
        XCTAssertEqual(answer.status, 200)
    }

    func testHeadersAndBodyArriveAndTheAnswerComesBack() async throws {
        let transport = transport(pinned: bridge.fingerprint)
        let sent = #"{"on":{"on":true}}"#
        let answer = try await transport.send(method: "PUT", path: "/echo", headers: ["hue-application-key": "the-key"], body: Data(sent.utf8), timeout: 5)
        XCTAssertEqual(answer.status, 200)
        let echoed = try XCTUnwrap(JSONSerialization.jsonObject(with: answer.data) as? [String: String])
        XCTAssertEqual(echoed, ["key": "the-key", "body": sent])

        // A status that is not success is an answer too, not a failure of the connection.
        let missing = try await transport.send(method: "GET", path: "/missing", headers: [:], body: nil, timeout: 5)
        XCTAssertEqual(missing.status, 404)
    }

    func testManyRequestsShareTheConnectionAndAllComeBack() async throws {
        let transport = transport(pinned: bridge.fingerprint)
        try await withThrowingTaskGroup(of: Int.self) { group in
            for _ in 0..<12 {
                group.addTask {
                    try await transport.send(method: "GET", path: "/api/0/config", headers: [:], body: nil, timeout: 5).status
                }
            }
            for try await status in group {
                XCTAssertEqual(status, 200)
            }
        }
        XCTAssertEqual(bridge.requests.count, 12)
    }

    func testNothingListeningIsUnreachable() async throws {
        let port = bridge.port
        bridge.stop()
        let transport = HueTransport(host: "127.0.0.1", port: port, pinnedFingerprint: nil)
        do {
            _ = try await transport.send(method: "GET", path: "/api/0/config", headers: [:], body: nil, timeout: 3)
            XCTFail("an answer from nothing")
        } catch HueError.unreachable {
            // As it should be.
        } catch {
            XCTFail("\(error)")
        }
    }

    func testAnAddressThatIsNotOneIsRefusedWithoutAsking() async {
        for (host, path) in [("127.0.0.1/api", "/x"), ("not an address", "/x"), ("127.0.0.1", "x")] {
            let transport = HueTransport(host: host, port: bridge.port, pinnedFingerprint: nil)
            await expectError(.unreachable(L10n.hueErrorAddressInvalid), host) {
                try await transport.send(method: "GET", path: path, headers: [:], body: nil, timeout: 2)
            }
        }
        XCTAssertEqual(bridge.requests, [])
    }
}

/// The decision itself, without a network.
final class BridgeTrustTests: XCTestCase {
    private let certificate = Data("not really a certificate, but bytes are bytes".utf8)

    private func accepts(_ trust: BridgeTrust, _ der: Data?) -> Bool {
        guard let der else { return trust.accepts(der: nil) }
        return [UInt8](der).withUnsafeBufferPointer { trust.accepts(der: $0) }
    }

    func testTheFingerprintIsSHA256AsLowercaseHex() {
        XCTAssertEqual(BridgeTrust.fingerprint(of: Data("abc".utf8)), "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
    }

    func testWithoutAPinEverythingIsAcceptedAndRemembered() {
        let trust = BridgeTrust(pinned: nil)
        XCTAssertNil(trust.observed)
        XCTAssertTrue(accepts(trust, certificate))
        XCTAssertEqual(trust.observed, BridgeTrust.fingerprint(of: certificate))
        XCTAssertFalse(trust.takeMismatch())
    }

    func testWithAPinOnlyThatCertificateIsAccepted() {
        let trust = BridgeTrust(pinned: BridgeTrust.fingerprint(of: certificate).uppercased())
        XCTAssertTrue(accepts(trust, certificate))
        XCTAssertFalse(trust.takeMismatch())
        XCTAssertFalse(accepts(trust, Data("another".utf8)))
        XCTAssertEqual(trust.observed, BridgeTrust.fingerprint(of: Data("another".utf8)))
        XCTAssertTrue(trust.takeMismatch(), "the refusal was because of the pin")
        XCTAssertFalse(trust.takeMismatch(), "and that is said once")
    }

    func testNoCertificateAtAllIsRefused() {
        XCTAssertFalse(accepts(BridgeTrust(pinned: nil), nil))
        XCTAssertFalse(accepts(BridgeTrust(pinned: nil), Data()))
        let pinned = BridgeTrust(pinned: BridgeTrust.fingerprint(of: certificate))
        XCTAssertFalse(accepts(pinned, nil))
        XCTAssertTrue(pinned.takeMismatch())
    }
}
