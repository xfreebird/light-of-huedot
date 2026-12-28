import XCTest
@testable import LightOfDot

final class BridgeTests: XCTestCase {
    private let lightsJSON = """
    {"errors":[],"data":[
      {"id":"l-sofa","owner":{"rid":"dev-2","rtype":"device"},"metadata":{"name":"Sofa"},"on":{"on":true},
       "dimming":{"brightness":42.5},"color":{"xy":{"x":0.4,"y":0.5}},
       "color_temperature":{"mirek":null,"mirek_schema":{"mirek_minimum":153,"mirek_maximum":454}}},
      {"id":"l-desk","owner":{"rid":"dev-1","rtype":"device"},"metadata":{"name":"Desk"},"on":{"on":false},
       "dimming":{"brightness":100},
       "color_temperature":{"mirek":366,"mirek_schema":{"mirek_minimum":153,"mirek_maximum":454}}},
      {"id":"l-plug","owner":{"rid":"dev-3","rtype":"device"},"metadata":{"name":"Plug"},"on":{"on":true}}
    ]}
    """

    private let roomsJSON = """
    {"errors":[],"data":[
      {"id":"r-living","metadata":{"name":"Living room"},
       "children":[{"rid":"dev-2","rtype":"device"},{"rid":"dev-3","rtype":"device"}],
       "services":[{"rid":"g-living","rtype":"grouped_light"}]},
      {"id":"r-hall","metadata":{"name":"Hall"},
       "children":[{"rid":"dev-3","rtype":"device"}],
       "services":[{"rid":"g-hall","rtype":"grouped_light"}]},
      {"id":"r-bedroom","metadata":{"name":"Bedroom"},
       "children":[{"rid":"dev-1","rtype":"device"}],
       "services":[{"rid":"g-bedroom","rtype":"grouped_light"}]}
    ]}
    """

    private let zonesJSON = """
    {"errors":[],"data":[
      {"id":"z-down","metadata":{"name":"Downstairs"},
       "children":[{"rid":"l-sofa","rtype":"light"},{"rid":"l-desk","rtype":"light"}],
       "services":[{"rid":"g-down","rtype":"grouped_light"}]}
    ]}
    """

    private let homeJSON = """
    {"errors":[],"data":[{"id":"h-1","children":[],"services":[{"rid":"g-home","rtype":"grouped_light"}]}]}
    """

    func testLightsAreParsedWithTheirAbilitiesAndSortedByName() throws {
        let lights = try HueParser.lights(Data(lightsJSON.utf8))
        XCTAssertEqual(lights.map(\.name), ["Desk", "Plug", "Sofa"])

        let desk = lights[0], plug = lights[1], sofa = lights[2]
        XCTAssertEqual(sofa.deviceID, "dev-2")
        XCTAssertTrue(sofa.supportsDimming && sofa.supportsColor && sofa.supportsColorTemperature)
        XCTAssertTrue(sofa.isOn)
        XCTAssertEqual(sofa.brightness, 42.5)
        XCTAssertEqual(sofa.xy, XYPoint(x: 0.4, y: 0.5))
        XCTAssertNil(sofa.mirek, "a light in colour mode reports no colour temperature")
        XCTAssertEqual(sofa.mirekMax, 454)

        XCTAssertFalse(desk.supportsColor)
        XCTAssertTrue(desk.supportsColorTemperature)
        XCTAssertFalse(desk.isOn)
        XCTAssertEqual(desk.mirek, 366)

        XCTAssertFalse(plug.supportsDimming, "a plug has no dimming and is never a show light")
    }

    func testGroupsListAllLightsThenRoomsThenZonesWithoutPlugs() throws {
        let lights = try HueParser.lights(Data(lightsJSON.utf8))
        let groups = HueParser.groups(
            rooms: try HueParser.resources(Data(roomsJSON.utf8)),
            zones: try HueParser.resources(Data(zonesJSON.utf8)),
            home: try HueParser.resources(Data(homeJSON.utf8)),
            lights: lights
        )

        XCTAssertEqual(groups.map(\.name), ["All lights", "Bedroom", "Living room", "Downstairs"])
        XCTAssertEqual(groups.map(\.kind), [.home, .room, .room, .zone])
        XCTAssertEqual(groups.map(\.groupedLightID), ["g-home", "g-bedroom", "g-living", "g-down"])
        XCTAssertEqual(groups[0].lightIDs, ["l-desk", "l-sofa"])
        XCTAssertEqual(groups[1].lightIDs, ["l-desk"])
        XCTAssertEqual(groups[2].lightIDs, ["l-sofa"], "the plug in the living room is left out")
        XCTAssertEqual(groups[3].lightIDs, ["l-desk", "l-sofa"])
    }

    func testNoShowLightsMeansNoGroups() throws {
        let plugOnly = """
        {"errors":[],"data":[{"id":"l-plug","owner":{"rid":"dev-3","rtype":"device"},"metadata":{"name":"Plug"},"on":{"on":true}}]}
        """
        let lights = try HueParser.lights(Data(plugOnly.utf8))
        let groups = HueParser.groups(
            rooms: try HueParser.resources(Data(roomsJSON.utf8)),
            zones: [],
            home: [],
            lights: lights
        )
        XCTAssertTrue(groups.isEmpty)
    }

    func testPairingAnswers() throws {
        let waiting = Data(#"[{"error":{"type":101,"address":"","description":"link button not pressed"}}]"#.utf8)
        XCTAssertThrowsError(try HueParser.pairing(waiting)) {
            XCTAssertEqual($0 as? HueError, .linkButtonNotPressed)
        }

        let success = Data(#"[{"success":{"username":"abc123","clientkey":"ignored"}}]"#.utf8)
        XCTAssertEqual(try HueParser.pairing(success), "abc123")

        let refused = Data(#"[{"error":{"type":7,"address":"/","description":"invalid value"}}]"#.utf8)
        XCTAssertThrowsError(try HueParser.pairing(refused)) {
            XCTAssertEqual($0 as? HueError, .bridge("invalid value"))
        }

        XCTAssertThrowsError(try HueParser.pairing(Data("not json".utf8))) {
            XCTAssertEqual($0 as? HueError, .malformed)
        }
    }

    func testConfigAndCloudDiscoveryLowercaseTheBridgeID() throws {
        let config = Data(#"{"name":"Hue Bridge","swversion":"1978827000","apiversion":"1.78.0","bridgeid":"ECB5FAFFFE1A2B3C","modelid":"BSB002"}"#.utf8)
        XCTAssertEqual(
            try HueParser.config(config),
            BridgeConfig(id: "ecb5fafffe1a2b3c", name: "Hue Bridge", modelID: "BSB002", apiVersion: "1.78.0")
        )

        let cloud = Data(#"[{"id":"ECB5FAFFFE1A2B3C","internalipaddress":"192.168.1.2","port":443}]"#.utf8)
        XCTAssertEqual(
            HueParser.cloudDiscovery(cloud),
            [DiscoveredBridge(id: "ecb5fafffe1a2b3c", host: "192.168.1.2", name: "Hue Bridge", modelID: nil)]
        )
        XCTAssertTrue(HueParser.cloudDiscovery(Data("[]".utf8)).isEmpty)
    }

    func testTypedAddressesAreCleanedUp() {
        XCTAssertEqual(HueDiscovery.normalizedHost("  https://192.168.1.20/api "), "192.168.1.20")
        XCTAssertEqual(HueDiscovery.normalizedHost("ECB5FA1A2B3C.local"), "ecb5fa1a2b3c.local")
        XCTAssertNil(HueDiscovery.normalizedHost("Hue Bridge"))
        XCTAssertNil(HueDiscovery.normalizedHost("   "))
    }

    func testBonjourHostnameComesFromTheBridgeID() {
        XCTAssertEqual(HueDiscovery.localHostname(forBridgeID: "ECB5FAFFFE1A2B3C"), "ecb5fa1a2b3c.local")
        XCTAssertNil(HueDiscovery.localHostname(forBridgeID: "abc"))
        XCTAssertNil(HueDiscovery.localHostname(forBridgeID: "ecb5fa00001a2b3c"))
    }

    // MARK: - API calls

    private final class FakeHTTP: HueHTTP, @unchecked Sendable {
        struct Call {
            var method: String
            var path: String
            var headers: [String: String]
            var body: Data?
        }

        var calls: [Call] = []
        var answers: [String: (status: Int, data: Data)] = [:]

        func send(
            method: String,
            path: String,
            headers: [String: String],
            body: Data?,
            timeout: TimeInterval
        ) async throws -> (status: Int, data: Data) {
            calls.append(Call(method: method, path: path, headers: headers, body: body))
            return answers[path] ?? (status: 404, data: Data())
        }
    }

    func testCommandsGoToTheRightResourceWithTheKey() async throws {
        let http = FakeHTTP()
        http.answers["/clip/v2/resource/grouped_light/g1"] = (200, Data())
        let api = HueAPI(http: http, appKey: "key-1")

        try await api.send(HueCommand(resource: .groupedLight, id: "g1", update: LightUpdate(on: true, brightness: 40, durationMs: 250)))

        XCTAssertEqual(http.calls.count, 1)
        XCTAssertEqual(http.calls[0].method, "PUT")
        XCTAssertEqual(http.calls[0].path, "/clip/v2/resource/grouped_light/g1")
        XCTAssertEqual(http.calls[0].headers, ["hue-application-key": "key-1"])
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: try XCTUnwrap(http.calls[0].body)) as? [String: [String: Any]])
        XCTAssertEqual(Set(body.keys), ["on", "dimming", "dynamics"])
    }

    func testBridgeStatusCodesBecomeErrors() async {
        let command = HueCommand(resource: .light, id: "l1", update: LightUpdate(on: true))
        let cases: [(Int, HueError)] = [(403, .unauthorized), (429, .rateLimited), (503, .rateLimited), (500, .badResponse(500))]
        for (status, expected) in cases {
            let http = FakeHTTP()
            http.answers["/clip/v2/resource/light/l1"] = (status, Data())
            do {
                try await HueAPI(http: http, appKey: "key-1").send(command)
                XCTFail("status \(status) should throw")
            } catch {
                XCTAssertEqual(error as? HueError, expected)
            }
        }
    }

    func testNothingIsSentWithoutAKey() async {
        let http = FakeHTTP()
        do {
            _ = try await HueAPI(http: http, appKey: nil).lights()
            XCTFail("a call without a key should throw")
        } catch {
            XCTAssertEqual(error as? HueError, .unauthorized)
        }
        XCTAssertTrue(http.calls.isEmpty)
    }

    func testGroupsAreLoadedFromRoomsZonesAndHome() async throws {
        let http = FakeHTTP()
        http.answers["/clip/v2/resource/light"] = (200, Data(lightsJSON.utf8))
        http.answers["/clip/v2/resource/room"] = (200, Data(roomsJSON.utf8))
        http.answers["/clip/v2/resource/zone"] = (200, Data(zonesJSON.utf8))
        // No bridge_home answer: the fake returns 404 and the app carries on without a home group id.
        let api = HueAPI(http: http, appKey: "key-1")

        let lights = try await api.lights()
        let groups = try await api.groups(for: lights)

        XCTAssertEqual(groups.map(\.name), ["All lights", "Bedroom", "Living room", "Downstairs"])
        XCTAssertNil(groups[0].groupedLightID)
        XCTAssertEqual(http.calls.map(\.path), [
            "/clip/v2/resource/light", "/clip/v2/resource/room", "/clip/v2/resource/zone", "/clip/v2/resource/bridge_home",
        ])
    }

    func testPairingPostsTheDeviceType() async throws {
        let http = FakeHTTP()
        http.answers["/api"] = (200, Data(#"[{"success":{"username":"new-key"}}]"#.utf8))

        let key = try await HueAPI(http: http, appKey: nil).createAppKey()

        XCTAssertEqual(key, "new-key")
        XCTAssertEqual(http.calls[0].method, "POST")
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: try XCTUnwrap(http.calls[0].body)) as? [String: String])
        #if os(Linux)
        XCTAssertEqual(body, ["devicetype": "light_of_dot#linux"])
        #else
        XCTAssertEqual(body, ["devicetype": "light_of_dot#ios"])
        #endif
    }
}
