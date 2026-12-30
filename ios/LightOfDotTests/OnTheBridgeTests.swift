import XCTest
@testable import LightOfDot

/// A show goes on without the app (spec/on-the-bridge.md): what the bridge is given for a show, what the
/// app decides when it is back, and what it writes into its scene. The cases of
/// `spec/on-the-bridge-vectors.json` and the values of `spec/bridge-shows.json` are the same ones every
/// app is held to; `tools/on_the_bridge.py` wrote them.
final class OnTheBridgeTests: XCTestCase {
    private func json(_ name: String) throws -> [String: Any] {
        #if os(Linux)
        let url = SpecFile.url(name + ".json")
        #else
        let url = try XCTUnwrap(
            Bundle(for: Self.self).url(forResource: name, withExtension: "json"),
            "spec/\(name).json is not in the test bundle"
        )
        #endif
        return try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
    }

    private func number(_ value: Any?) -> Double? {
        (value as? NSNumber)?.doubleValue
    }

    private func assertSame(_ show: BridgeShow, colours: [[Double]], speed: Double, _ name: String) {
        XCTAssertEqual(show.speed, speed, accuracy: 0.001, "\(name): speed")
        XCTAssertEqual(show.colours.count, colours.count, "\(name): how many colours")
        for (found, expected) in zip(show.colours, colours) where expected.count == 3 {
            XCTAssertEqual(found.hue, expected[0], accuracy: 0.001, "\(name): hue")
            XCTAssertEqual(found.saturation, expected[1], accuracy: 0.001, "\(name): saturation")
            XCTAssertEqual(found.brightness, expected[2], accuracy: 0.001, "\(name): brightness")
        }
    }

    // MARK: - What the bridge is given (section 3)

    func testAShowMadeInTheEditorGivesTheBridgeWhatEveryAppGivesIt() throws {
        let shows = try XCTUnwrap(try json("on-the-bridge-vectors")["shows"] as? [[String: Any]])
        XCTAssertGreaterThanOrEqual(shows.count, 10)
        for entry in shows {
            let name = try XCTUnwrap(entry["name"] as? String)
            let steps = try XCTUnwrap(entry["steps"] as? [[String: Any]]).map { step in
                TimelineStep(
                    durationMs: try XCTUnwrap(number(step["durationMs"])),
                    fadeMs: try XCTUnwrap(number(step["fadeMs"])),
                    colors: try XCTUnwrap(step["colors"] as? [[String: Any]]).map { colour in
                        StepColor(
                            hue: try XCTUnwrap(number(colour["h"])),
                            saturation: try XCTUnwrap(number(colour["s"])),
                            brightness: try XCTUnwrap(number(colour["b"]))
                        )
                    }
                )
            }
            let expect = try XCTUnwrap(entry["expect"] as? [String: Any])
            let colours = try XCTUnwrap(expect["colours"] as? [[NSNumber]]).map { $0.map(\.doubleValue) }
            let show = BridgeShow(steps: steps, speedSetting: number(entry["speedSetting"]) ?? 1)
            assertSame(show, colours: colours, speed: try XCTUnwrap(number(expect["speed"])), name)
        }
    }

    func testTheBuiltInShowsCarryTheValuesOfTheSharedFile() throws {
        let shows = try XCTUnwrap(try json("bridge-shows")["shows"] as? [String: [String: Any]])
        XCTAssertEqual(Set(shows.keys), Set(ShowCatalog.onTheBridge.keys), "the same shows in the file and in the app")
        for (id, entry) in shows {
            let show = try XCTUnwrap(ShowCatalog.onTheBridge[id], id)
            let colours = try XCTUnwrap(entry["colours"] as? [[NSNumber]]).map { $0.map(\.doubleValue) }
            assertSame(show, colours: colours, speed: try XCTUnwrap(number(entry["speed"])), id)
        }
    }

    func testEveryBuiltInShowButTheOneThatListensHasBridgeValues() {
        let carried = ShowCatalog.all.filter { $0.pattern != .sound }.map(\.id)
        XCTAssertEqual(Set(carried), Set(ShowCatalog.onTheBridge.keys))
        XCTAssertEqual(carried.count, 16)
        for (id, show) in ShowCatalog.onTheBridge {
            XCTAssertTrue((1...BridgeShow.mostColours).contains(show.colours.count), id)
            XCTAssertTrue(BridgeShow.speedRange.contains(show.speed), id)
        }
        XCTAssertNil(ShowCatalog.onTheBridge["sound"], "nothing but the app can play the show that listens")
    }

    func testEveryPaceIsASpeedAtWhichTheLightsVisiblyMove() throws {
        let paces = try XCTUnwrap(try json("on-the-bridge-vectors")["paces"] as? [[String: Any]])
        XCTAssertGreaterThanOrEqual(paces.count, 9)
        for entry in paces {
            let name = try XCTUnwrap(entry["name"] as? String)
            let expect = try XCTUnwrap(entry["expect"] as? [String: Any])
            let show = BridgeShow(colours: [], speed: try XCTUnwrap(number(entry["pace"])))
            XCTAssertEqual(show.sceneSpeed, try XCTUnwrap(number(expect["speed"])), accuracy: 0.001, name)
        }
        for (id, show) in ShowCatalog.onTheBridge {
            XCTAssertTrue((0.65...1).contains(show.sceneSpeed), id)
        }
    }

    func testTheShowsOwnSettingsCount() {
        let show = BridgeShow(colours: [
            BridgeColour(hue: 10, saturation: 1, brightness: 0.8),
            BridgeColour(hue: 200, saturation: 0.5, brightness: 0.4),
        ], speed: 0.6)
        let tuned = show.tuned(speed: 1.5, brightness: 0.5)
        XCTAssertEqual(tuned.speed, 0.9, accuracy: 0.001, "the speed setting multiplies the speed")
        XCTAssertEqual(tuned.colours.map(\.brightness), [0.4, 0.2], "the brightness setting multiplies every brightness")
        XCTAssertEqual(tuned.colours.map(\.hue), [10, 200])
        XCTAssertEqual(show.tuned(speed: 2, brightness: 1).speed, 1, "never above 1")
        XCTAssertEqual(show.tuned(speed: 0.01, brightness: 1).speed, 0.05, "never below 0.05")
        XCTAssertEqual(show.meanBrightness, 0.6, accuracy: 1e-9)
    }

    // MARK: - Taking over (section 5)

    func testEveryCaseOfTakingOverIsDecidedAsEveryAppDecidesIt() throws {
        let cases = try XCTUnwrap(try json("on-the-bridge-vectors")["cases"] as? [[String: Any]])
        XCTAssertGreaterThanOrEqual(cases.count, 16)
        var results = Set<String>()
        for entry in cases {
            let name = try XCTUnwrap(entry["name"] as? String)
            let scene = (entry["scene"] as? [String: Any]).map {
                TakeOver.Scene(appdata: $0["appdata"] as? String ?? "", active: $0["active"] as? String ?? "")
            }
            let lights = try XCTUnwrap(entry["lights"] as? [[String: Any]]).map {
                TakeOver.Light(
                    isOn: try XCTUnwrap($0["on"] as? Bool), drifts: try XCTUnwrap($0["drifts"] as? Bool),
                    canDrift: try XCTUnwrap($0["can"] as? Bool)
                )
            }
            let decision = TakeOver.decide(
                mark: try XCTUnwrap(entry["mark"] as? String), scene: scene,
                otherDrifts: try XCTUnwrap(entry["other"] as? Bool), lights: lights
            )
            let expect = try XCTUnwrap(entry["expect"] as? [String: Any])
            let result = try XCTUnwrap(expect["result"] as? String)
            results.insert(result)
            switch result {
            case "playing":
                XCTAssertEqual(decision, .playing, name)
            case "over":
                XCTAssertEqual(decision, .over(still: try XCTUnwrap(expect["still"] as? [Int])), name)
            default:
                XCTFail("\(name): the file expects \(result), which is neither playing nor over")
            }
        }
        XCTAssertEqual(results, ["playing", "over"])
    }

    // MARK: - The mark and the scene (section 2)

    func testAMarkIsElevenLettersAndDigitsAndNewEachTime() {
        let marks = (0..<200).map { _ in BridgeMark.new() }
        XCTAssertEqual(Set(marks).count, 200)
        for mark in marks {
            XCTAssertEqual(mark.count, 11)
            XCTAssertTrue(mark.allSatisfy { ("a"..."z").contains($0) || ("0"..."9").contains($0) }, mark)
            XCTAssertTrue(BridgeMark.isMark(mark))
        }
        XCTAssertFalse(BridgeMark.isMark("K3V9X0A7Q2M"))
        XCTAssertFalse(BridgeMark.isMark("short"))
    }

    private func light(_ id: String, colour: Bool = true) -> HueLight {
        HueLight(id: id, name: id, deviceID: "d-" + id, supportsDimming: true, supportsColor: colour, supportsColorTemperature: !colour)
    }

    func testAShowIsWrittenIntoItsSceneInOneRequest() throws {
        let show = BridgeShow(colours: [
            BridgeColour(hue: 0, saturation: 1, brightness: 0.8),
            BridgeColour(hue: 120, saturation: 1, brightness: 0.6),
            BridgeColour(hue: 240, saturation: 1, brightness: 0.4),
        ], speed: 0.45)
        let lights = [light("a"), light("b"), light("white", colour: false), light("c"), light("d")]
        let content = SceneContent.show(show, lights: lights, mark: "k3v9x0a7q2m")
        XCTAssertEqual(Set(content.keys), ["actions", "palette", "speed", "metadata"])
        XCTAssertEqual(content["speed"] as? Double, 0.756, "not the pace itself: at 0.45 lights seem to stand still")
        XCTAssertEqual(content["metadata"] as? [String: String], ["name": "Light of Huedot", "appdata": "lohd.k3v9x0a7q2m"])

        let actions = try XCTUnwrap(content["actions"] as? [[String: Any]])
        XCTAssertEqual(actions.compactMap { ($0["target"] as? [String: String])?["rid"] }, ["a", "b", "white", "c", "d"])
        XCTAssertEqual(actions.compactMap { ($0["target"] as? [String: String])?["rtype"] }, Array(repeating: "light", count: 5))
        let each = try actions.map { try XCTUnwrap($0["action"] as? [String: Any]) }
        for action in each {
            XCTAssertEqual(action["on"] as? [String: Bool], ["on": true], "every light the show drives is on")
            XCTAssertEqual((action["dimming"] as? [String: Double])?["brightness"], 60, "the mean brightness of the colours")
        }
        XCTAssertNil(each[2]["color"], "a light without colour gets the brightness alone")
        // Light k takes colour k, counted round the palette.
        let points = try [0, 1, 3, 4].map { try XCTUnwrap((each[$0]["color"] as? [String: Any])?["xy"] as? [String: Double]) }
        let palette = try XCTUnwrap(content["palette"] as? [String: Any])
        let colours = try XCTUnwrap(palette["color"] as? [[String: Any]])
        let palettePoints = try colours.map { try XCTUnwrap(($0["color"] as? [String: Any])?["xy"] as? [String: Double]) }
        XCTAssertEqual(points, [palettePoints[0], palettePoints[1], palettePoints[0], palettePoints[1]], "positions 0, 1, 3 and 4 of five lights, three colours")
        XCTAssertEqual(colours.compactMap { ($0["dimming"] as? [String: Double])?["brightness"] }, [80, 60, 40], "each colour with its own brightness")
        XCTAssertEqual(palette["dimming"] as? [[String: Double]], [["brightness": 60]], "one entry, the mean")
        XCTAssertEqual((palette["color_temperature"] as? [Any])?.count, 0)
        XCTAssertEqual((palette["effects"] as? [Any])?.count, 0)
        XCTAssertNoThrow(try JSONSerialization.data(withJSONObject: content))

        XCTAssertNil(SceneContent.show(show, lights: lights, mark: nil)["metadata"])
    }

    func testTheSceneIsMadeWithItsRoomAndNeverPlaysByItself() {
        let show = BridgeShow(colours: [BridgeColour(hue: 30, saturation: 1, brightness: 0.5)], speed: 1)
        let room = HueGroup(id: "kitchen", name: "Kitchen", kind: .room, lightIDs: ["a"], groupedLightID: nil)
        let zone = HueGroup(id: "corner", name: "Corner", kind: .zone, lightIDs: ["a"], groupedLightID: nil)
        let made = SceneContent.new(show, lights: [light("a")], mark: "k3v9x0a7q2m", in: room)
        XCTAssertEqual(made["group"] as? [String: String], ["rid": "kitchen", "rtype": "room"])
        XCTAssertEqual(made["auto_dynamic"] as? Bool, false)
        XCTAssertEqual((made["metadata"] as? [String: String])?["name"], "Light of Huedot")
        XCTAssertEqual(SceneContent.new(show, lights: [light("a")], mark: "k3v9x0a7q2m", in: zone)["group"] as? [String: String], ["rid": "corner", "rtype": "zone"])
    }

    func testHandingOverAndStandingAreRequestsOfTheirOwn() {
        XCTAssertEqual(
            SceneContent.handOver as NSDictionary, ["recall": ["action": "dynamic_palette", "duration": 2_000]] as NSDictionary,
            "nothing else may be in the request: a bridge refuses a recall together with a change"
        )
        XCTAssertEqual(SceneContent.stand as NSDictionary, ["recall": ["action": "static"]] as NSDictionary)
    }

    func testBrightnessIsWrittenInPercentAndNeverBelowTheLowestLevel() {
        XCTAssertEqual(SceneContent.percent(0.756), 75.6)
        XCTAssertEqual(SceneContent.percent(0), 1)
        XCTAssertEqual(SceneContent.percent(3), 100)
    }

    // MARK: - What the bridge says

    func testScenesAreReadWithTheirRoomTheirMarkAndWhetherTheyPlay() throws {
        let data = Data("""
        {"errors":[],"data":[
          {"id":"s1","group":{"rid":"kitchen","rtype":"room"},"metadata":{"name":"Light of Huedot","appdata":"lohd.k3v9x0a7q2m"},
           "status":{"active":"dynamic_palette"},
           "actions":[{"target":{"rid":"l4","rtype":"light"},"action":{}},{"target":{"rid":"l5","rtype":"light"},"action":{}}]},
          {"id":"s2","group":{"rid":"kitchen","rtype":"room"},"metadata":{"name":"Relax"},"status":{"active":"inactive"},"actions":[]},
          {"id":"s3","group":{"rid":"living","rtype":"room"},"metadata":{"name":"Mine","appdata":"other.app"}}
        ]}
        """.utf8)
        let scenes = try HueParser.scenes(data)
        XCTAssertEqual(scenes, [
            HueScene(id: "s1", groupID: "kitchen", appdata: "lohd.k3v9x0a7q2m", active: "dynamic_palette", lightIDs: ["l4", "l5"]),
            HueScene(id: "s2", groupID: "kitchen", appdata: "", active: "inactive", lightIDs: []),
            HueScene(id: "s3", groupID: "living", appdata: "other.app", active: "inactive", lightIDs: []),
        ])
        XCTAssertEqual(scenes.map(\.isOwn), [true, false, false], "a scene is the app's when its appdata begins with lohd.")
        XCTAssertEqual(scenes.map(\.mark), ["k3v9x0a7q2m", "", ""])
        XCTAssertEqual(scenes.map(\.drifts), [true, false, false])
        XCTAssertEqual(SceneKeeper.own(of: "kitchen", among: scenes)?.id, "s1")
        XCTAssertNil(SceneKeeper.own(of: "living", among: scenes))
    }

    func testOfSeveralScenesOfThePlaceTheOneWithTheLowestIdIsTheApps() {
        let scenes = ["s9", "s2", "s5"].map {
            HueScene(id: $0, groupID: "kitchen", appdata: "lohd.aaaaaaaaaaa", active: "inactive", lightIDs: [])
        }
        XCTAssertEqual(SceneKeeper.own(of: "kitchen", among: scenes)?.id, "s2")
    }

    func testALightSaysWhetherItDriftsAndWhetherItCan() throws {
        let data = Data("""
        {"errors":[],"data":[
          {"id":"a","owner":{"rid":"da","rtype":"device"},"metadata":{"name":"A"},"on":{"on":true},"dimming":{"brightness":50},
           "color":{"xy":{"x":0.4,"y":0.4}},"dynamics":{"status":"dynamic_palette","status_values":["none","dynamic_palette"]}},
          {"id":"b","owner":{"rid":"db","rtype":"device"},"metadata":{"name":"B"},"on":{"on":true},"dimming":{"brightness":50},
           "color":{"xy":{"x":0.4,"y":0.4}},"dynamics":{"status":"none","status_values":["none","dynamic_palette"]}},
          {"id":"c","owner":{"rid":"dc","rtype":"device"},"metadata":{"name":"C"},"on":{"on":true},"dimming":{"brightness":50},
           "dynamics":{"status":"none","status_values":["none"]}},
          {"id":"d","owner":{"rid":"dd","rtype":"device"},"metadata":{"name":"D"},"on":{"on":true},"dimming":{"brightness":50}}
        ]}
        """.utf8)
        let lights = try HueParser.lights(data)
        XCTAssertEqual(lights.map(\.drifts), [true, false, false, false])
        XCTAssertEqual(lights.map(\.canDrift), [true, true, false, false])
    }

    func testWhatAPostMadeAndWhatTheBridgeRefusedAreRead() {
        XCTAssertEqual(HueParser.madeResource(Data(#"{"errors":[],"data":[{"rid":"scene-1","rtype":"scene"}]}"#.utf8)), "scene-1")
        XCTAssertNil(HueParser.madeResource(Data(#"{"errors":[],"data":[]}"#.utf8)))
        XCTAssertNil(HueParser.refusal(Data(#"{"errors":[],"data":[{"rid":"scene-1","rtype":"scene"}]}"#.utf8)))
        XCTAssertNil(HueParser.refusal(Data()))
        XCTAssertEqual(HueParser.refusal(Data(#"{"errors":[{"description":"no such palette"}],"data":[]}"#.utf8)), "no such palette")
        XCTAssertTrue(HueError.bridge("no such palette").isAboutContent)
        XCTAssertTrue(HueError.badResponse(400).isAboutContent)
        XCTAssertFalse(HueError.badResponse(500).isAboutContent)
        XCTAssertFalse(HueError.rateLimited.isAboutContent)
    }

    // MARK: - What is remembered (section 4)

    func testAHandOverIsKeptInAFileOfItsOwnAndTakenAwayWhenThereIsNone() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("on-the-bridge-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = HandOverFile(url: folder.appendingPathComponent("OnTheBridge/handed-over.json"))
        XCTAssertNil(file.load())

        var was = light("l4")
        was.isOn = false
        was.brightness = 35
        was.xy = XYPoint(x: 0.31, y: 0.33)
        let record = HandOver(
            bridgeID: "test-bridge",
            place: HueGroup(id: "kitchen", name: "Kitchen", kind: .room, lightIDs: ["l4"], groupedLightID: "g-kitchen"),
            showID: "campfire", mark: "k3v9x0a7q2m", startedAt: Date(timeIntervalSince1970: 1_800_000_000), lights: [was]
        )
        let storage = Storage(defaults: UserDefaults(suiteName: "on-the-bridge-\(UUID().uuidString)")!, handOvers: file)
        XCTAssertEqual(storage.handOvers, [])
        storage.handOvers = [record]
        XCTAssertNotNil(file.load())
        XCTAssertEqual(
            Storage(defaults: UserDefaults(suiteName: "on-the-bridge-\(UUID().uuidString)")!, handOvers: file).handOvers, [record],
            "another run of the app finds the place, its show, the mark, the start and what the lights were"
        )
        storage.handOvers = []
        XCTAssertNil(file.load(), "nothing handed over leaves no file")
    }

    func testWithoutAFileTheHandOversAreKeptWithTheSettings() {
        let defaults = UserDefaults(suiteName: "on-the-bridge-\(UUID().uuidString)")!
        let record = HandOver(
            bridgeID: HandOver.demo,
            place: HueGroup(id: "demo-kitchen", name: "Demo kitchen", kind: .room, lightIDs: ["k1"], groupedLightID: nil),
            showID: "zen", mark: "aaaaaaaaaaa", startedAt: Date(timeIntervalSince1970: 1_800_000_000), lights: []
        )
        Storage(defaults: defaults).handOvers = [record]
        XCTAssertEqual(Storage(defaults: defaults).handOvers, [record])
    }

    func testTheSwitchIsOnUntilItIsSwitchedOff() {
        let defaults = UserDefaults(suiteName: "on-the-bridge-\(UUID().uuidString)")!
        XCTAssertTrue(Storage(defaults: defaults).carriesOn, "shows go on without the app unless the person says otherwise")
        Storage(defaults: defaults).carriesOn = false
        XCTAssertFalse(Storage(defaults: defaults).carriesOn)
        XCTAssertEqual(Storage(defaults: defaults).refusedBridges, [])
    }
}
