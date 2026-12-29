import XCTest
@testable import LightOfDot

/// What the app tells its home screen widgets, and what their buttons do (spec/widgets.md).
@MainActor
final class WidgetTests: XCTestCase {
    #if os(iOS)
    private var suite = ""
    private var file: URL!
    private var reloads = 0

    override func setUp() async throws {
        suite = "widgets-\(UUID().uuidString)"
        file = FileManager.default.temporaryDirectory.appendingPathComponent(suite + ".json")
        reloads = 0
    }

    override func tearDown() async throws {
        UserDefaults.standard.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: file)
    }

    private func model(on bridge: CarryOnTests.Bridge?) async -> AppModel {
        let model = AppModel(storage: Storage(defaults: UserDefaults(suiteName: suite)!), transport: { _ in bridge! })
        model.groupInterval = 0.03
        model.beginsOffScreen()
        if bridge != nil {
            await model.adopt(PairedBridge(id: "test-bridge", host: "bridge.invalid", name: "Test", fingerprint: ""))
        }
        return model
    }

    private func desk(_ model: AppModel) -> WidgetDesk {
        WidgetDesk(model, file: file, reload: { [weak self] in self?.reloads += 1 })
    }

    private var told: WidgetState { WidgetState.load(from: file) ?? WidgetState() }

    func testAButtonStartsAShowThatTheBridgeCarriesAndTheWidgetSaysSo() async throws {
        let bridge = CarryOnTests.Bridge()
        let model = await model(on: bridge)
        let desk = desk(model)
        desk.tell()
        XCTAssertEqual(told.places.map(\.name).sorted(), ["All lights", "Corner", "Kitchen", "Living room"].filter { name in model.groups.contains { $0.name == name } })
        XCTAssertEqual(told.currentPlaceID, model.selectedGroup?.id, "the place the app starts with, before one is chosen")
        XCTAssertNotNil(told.currentPlaceID)
        XCTAssertTrue(told.startsWithoutApp)
        XCTAssertNil(told.playing.latest)

        let kitchen = try XCTUnwrap(told.places.first { $0.name == "Kitchen" })
        await desk.start(showID: "ocean", placeID: kitchen.id)
        await model.bridgeSettled()
        XCTAssertEqual(bridge.recalls.count, 1)
        let playing = try XCTUnwrap(told.playing(in: kitchen.id))
        XCTAssertEqual(playing.showID, "ocean")
        XCTAssertTrue(playing.isOnBridge)
        XCTAssertEqual(told.playingLine, L10n.commonTwoParts(first: L10n.catalogOceanName, second: "Kitchen"))
        XCTAssertNil(told.note)

        _ = await model.stopAndSettle(placeID: kitchen.id)
        desk.tell()
        XCTAssertNil(told.playing(in: kitchen.id))
        XCTAssertEqual(told.playingLine, "No show is playing.")
    }

    func testAPressThatComesToNothingSaysWhyForAMinute() async throws {
        let bridge = CarryOnTests.Bridge()
        let model = await model(on: bridge)
        let desk = desk(model)
        await desk.start(showID: "ocean", placeID: "test-bridge/gone")
        XCTAssertEqual(model.sessions.count, 0, "it never falls back to another place")
        let note = try XCTUnwrap(told.note)
        XCTAssertEqual(note.text, L10n.intentErrorUnknownPlace)
        XCTAssertNotNil(told.note(at: note.at.addingTimeInterval(59)))
        XCTAssertNil(told.note(at: note.at.addingTimeInterval(60)))

        bridge.change { $0.refusesScenes = true }
        await desk.start(showID: "ocean", placeID: nil)
        XCTAssertEqual(model.sessions.count, 0, "nothing is left waiting for the app")
        XCTAssertEqual(told.note?.text, L10n.intentErrorUnreachable)
    }

    func testWithoutABridgeTheWidgetAsksForTheApp() async {
        let model = await model(on: nil)
        await model.bootstrap()
        let desk = desk(model)
        desk.tell()
        XCTAssertFalse(told.isConnected)
        await desk.start(showID: "ocean", placeID: nil)
        XCTAssertEqual(told.note?.text, L10n.widgetConnectFirst)
    }

    func testInDemoModeAndWithTheSwitchOffTheButtonOpensTheApp() async {
        let demo = await model(on: nil)
        demo.enterDemo()
        desk(demo).tell()
        XCTAssertTrue(told.isConnected)
        XCTAssertFalse(told.startsWithoutApp)

        let paired = await model(on: CarryOnTests.Bridge())
        paired.setCarriesOn(false)
        desk(paired).tell()
        XCTAssertFalse(told.startsWithoutApp)
    }

    func testTheWidgetsAreToldOfChangesOnlyAndFollowTheModel() async throws {
        let model = await model(on: nil)
        model.enterDemo()
        model.setForeground(true)
        let desk = desk(model)
        desk.follow()
        XCTAssertEqual(reloads, 1)
        desk.tell()
        XCTAssertEqual(reloads, 1, "nothing is new")

        await model.start(ShowCatalog.show(id: "aurora")!)
        for _ in 0..<100 where told.playing.latest == nil { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertEqual(told.playing.latest?.showID, "aurora")
        _ = model.save(CustomShow(id: CustomShow.idPrefix + "mine", name: "Mine", steps: CustomShow.starterSteps))
        for _ in 0..<100 where told.ownShows.isEmpty { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertEqual(told.ownShows.map(\.name), ["Mine"])
        XCTAssertFalse(told.ownShows[0].colors.isEmpty)
        model.stopAll()
    }

    func testWhatIsWrittenHoldsNoKeyAndNoAddress() async throws {
        let model = await model(on: CarryOnTests.Bridge())
        desk(model).tell()
        let text = try String(contentsOf: file, encoding: .utf8)
        XCTAssertFalse(text.contains("bridge.invalid"))
        XCTAssertFalse(text.lowercased().contains("key"))
    }

    func testTheLinksOfAWidgetAreReadByTheApp() {
        let link = ShowLinkOut.show("ocean", placeID: "a/b c")
        XCTAssertEqual(DeepLink.showID(from: link), "ocean")
        XCTAssertEqual(DeepLink.placeID(from: link), "a/b c")
        XCTAssertNil(DeepLink.placeID(from: ShowLinkOut.show("ocean", placeID: nil)))
    }
    #endif

    // MARK: - The show's picture

    func testEveryShowHasAStillPictureForThePlayerAndTheWidgets() throws {
        for show in ShowCatalog.all {
            let picture = try XCTUnwrap(ShowPicture.draw(showID: show.id, palette: show.palette, width: 60, height: 60), show.id)
            XCTAssertEqual(picture.width, 60)
            let data = try XCTUnwrap(picture.dataProvider?.data as Data?)
            var seen = Set<UInt32>()
            data.withUnsafeBytes { bytes in
                for offset in stride(from: 0, to: bytes.count - 3, by: 4) { seen.insert(bytes.loadUnaligned(fromByteOffset: offset, as: UInt32.self)) }
            }
            XCTAssertGreaterThan(seen.count, 60, "\(show.id) is more than its backdrop")
        }
    }
}
