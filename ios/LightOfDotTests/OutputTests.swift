import XCTest
@testable import LightOfDot

@MainActor
final class OutputTests: XCTestCase {
    private let red = RGB(hex: 0xFF0000)
    private var commands: [HueCommand] = []

    override func setUp() async throws {
        commands = []
    }

    func testOnlyWhatChangedIsSent() {
        let output = makeOutput([colorLight("l1")])

        output.apply(frame([0: DotCommand(red, 0.5, transitionMs: 300)]))
        XCTAssertEqual(commands.map(\.update), [LightUpdate(on: true, brightness: 50, xy: red.xy, durationMs: 300)])

        output.apply(frame([0: DotCommand(red, 0.5, transitionMs: 300)]))
        XCTAssertEqual(commands.count, 1, "an unchanged state costs nothing")

        output.apply(frame([0: DotCommand(red, 0.8, transitionMs: 100)]))
        XCTAssertEqual(commands.last?.update, LightUpdate(brightness: 80, durationMs: 100))
    }

    func testOffIsSentOnceAndComingBackOnSendsTheFullState() {
        let output = makeOutput([colorLight("l1")])
        output.apply(frame([0: DotCommand(red, 0.8, transitionMs: 100)]))

        output.apply(frame([0: DotCommand(red, 0, transitionMs: 200)]))
        output.apply(frame([0: DotCommand(red, 0, transitionMs: 200)]))
        XCTAssertEqual(commands.count, 2)
        XCTAssertEqual(commands[1].update, LightUpdate(on: false, durationMs: 200))

        output.apply(frame([0: DotCommand(red, 0.8, transitionMs: 50)]))
        XCTAssertEqual(commands.last?.update, LightUpdate(on: true, brightness: 80, xy: red.xy, durationMs: 50))
    }

    func testVeryDimStatesUseTheLowestBrightnessInsteadOfOff() {
        XCTAssertEqual(HueShowOutput.percent(0.004), 1)
        XCTAssertEqual(HueShowOutput.percent(0.336), 33.6)
        XCTAssertEqual(HueShowOutput.percent(4), 100)
    }

    func testLightsWithoutColourGetColourTemperatureOrBrightnessOnly() {
        var warmWhite = colorLight("ct")
        warmWhite.supportsColor = false
        var dimmable = colorLight("dim")
        dimmable.supportsColor = false
        dimmable.supportsColorTemperature = false
        let output = makeOutput([warmWhite, dimmable])

        output.apply(frame([0: DotCommand(red, 1, transitionMs: 0), 1: DotCommand(red, 1, transitionMs: 0)]))
        XCTAssertEqual(commands.map(\.id), ["ct", "dim"])
        XCTAssertEqual(commands[0].update, LightUpdate(on: true, brightness: 100, mirek: 500, durationMs: 0))
        XCTAssertEqual(commands[1].update, LightUpdate(on: true, brightness: 100, durationMs: 0))
    }

    func testAFrameForAllLightsIsOneGroupCommand() {
        let output = makeOutput([colorLight("l1"), colorLight("l2")], group: "g1")

        output.apply(RenderedFrame(all: DotCommand(red, 0.4, transitionMs: 900), holdMs: 1_000))
        XCTAssertEqual(commands, [
            HueCommand(resource: .groupedLight, id: "g1", update: LightUpdate(on: true, brightness: 40, xy: red.xy, durationMs: 900)),
        ])

        output.apply(frame([1: DotCommand(red, 0.4, transitionMs: 100)]))
        XCTAssertEqual(commands.count, 1, "the group command already put this light in that state")

        output.apply(RenderedFrame(all: DotCommand(red, 0.8, transitionMs: 100), holdMs: 1_000))
        XCTAssertEqual(commands.last?.update, LightUpdate(brightness: 80, xy: red.xy, durationMs: 100), "the lights are known to be on")
    }

    func testWithoutAGroupOrWithASingleLightEachLightIsAddressed() {
        let noGroup = makeOutput([colorLight("l1"), colorLight("l2")])
        noGroup.apply(RenderedFrame(all: DotCommand(red, 0.4, transitionMs: 900), holdMs: 1_000))
        XCTAssertEqual(commands.map(\.key), ["light/l1", "light/l2"])

        commands = []
        let single = makeOutput([colorLight("l1")], group: "g1")
        single.apply(RenderedFrame(all: DotCommand(red, 0.4, transitionMs: 900), holdMs: 1_000))
        XCTAssertEqual(commands.map(\.key), ["light/l1"])
    }

    func testAFailedCommandMakesTheNextOneComplete() {
        let output = makeOutput([colorLight("l1")])
        output.apply(frame([0: DotCommand(red, 0.5, transitionMs: 300)]))
        output.forget(commands[0])

        output.apply(frame([0: DotCommand(red, 0.5, transitionMs: 300)]))
        XCTAssertEqual(commands.count, 2)
        XCTAssertEqual(commands[1].update, commands[0].update)
    }

    func testDotsWithoutALightAreIgnored() {
        let output = makeOutput([colorLight("l1")])
        output.apply(frame([3: DotCommand(red, 0.5, transitionMs: 300)]))
        XCTAssertTrue(commands.isEmpty)
    }

    func testRestoreCommandsPutBackWhatTheSnapshotRecorded() {
        var colour = colorLight("colour")
        colour.isOn = true
        colour.brightness = 62
        colour.xy = XYPoint(x: 0.45, y: 0.41)
        var white = colorLight("white")
        white.isOn = true
        white.brightness = 0.2
        white.mirek = 366
        white.xy = XYPoint(x: 0.3, y: 0.3)
        var off = colorLight("off")
        off.isOn = false

        let restored = AppModel.restoreCommands(for: [colour, white, off])
        XCTAssertEqual(restored.map(\.update), [
            LightUpdate(on: true, brightness: 62, xy: XYPoint(x: 0.45, y: 0.41), durationMs: 400),
            LightUpdate(on: true, brightness: 1, mirek: 366, durationMs: 400),
            LightUpdate(on: false),
        ])
        XCTAssertEqual(restored.map(\.key), ["light/colour", "light/white", "light/off"])
    }

    // MARK: - Helpers

    private func makeOutput(_ lights: [HueLight], group: String? = nil) -> HueShowOutput {
        HueShowOutput(lights: lights, groupedLightID: group, submit: { [unowned self] in self.commands.append($0) })
    }

    private func frame(_ dots: [Int: DotCommand]) -> RenderedFrame {
        RenderedFrame(dots: dots, holdMs: 300)
    }

    private func colorLight(_ id: String) -> HueLight {
        HueLight(id: id, name: id, deviceID: "device-\(id)", supportsDimming: true, supportsColor: true, supportsColorTemperature: true)
    }
}
