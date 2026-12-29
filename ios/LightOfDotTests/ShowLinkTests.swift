import XCTest
@testable import LightOfDot

/// Show links are read the same way by every Light of Huedot app. What "the same way" means is in
/// spec/show-link-vectors.json, which each app's tests read; these are the Apple apps' turn.
final class ShowLinkTests: XCTestCase {
    private struct Vectors: Decodable {
        struct Limits: Decodable {
            let tokenCharacters: Int
            let jsonBytes: Int
            let steps: Int
            let colours: Int
            let nameCharacters: Int
            let minMs: Double
            let maxMs: Double
        }

        struct Colour: Decodable {
            let h: Double
            let s: Double
            let b: Double
        }

        struct Step: Decodable {
            let durationMs: Double
            let fadeMs: Double
            let colors: [Colour]
        }

        struct Show: Decodable {
            let name: String
            let steps: [Step]
        }

        struct Good: Decodable {
            let what: String
            let token: String
            let web: String?
            let app: String?
            let show: Show
        }

        struct Refused: Decodable {
            let what: String
            let text: String
        }

        struct Found: Decodable {
            let what: String
            let text: String
            let token: String
        }

        let webPrefix: String
        let appPrefix: String
        let limits: Limits
        let decode: [Good]
        let clean: [Good]
        let refuse: [Refused]
        let find: [Found]
    }

    private func vectors() throws -> Vectors {
        #if os(Linux)
        // The Linux tests have no bundle: they read the file where it is in the repository.
        let url = SpecFile.url("show-link-vectors.json")
        #else
        let url = try XCTUnwrap(
            Bundle(for: Self.self).url(forResource: "show-link-vectors", withExtension: "json"),
            "spec/show-link-vectors.json is not in the test bundle"
        )
        #endif
        return try JSONDecoder().decode(Vectors.self, from: Data(contentsOf: url))
    }

    /// The vectors say to compare numbers with this much room.
    private let tolerance = 0.0005

    private func assertSame(_ found: CustomShow?, _ expected: Vectors.Show, _ what: String, file: StaticString = #filePath, line: UInt = #line) {
        guard let found else {
            XCTFail("\(what): no show was read", file: file, line: line)
            return
        }
        XCTAssertEqual(found.name, expected.name, what, file: file, line: line)
        XCTAssertEqual(found.steps.count, expected.steps.count, "\(what): steps", file: file, line: line)
        for (step, wanted) in zip(found.steps, expected.steps) {
            XCTAssertEqual(step.durationMs, wanted.durationMs, accuracy: tolerance, what, file: file, line: line)
            XCTAssertEqual(step.fadeMs, wanted.fadeMs, accuracy: tolerance, what, file: file, line: line)
            XCTAssertEqual(step.colors.count, wanted.colors.count, "\(what): colours", file: file, line: line)
            for (colour, wantedColour) in zip(step.colors, wanted.colors) {
                XCTAssertEqual(colour.hue, wantedColour.h, accuracy: tolerance, what, file: file, line: line)
                XCTAssertEqual(colour.saturation, wantedColour.s, accuracy: tolerance, what, file: file, line: line)
                XCTAssertEqual(colour.brightness, wantedColour.b, accuracy: tolerance, what, file: file, line: line)
            }
        }
    }

    private func show(_ vector: Vectors.Show, id: String = "custom-test") -> CustomShow {
        CustomShow(id: id, name: vector.name, steps: vector.steps.map { step in
            TimelineStep(
                durationMs: step.durationMs,
                fadeMs: step.fadeMs,
                colors: step.colors.map { StepColor(hue: $0.h, saturation: $0.s, brightness: $0.b) }
            )
        })
    }

    // MARK: - The four lists of the vectors

    func testTheLimitsAreTheOnesTheVectorsName() throws {
        let vectors = try vectors()
        XCTAssertEqual(ShowLink.webPrefix, vectors.webPrefix)
        XCTAssertEqual(ShowLink.appPrefix, vectors.appPrefix)
        XCTAssertEqual(ShowLink.maxTokenCharacters, vectors.limits.tokenCharacters)
        XCTAssertEqual(ShowLink.maxJSONBytes, vectors.limits.jsonBytes)
        XCTAssertEqual(CustomShow.maxSteps, vectors.limits.steps)
        XCTAssertEqual(TimelineStep.maxColors, vectors.limits.colours)
        XCTAssertEqual(CustomShow.maxNameLength, vectors.limits.nameCharacters)
        XCTAssertEqual(TimelineStep.durationRange.lowerBound, vectors.limits.minMs)
        XCTAssertEqual(TimelineStep.durationRange.upperBound, vectors.limits.maxMs)
    }

    func testGoodTokensAreReadAsATokenAWebLinkAndAnAppLink() throws {
        let vectors = try vectors()
        XCTAssertEqual(vectors.decode.count, 4)
        for vector in vectors.decode {
            assertSame(ShowLink.show(from: vector.token), vector.show, vector.what)
            assertSame(ShowLink.show(from: try XCTUnwrap(vector.web)), vector.show, "\(vector.what), web link")
            assertSame(ShowLink.show(from: try XCTUnwrap(vector.app)), vector.show, "\(vector.what), app link")
        }
    }

    func testUntidyTokensAreCleanedUp() throws {
        let vectors = try vectors()
        XCTAssertEqual(vectors.clean.count, 6)
        for vector in vectors.clean {
            assertSame(ShowLink.show(from: vector.token), vector.show, vector.what)
        }
    }

    func testWhatIsNotAShowIsRefused() throws {
        let vectors = try vectors()
        XCTAssertEqual(vectors.refuse.count, 11)
        for vector in vectors.refuse {
            XCTAssertNil(ShowLink.show(from: vector.text), vector.what)
        }
    }

    func testTheTokenIsFoundInsideOtherText() throws {
        let vectors = try vectors()
        XCTAssertEqual(vectors.find.count, 3)
        for vector in vectors.find {
            XCTAssertEqual(ShowLink.token(in: vector.text), vector.token, vector.what)
        }
    }

    // MARK: - Beyond the vectors

    func testATokenLongerThanTheLimitIsRefused() throws {
        // Characters after the end of the packed data are ignored, so a good token can be made as long as wanted.
        let token = try vectors().decode[1].token
        let fits = token + String(repeating: "A", count: ShowLink.maxTokenCharacters - token.count)
        XCTAssertEqual(fits.count, ShowLink.maxTokenCharacters)
        XCTAssertNotNil(ShowLink.show(from: fits))
        XCTAssertNil(ShowLink.show(from: fits + "AAA"))
    }

    func testPaddingAfterATokenInALinkIsLeftOut() throws {
        let vector = try vectors().decode[0]
        let padding = String(repeating: "=", count: (4 - (vector.token.count - 1) % 4) % 4)
        assertSame(ShowLink.show(from: ShowLink.appPrefix + vector.token + padding), vector.show, "an app link with padding")
        assertSame(ShowLink.show(from: ShowLink.webPrefix + vector.token + padding + " "), vector.show, "a web link with padding")
    }

    /// A token around any text, for what an app of ours would never write.
    private func token(json: String) throws -> String {
        #if canImport(Compression)
        let packed = try (Data(json.utf8) as NSData).compressed(using: .zlib) as Data
        #else
        let packed = try XCTUnwrap(Deflate.pack(Data(json.utf8)))
        #endif
        return "1" + packed.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    func testWhatIsNotANumberIsNotTakenForOne() throws {
        // true is not a length, and a step with it is skipped; the step after it is kept.
        let read = try XCTUnwrap(ShowLink.show(from: token(json: #"{"n":"Odd","s":[[true,0,[[0.1,1,1]]],[1000,false,[[0.2,1,1]]],[1000,0,[[true,1,1],[0.3,1,1]]]]}"#)))
        XCTAssertEqual(read.steps.count, 1)
        XCTAssertEqual(read.steps[0].colors.count, 1)
        XCTAssertEqual(read.steps[0].colors[0].hue, 0.3, accuracy: tolerance)
        // A name that is not text counts as no name.
        XCTAssertEqual(try XCTUnwrap(ShowLink.show(from: token(json: #"{"n":7,"s":[[1000,0,[[0.3,1,1]]]]}"#))).name, "")
        // Steps that are not a list at all.
        XCTAssertNil(ShowLink.show(from: try token(json: #"{"n":"No","s":{"0":[1000,0,[[0.3,1,1]]]}}"#)))
    }

    func testAShowSurvivesTheTripThroughALink() throws {
        for vector in try vectors().decode {
            let original = show(vector.show)
            let token = try XCTUnwrap(ShowLink.token(for: original), vector.what)
            XCTAssertTrue(token.hasPrefix("1"))
            XCTAssertNil(token.rangeOfCharacter(from: CharacterSet(charactersIn: "+/=")), "base64url, no padding")
            XCTAssertLessThanOrEqual(token.count, ShowLink.maxTokenCharacters, vector.what)
            assertSame(ShowLink.show(from: token), vector.show, "\(vector.what), there and back")
        }
    }

    func testTheTextInsideATokenIsTheOneTheSpecShows() throws {
        let evening = show(try vectors().decode[0].show)
        XCTAssertEqual(
            ShowLink.json(for: evening),
            #"{"n":"Evening glow","s":[[4000,2000,[[0.083,0.75,0.9],[0.95,0.6,0.9],[0.75,0.7,0.9]]],[4000,2000,[[0.95,0.6,0.85]]],[4000,2000,[[0.75,0.7,0.8]]]]}"#
        )
        // Whole milliseconds, at most three decimals, no zeros at the end, quotes in a name kept apart.
        let odd = CustomShow(id: "custom-x", name: #"A "b" /c"#, steps: [
            TimelineStep(durationMs: 1_234.6, fadeMs: 0.4, colors: [StepColor(hue: 1.0 / 3.0, saturation: 1, brightness: 0)]),
        ])
        XCTAssertEqual(ShowLink.json(for: odd), #"{"n":"A \"b\" /c","s":[[1235,0,[[0.333,1,0]]]]}"#)
    }

    func testSharingHandsOutOneLineAndTheWebLink() throws {
        let evening = show(try vectors().decode[0].show)
        let text = try XCTUnwrap(ShowLink.shareText(for: evening))
        let lines = text.components(separatedBy: "\n")
        XCTAssertEqual(lines.count, 2)
        XCTAssertEqual(lines[0], "“Evening glow”, a light show for Light of Huedot")
        XCTAssertTrue(lines[1].hasPrefix("https://xfreebird.github.io/light-of-huedot/show/#1"))
        // What goes out can be pasted back in as it is.
        assertSame(ShowLink.show(from: text), try vectors().decode[0].show, "the shared text")
    }

    func testALinkHoldsNothingButNameAndSteps() throws {
        let secret = CustomShow(id: "custom-do-not-tell", name: "Plain", steps: CustomShow.starterSteps)
        let token = try XCTUnwrap(ShowLink.token(for: secret))
        let read = try XCTUnwrap(ShowLink.show(from: token))
        XCTAssertEqual(read.id, "", "the id stays on the device that made the show")
        XCTAssertFalse(ShowLink.json(for: secret).contains("do-not-tell"))
    }

    // MARK: - Links into the app

    func testAnImportLinkIsToldFromAShowLink() throws {
        let token = try vectors().decode[1].token
        let url = try XCTUnwrap(URL(string: ShowLink.appPrefix + token))
        XCTAssertEqual(DeepLink.sharedShowToken(from: url), token)
        XCTAssertNil(DeepLink.showID(from: url), "it is not a link to a show that is already here")
        XCTAssertEqual(DeepLink.sharedShowToken(from: try XCTUnwrap(URL(string: "LIGHTOFHUEDOT://IMPORT/" + token))), token)
        XCTAssertNil(DeepLink.sharedShowToken(from: try XCTUnwrap(URL(string: "lightofhuedot://show/aurora"))))
        XCTAssertNil(DeepLink.sharedShowToken(from: try XCTUnwrap(URL(string: "https://example.com/import/" + token))))
        XCTAssertEqual(DeepLink.sharedShowToken(from: try XCTUnwrap(URL(string: "lightofhuedot://import/"))), "", "an empty link is still an import link; it is refused when read")
    }

    // MARK: - What the app does with a link

    @MainActor
    private func demoModel() -> AppModel {
        let model = AppModel(storage: Storage(defaults: UserDefaults(suiteName: "link-\(UUID().uuidString)")!))
        model.enterDemo()
        return model
    }

    @MainActor
    func testAnArrivingLinkAsksAndNeitherAddsNorPlays() async throws {
        let vector = try vectors().decode[0]
        let model = demoModel()

        await model.receive(link: try XCTUnwrap(vector.app))

        guard case .offer(let offered, _)? = model.linkEntry else {
            return XCTFail("the person is not asked")
        }
        assertSame(offered, vector.show, "the show on offer")
        XCTAssertTrue(model.customShows.isEmpty, "nothing is added before the person says so")
        XCTAssertNil(model.activeShowID, "nothing plays because a link arrived")
        XCTAssertNil(model.engine)
        XCTAssertTrue(model.path.isEmpty)
    }

    @MainActor
    func testAddingMakesANewShowAndOpensItWithoutPlaying() async throws {
        let vector = try vectors().decode[0]
        let model = demoModel()
        await model.receive(link: vector.token)
        guard case .offer(let offered, _)? = model.linkEntry else { return XCTFail("no offer") }

        let added = model.add(shared: offered)

        XCTAssertTrue(added.id.hasPrefix(CustomShow.idPrefix))
        XCTAssertEqual(model.customShows.map(\.id), [added.id])
        assertSame(model.customShows.first, vector.show, "the show that was added")
        XCTAssertNil(model.linkEntry, "the sheet closes")
        XCTAssertEqual(model.path, [.show(added.id)], "its screen opens")
        XCTAssertNil(model.activeShowID, "and it waits for Play")
        XCTAssertNil(model.engine)
    }

    @MainActor
    func testAShowAddedBeforeABridgeIsKnownIsKeptAndTheAppSaysSo() async throws {
        let vector = try vectors().decode[0]
        // No bridge and no demo mode: the Connect screen is up, and it lists no shows.
        let model = AppModel(storage: Storage(defaults: UserDefaults(suiteName: "link-\(UUID().uuidString)")!))
        await model.receive(link: vector.token)
        XCTAssertNotEqual(model.phase, .ready)
        guard case .offer(let offered, _)? = model.linkEntry else { return XCTFail("no offer") }

        let added = model.add(shared: offered)

        XCTAssertEqual(model.customShows.map(\.id), [added.id], "the show is kept")
        XCTAssertNil(model.linkEntry, "the sheet closes")
        XCTAssertTrue(model.path.isEmpty, "there is no screen to open it on yet")
        XCTAssertNil(model.linkNotice, "the message waits for the sheet to be gone")
        model.linkSheetClosed()
        XCTAssertEqual(model.linkNotice, "It is added to your shows. Nothing plays until you press Play.")
        XCTAssertNil(model.activeShowID)
        XCTAssertNil(model.engine)
    }

    @MainActor
    func testAShowThePersonAlreadyHasIsOpenedAndNotAddedAgain() async throws {
        let vector = try vectors().decode[0]
        let model = demoModel()
        let mine = model.add(shared: try XCTUnwrap(ShowLink.show(from: vector.token)))
        model.path = []

        XCTAssertEqual(model.read(link: try XCTUnwrap(vector.web)), .already(id: mine.id))
        await model.receive(link: try XCTUnwrap(vector.web))

        XCTAssertEqual(model.customShows.count, 1, "no second copy")
        XCTAssertNil(model.linkEntry)
        XCTAssertEqual(model.path, [.show(mine.id)])
        XCTAssertEqual(model.linkNotice, "You already have this show.")
        XCTAssertNil(model.activeShowID)

        // The same steps under another name are another show.
        var renamed = mine
        renamed.name = "Morning glow"
        model.save(renamed)
        guard case .offer = model.read(link: vector.token) else { return XCTFail("a renamed show is not the show in the link") }
    }

    @MainActor
    func testAddingNeverReplacesAShow() async throws {
        let vector = try vectors().decode[0]
        let model = demoModel()
        let shared = try XCTUnwrap(ShowLink.show(from: vector.token))
        let first = model.add(shared: shared)
        let second = model.add(shared: shared)
        XCTAssertNotEqual(first.id, second.id)
        XCTAssertEqual(model.customShows.count, 2)
    }

    @MainActor
    func testAShowWithoutANameGetsTheNameOfANewShow() async throws {
        let unnamed = try XCTUnwrap(try vectors().clean.first { $0.show.name.isEmpty })
        let model = demoModel()

        guard case .offer(let first, _) = model.read(link: unnamed.token) else { return XCTFail("no offer") }
        XCTAssertEqual(first.name, "My show")
        model.add(shared: first)
        guard case .already = model.read(link: unnamed.token) else { return XCTFail("the same unnamed show is offered twice") }

        // Another show without a name, while "My show" is taken.
        guard case .offer(let second, _) = model.read(link: try token(json: #"{"s":[[2000,0,[[0.5,1,1]]]]}"#)) else { return XCTFail("no offer") }
        XCTAssertEqual(second.name, "My show 2")
    }

    @MainActor
    func testAnUnreadableLinkGivesOneMessageAndChangesNothing() async throws {
        let model = demoModel()

        await model.receive(link: "hello there")

        XCTAssertEqual(model.linkNotice, "This link does not hold a show that Light of Huedot can read.")
        XCTAssertNil(model.linkEntry)
        XCTAssertTrue(model.customShows.isEmpty)
        XCTAssertTrue(model.path.isEmpty)
        XCTAssertNil(model.activeShowID)
    }

    @MainActor
    func testAMessageWaitsUntilTheSheetHasClosed() async throws {
        let model = demoModel()
        model.linkEntry = .paste

        await model.receive(link: "lightofhuedot://import/nothing")

        XCTAssertNil(model.linkEntry, "the sheet is asked to close")
        XCTAssertNil(model.linkNotice, "and the message does not come up on top of it")
        model.linkSheetClosed()
        XCTAssertEqual(model.linkNotice, "This link does not hold a show that Light of Huedot can read.")
    }

    @MainActor
    func testALinkBeforeTheAppIsSetUpStillAsks() async throws {
        let vector = try vectors().decode[1]
        let model = AppModel(storage: Storage(defaults: UserDefaults(suiteName: "link-\(UUID().uuidString)")!))

        await model.receive(link: vector.token)

        guard case .offer(let offered, _)? = model.linkEntry else { return XCTFail("no offer") }
        let added = model.add(shared: offered)
        XCTAssertEqual(model.customShows.map(\.id), [added.id])
        XCTAssertTrue(model.path.isEmpty, "there is no home screen to open a show on yet")
    }

    // MARK: - The plain slider of the Mac

    #if canImport(SwiftUI)
    func testAPlainSliderStillLandsOnSteps() {
        XCTAssertEqual(StepSlider.nearestStep(to: 0.524, in: 0...1, step: 0.05), 0.5, accuracy: 1e-9)
        XCTAssertEqual(StepSlider.nearestStep(to: 0.526, in: 0...1, step: 0.05), 0.55, accuracy: 1e-9)
        XCTAssertEqual(StepSlider.nearestStep(to: 0.31, in: 0.25...2, step: 0.05), 0.3, accuracy: 1e-9)
        XCTAssertEqual(StepSlider.nearestStep(to: 7.6, in: 0...16, step: 1), 8)
        XCTAssertEqual(StepSlider.nearestStep(to: 99, in: 0...16, step: 1), 16)
        XCTAssertEqual(StepSlider.nearestStep(to: -3, in: 0.25...2, step: 0.05), 0.25)
    }
    #endif
}
