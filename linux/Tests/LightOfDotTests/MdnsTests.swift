import XCTest
@testable import LightOfDot

/// Builds the packets a bridge sends, so reading them can be tested without a network.
private struct DnsPacket {
    private var bytes: [UInt8] = [0, 0, 0x84, 0, 0, 0, 0, 0, 0, 0, 0, 0]
    private var answers = 0

    static func name(_ name: String) -> [UInt8] {
        var bytes: [UInt8] = []
        for label in name.split(separator: ".") {
            bytes.append(UInt8(label.utf8.count))
            bytes += Array(label.utf8)
        }
        return bytes + [0]
    }

    /// A pointer to a name that is already in the packet, at `offset`.
    static func pointer(_ offset: Int) -> [UInt8] {
        [UInt8(0xC0 | (offset >> 8)), UInt8(offset & 0xFF)]
    }

    static func texts(_ entries: String...) -> [UInt8] {
        entries.flatMap { [UInt8($0.utf8.count)] + Array($0.utf8) }
    }

    static func service(port: Int, target: [UInt8]) -> [UInt8] {
        [0, 0, 0, 0, UInt8(port >> 8), UInt8(port & 0xFF)] + target
    }

    var count: Int { bytes.count }

    mutating func record(_ name: [UInt8], _ type: Int, _ data: [UInt8]) {
        bytes += name
        bytes += [UInt8(type >> 8), UInt8(type & 0xFF), 0, 1, 0, 0, 0, 120, UInt8(data.count >> 8), UInt8(data.count & 0xFF)]
        bytes += data
        answers += 1
    }

    func build() -> [UInt8] {
        var packet = bytes
        packet[6] = UInt8(answers >> 8)
        packet[7] = UInt8(answers & 0xFF)
        return packet
    }
}

/// The same cases as the Windows app's tests of its reader, with addresses from the ranges kept for examples.
final class MdnsTests: XCTestCase {
    private let instance = "Hue Bridge - 1A2B3C._hue._tcp.local"

    func testTheQuestionAsksForTheHueServiceAndForADirectAnswer() {
        let query = MdnsMessage.query()
        let expected: [UInt8] = [0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0]
            + [4] + Array("_hue".utf8) + [4] + Array("_tcp".utf8) + [5] + Array("local".utf8) + [0]
            + [0, 12, 0x80, 1]
        XCTAssertEqual(query, expected)
        // Asked the ordinary way, the answer goes to everybody on the network.
        XCTAssertEqual(MdnsMessage.query(unicastResponse: false).dropLast().last, 0x00)
        // A question is not an answer: it names no bridge.
        XCTAssertEqual(MdnsMessage.bridges(in: query, sender: "192.0.2.9"), [])
    }

    func testAnAnswerNamesTheBridgeWithItsAddressIdAndModel() {
        var packet = DnsPacket()
        packet.record(DnsPacket.name("_hue._tcp.local"), 12, DnsPacket.name(instance))
        packet.record(DnsPacket.name(instance), 33, DnsPacket.service(port: 443, target: DnsPacket.name("001788fffe1a2b3c.local")))
        packet.record(DnsPacket.name(instance), 16, DnsPacket.texts("bridgeid=001788FFFE1A2B3C", "modelid=BSB002"))
        packet.record(DnsPacket.name("001788fffe1a2b3c.local"), 1, [192, 0, 2, 20])

        let bridges = MdnsMessage.bridges(in: packet.build(), sender: "192.0.2.99")
        XCTAssertEqual(bridges.count, 1)
        // The address the answer carries wins over the one it came from.
        XCTAssertEqual(bridges.first?.address, "192.0.2.20")
        XCTAssertEqual(bridges.first?.name, "Hue Bridge - 1A2B3C")
        XCTAssertEqual(bridges.first?.bridgeID, "001788fffe1a2b3c")
        XCTAssertEqual(bridges.first?.modelID, "BSB002")
    }

    func testNamesSaidOnceAndPointedToAfterwardsAreFollowed() {
        // The service name sits right after the 12-byte header; later records point back to it.
        var packet = DnsPacket()
        let service = 12
        packet.record(DnsPacket.name("_hue._tcp.local"), 12, DnsPacket.name("Hue Bridge - 1A2B3C").dropLast() + DnsPacket.pointer(service))
        let instance = service + DnsPacket.name("_hue._tcp.local").count + 10
        packet.record(DnsPacket.pointer(instance), 16, DnsPacket.texts("bridgeid=001788fffe1a2b3c"))

        let bridges = MdnsMessage.bridges(in: packet.build(), sender: "192.0.2.20")
        XCTAssertEqual(bridges, [AnnouncedBridge(address: "192.0.2.20", name: "Hue Bridge - 1A2B3C", bridgeID: "001788fffe1a2b3c", modelID: nil)])
    }

    func testAnAnswerWithoutAnAddressUsesWhereItCameFrom() {
        var packet = DnsPacket()
        packet.record(DnsPacket.name("_hue._tcp.local"), 12, DnsPacket.name(instance))
        let bridges = MdnsMessage.bridges(in: packet.build(), sender: "192.0.2.31")
        XCTAssertEqual(bridges.map(\.address), ["192.0.2.31"])
        XCTAssertNil(bridges.first?.bridgeID)

        // With nowhere it came from either, there is nothing to list.
        XCTAssertEqual(MdnsMessage.bridges(in: packet.build(), sender: nil), [])
    }

    func testOtherServicesAreNotBridges() {
        var packet = DnsPacket()
        packet.record(DnsPacket.name("_airplay._tcp.local"), 12, DnsPacket.name("Living Room._airplay._tcp.local"))
        packet.record(DnsPacket.name("Living Room._airplay._tcp.local"), 16, DnsPacket.texts("bridgeid=1"))
        XCTAssertEqual(MdnsMessage.bridges(in: packet.build(), sender: "192.0.2.40"), [])
    }

    func testDamagedPacketsNameNothingAndNeverCrash() {
        var packet = DnsPacket()
        packet.record(DnsPacket.name("_hue._tcp.local"), 12, DnsPacket.name(instance))
        packet.record(DnsPacket.name(instance), 33, DnsPacket.service(port: 443, target: DnsPacket.name("b.local")))
        packet.record(DnsPacket.name("b.local"), 1, [192, 0, 2, 20])
        let good = packet.build()
        // Cut anywhere, it is still read without an error.
        for length in 0..<good.count {
            _ = MdnsMessage.bridges(in: Array(good.prefix(length)), sender: "192.0.2.20")
        }
        XCTAssertEqual(MdnsMessage.bridges(in: [], sender: "192.0.2.20"), [])
        XCTAssertEqual(MdnsMessage.bridges(in: [UInt8](repeating: 0, count: 11), sender: "192.0.2.20"), [])

        // A name that points at itself would never end.
        let loop: [UInt8] = [0, 0, 0x84, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0xC0, 12, 0, 12, 0, 1, 0, 0, 0, 0, 0, 0]
        XCTAssertEqual(MdnsMessage.bridges(in: loop, sender: "192.0.2.20"), [])

        // Random bytes are just noise.
        var random = SeededRandom(seed: 7)
        for _ in 0..<500 {
            let noise = (0..<Int(random.next() % 200)).map { _ in UInt8(truncatingIfNeeded: random.next()) }
            _ = MdnsMessage.bridges(in: noise, sender: "192.0.2.20")
        }
    }
}

/// What the search does with an address before anything is asked.
final class DiscoveryTests: XCTestCase {
    func testWhatPeopleTypeIsReadAsAnAddress() {
        XCTAssertEqual(HueDiscovery.normalizedHost("  HTTPS://192.0.2.20/api  "), "192.0.2.20")
        XCTAssertEqual(HueDiscovery.normalizedHost("http://Bridge.local"), "bridge.local")
        XCTAssertEqual(HueDiscovery.normalizedHost("192.0.2.20"), "192.0.2.20")
        XCTAssertNil(HueDiscovery.normalizedHost("not an address!"))
        XCTAssertNil(HueDiscovery.normalizedHost("192.0.2.20:8443"), "a port is not part of a bridge's address")
        XCTAssertNil(HueDiscovery.normalizedHost("user@192.0.2.20"))
        XCTAssertNil(HueDiscovery.normalizedHost("   "))
    }

    func testABridgesNameOnTheNetworkComesFromItsId() {
        XCTAssertEqual(HueDiscovery.localHostname(forBridgeID: "001788FFFE1A2B3C"), "0017881a2b3c.local")
        XCTAssertNil(HueDiscovery.localHostname(forBridgeID: "0017881a2b3c"))
        XCTAssertNil(HueDiscovery.localHostname(forBridgeID: "001788aaaa1a2b3c"))
    }

    func testTheLookupServicesAnswerIsReadAndNonsenseFindsNothing() {
        let answer = Data(#"[{"id":"001788FFFE1A2B3C","internalipaddress":"192.0.2.20","port":443},{"id":"","internalipaddress":"192.0.2.21"}]"#.utf8)
        XCTAssertEqual(HueParser.cloudDiscovery(answer), [DiscoveredBridge(id: "001788fffe1a2b3c", host: "192.0.2.20", name: L10n.hueBridge, modelID: nil)])
        XCTAssertEqual(HueParser.cloudDiscovery(Data("<html>busy</html>".utf8)), [])
        XCTAssertEqual(HueParser.cloudDiscovery(Data("{}".utf8)), [])
    }
}
