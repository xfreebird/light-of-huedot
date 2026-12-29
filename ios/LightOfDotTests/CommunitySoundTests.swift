import XCTest
@testable import LightOfDot

/// The sound of a community show (spec/community-sound.md): how a link names it, and what the app does
/// about it. What "read the same way by every app" means is in spec/community-sound-vectors.json. The
/// website is a stand-in everywhere: no test here asks the real one.
@MainActor
final class CommunitySoundTests: XCTestCase {
    // MARK: - The vectors every app reads

    private struct Vectors: Decodable {
        struct Limits: Decodable {
            let nameCharacters: Int
            let bytes: Int
            let sumCharacters: Int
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

        struct Sound: Decodable {
            let file: String
            let size: Int
            let sum: String
        }

        struct Made: Decodable {
            let what: String
            let token: String
            let sound: Sound?
            let web: String
            let app: String
        }

        struct Read: Decodable {
            let what: String
            let form: String
            let text: String
            let sound: Sound?
        }

        struct Refused: Decodable {
            let what: String
            let text: String
        }

        let webPrefix: String
        let appPrefix: String
        let soundsAt: String
        let limits: Limits
        let token: String
        let show: Show
        let make: [Made]
        let read: [Read]
        let refuse: [Refused]
    }

    private func vectors() throws -> Vectors {
        #if os(Linux)
        let url = SpecFile.url("community-sound-vectors.json")
        #else
        let url = try XCTUnwrap(
            Bundle(for: Self.self).url(forResource: "community-sound-vectors", withExtension: "json"),
            "spec/community-sound-vectors.json is not in the test bundle"
        )
        #endif
        return try JSONDecoder().decode(Vectors.self, from: Data(contentsOf: url))
    }

    private func assertSame(_ found: CommunitySound?, _ wanted: Vectors.Sound?, _ what: String, file: StaticString = #filePath, line: UInt = #line) {
        guard let wanted else {
            XCTAssertNil(found, "\(what): a sound was read where there is none", file: file, line: line)
            return
        }
        guard let found else {
            return XCTFail("\(what): no sound was read", file: file, line: line)
        }
        XCTAssertEqual(found.file, wanted.file, what, file: file, line: line)
        XCTAssertEqual(found.size, wanted.size, what, file: file, line: line)
        XCTAssertEqual(found.sum, wanted.sum, what, file: file, line: line)
    }

    private func assertSame(_ found: CustomShow?, _ expected: Vectors.Show, _ what: String, file: StaticString = #filePath, line: UInt = #line) {
        guard let found else {
            return XCTFail("\(what): no show was read", file: file, line: line)
        }
        let tolerance = 0.0005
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

    func testTheLimitsAndAddressesAreTheOnesTheVectorsName() throws {
        let vectors = try vectors()
        XCTAssertEqual(CommunitySound.maxNameCharacters, vectors.limits.nameCharacters)
        XCTAssertEqual(CommunitySound.maxBytes, vectors.limits.bytes)
        XCTAssertEqual(vectors.limits.sumCharacters, 64)
        XCTAssertEqual(CommunitySound.address, vectors.soundsAt)
        XCTAssertEqual(ShowLink.webPrefix, vectors.webPrefix)
        XCTAssertEqual(ShowLink.appPrefix, vectors.appPrefix)
        XCTAssertEqual(URL(string: vectors.soundsAt)?.host, WebSoundFetcher.host)
    }

    func testEveryLinkOfTheVectorsIsReadAsTheySay() throws {
        let vectors = try vectors()
        XCTAssertGreaterThan(vectors.read.count, 100)
        for vector in vectors.read {
            let what = "\(vector.what) (\(vector.form))"
            // A sound never changes which token is found or what show it holds.
            XCTAssertEqual(ShowLink.token(in: vector.text), vectors.token, what)
            assertSame(ShowLink.show(from: vector.text), vectors.show, what)
            assertSame(ShowLink.sound(in: vector.text), vector.sound, what)
        }
    }

    func testTheLinksTheWebsiteWritesAreRead() throws {
        let vectors = try vectors()
        XCTAssertFalse(vectors.make.isEmpty)
        for vector in vectors.make {
            for link in [vector.web, vector.app] {
                XCTAssertEqual(ShowLink.token(in: link), vector.token, vector.what)
                assertSame(ShowLink.sound(in: link), vector.sound, vector.what)
            }
            assertSame(ShowLink.sound(in: "Have a look: " + vector.web + "\nIt is a good one."), vector.sound, vector.what)
            // As the system hands an app link to the app.
            let handed = try XCTUnwrap(DeepLink.sharedShowLink(from: try XCTUnwrap(URL(string: vector.app))), vector.what)
            XCTAssertEqual(handed, vector.app)
            assertSame(ShowLink.sound(in: handed), vector.sound, vector.what)
        }
    }

    func testWhatIsNoLinkStaysNoLinkWithASoundBesideIt() throws {
        for vector in try vectors().refuse {
            XCTAssertNil(ShowLink.show(from: vector.text), vector.what)
            XCTAssertNil(ShowLink.sound(in: vector.text), vector.what)
        }
    }

    // MARK: - A link's sound, in the app's own words

    private let sum = String(repeating: "0123456789abcdef", count: 4)

    func testOnlyAPlainNameOfTheWebsitesFolderIsTaken() {
        func sound(_ file: String) -> CommunitySound? {
            CommunitySound(file: file, size: "1", sum: sum)
        }
        XCTAssertEqual(sound("forest-walk.mp3")?.url?.absoluteString, "https://xfreebird.github.io/light-of-huedot/community/sounds/forest-walk.mp3")
        XCTAssertNotNil(sound("a.m4a"))
        XCTAssertNotNil(sound("rain-2-on-the-roof.m4a"))
        XCTAssertNotNil(sound(String(repeating: "a", count: 60) + ".mp3"), "64 characters")
        XCTAssertNil(sound(String(repeating: "a", count: 61) + ".mp3"), "65 characters")
        for name in [
            "", ".mp3", "forest walk.mp3", "Forest.mp3", "forest.MP3", "forest.wav", "forest.mp3.exe", "forest", "-forest.mp3",
            "forest-.mp3", "forest--walk.mp3", "../forest.mp3", "a/b.mp3", "forest_walk.mp3", "forest.walk.mp3", "forêt.mp3",
            "forest%2dwalk.mp3", "forest.mp3?x", "https://example.org/a.mp3",
        ] {
            XCTAssertNil(sound(name), name)
        }
    }

    func testTheSizeAndTheSumAreAsTheContractWritesThem() {
        func sized(_ size: String) -> Int? {
            CommunitySound(file: "a.mp3", size: size, sum: sum)?.size
        }
        XCTAssertEqual(sized("1"), 1)
        XCTAssertEqual(sized("5242880"), 5_242_880)
        for size in ["", "0", "01", "5242881", "9999999", "12345678", "-1", "1.0", "1e3", " 1", "١"] {
            XCTAssertNil(sized(size), size)
        }
        for other in [String(sum.dropLast()), sum + "0", sum.uppercased(), String(sum.dropLast()) + "g", ""] {
            XCTAssertNil(CommunitySound(file: "a.mp3", size: "1", sum: other), other)
        }
        XCTAssertNil(CommunitySound(file: nil, size: "1", sum: sum))
        XCTAssertNil(CommunitySound(file: "a.mp3", size: nil, sum: sum))
        XCTAssertNil(CommunitySound(file: "a.mp3", size: "1", sum: nil))
    }

    func testAnAppLinkIsHandedOnAsItWasWritten() throws {
        let token = try XCTUnwrap(ShowLink.token(for: CustomShow(id: "", name: "Evening", steps: CustomShow.starterSteps)))
        let parameters = "?sound=evening.m4a&size=7&sum=" + sum
        let shouted = try XCTUnwrap(URL(string: "LIGHTOFHUEDOT://IMPORT/" + token + parameters))
        let link = try XCTUnwrap(DeepLink.sharedShowLink(from: shouted))
        XCTAssertEqual(link, ShowLink.appPrefix + token + parameters, "capitals mean nothing where the link begins")
        XCTAssertEqual(ShowLink.sound(in: link), CommunitySound(file: "evening.m4a", size: "7", sum: sum))
        XCTAssertNil(DeepLink.sharedShowLink(from: try XCTUnwrap(URL(string: "lightofhuedot://show/aurora"))))
        XCTAssertNil(DeepLink.sharedShowLink(from: try XCTUnwrap(URL(string: "https://example.com/import/" + token))))
    }

    // MARK: - What the app does

    private var root: URL!
    private let fetcher = FakeSoundFetcher()

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("community-sound-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: root)
    }

    private var library: SoundLibrary {
        SoundLibrary(directory: root.appendingPathComponent("Sounds", isDirectory: true))
    }

    /// The app in demo mode, with the stand-in for the website.
    private func app(storage: Storage? = nil, cloud: CloudStore? = nil, soundCloud: FakeSoundCloud? = nil) -> (AppModel, FakeSoundOutput) {
        let storage = storage ?? Storage(defaults: UserDefaults(suiteName: "community-sound-\(UUID().uuidString)")!)
        let model = AppModel(storage: storage, cloud: cloud, cloudAccount: { true }, sounds: library, soundCloud: soundCloud)
        let output = FakeSoundOutput()
        model.soundOutput = output
        model.soundFetcher = fetcher
        model.enterDemo()
        return (model, output)
    }

    /// The audio the "website" has for a show, and the link the website writes for it.
    private func published(_ file: String = "forest-walk.m4a", seconds: Double = 0.2) throws -> (data: Data, sound: CommunitySound, link: String) {
        let data = SoundLibrary.testTone(seconds: seconds)
        let sound = try XCTUnwrap(CommunitySound(file: file, size: String(data.count), sum: SoundSum.of(data)))
        fetcher.files[try XCTUnwrap(sound.url)] = data
        let show = CustomShow(id: "", name: "Forest walk", steps: CustomShow.starterSteps)
        let link = try XCTUnwrap(ShowLink.webLink(for: show)) + "&sound=\(file)&size=\(data.count)&sum=\(sound.sum)"
        return (data, sound, link)
    }

    /// The person opens the link and chooses to add the show with its sound.
    private func add(_ link: String, to model: AppModel, withSound: Bool = true) throws -> CustomShow {
        guard case .offer(let show, let sound) = model.read(link: link) else {
            XCTFail("the link was not read")
            throw CancellationError()
        }
        return model.add(shared: show, sound: withSound ? try XCTUnwrap(sound, "the link's sound was not read") : nil)
    }

    private var copies: [String] {
        let found = (try? FileManager.default.contentsOfDirectory(atPath: library.directory.path)) ?? []
        return found.filter { !$0.hasSuffix(".json") }
    }

    func testNothingIsFetchedBeforeThePersonChoseTheSound() async throws {
        let (model, _) = app()
        let (_, sound, link) = try published()
        guard case .offer(let show, let offered) = model.read(link: link) else { return XCTFail("the link was not read") }
        XCTAssertEqual(offered, sound, "the sheet can say that the show comes with a sound, and how large it is")
        await model.receive(link: link)
        XCTAssertEqual(model.linkEntry, .offer(show, sound: sound))
        await model.soundsSettled()
        XCTAssertTrue(fetcher.asked.isEmpty)

        // Without the sound: the show is added and the website is never asked.
        let added = model.add(shared: show)
        await model.soundsSettled()
        XCTAssertNotNil(model.customShow(id: added.id))
        XCTAssertNil(model.sound(for: added.id))
        XCTAssertNil(model.soundOffer(for: added.id))
        XCTAssertTrue(fetcher.asked.isEmpty)
        XCTAssertTrue(library.loadOffers().isEmpty)
    }

    func testTheSoundIsFetchedCheckedAndThenTheShowsSoundLikeAnyOther() async throws {
        let (model, output) = app()
        let (data, sound, link) = try published("forest-walk.m4a")
        let added = try add(link, to: model)
        XCTAssertEqual(model.soundOffer(for: added.id), .fetching)
        XCTAssertNil(model.sound(for: added.id), "the show is there before its sound is")
        await model.soundsSettled()

        XCTAssertEqual(fetcher.asked.count, 1)
        XCTAssertEqual(fetcher.asked.first?.url.absoluteString, "https://xfreebird.github.io/light-of-huedot/community/sounds/forest-walk.m4a")
        XCTAssertEqual(fetcher.asked.first?.limit, data.count, "it stops past the bytes the link promised")
        let kept = try XCTUnwrap(model.sound(for: added.id))
        XCTAssertEqual(kept.name, "forest-walk.m4a", "shown under the file's name")
        XCTAssertEqual(kept.volume, 1)
        XCTAssertEqual(kept.sum, sound.sum)
        XCTAssertEqual(try Data(contentsOf: library.url(for: kept)), data, "copied into the app's storage")
        XCTAssertTrue(kept.file.hasPrefix(added.id), "under the show's id")
        XCTAssertNil(model.soundOffer(for: added.id))
        XCTAssertTrue(library.loadOffers().isEmpty)

        // From here on it is a sound like one that was picked: it plays, and can be changed and removed.
        await model.start(try XCTUnwrap(model.show(id: added.id)))
        XCTAssertEqual(output.played, [kept.file])
        model.setSoundVolume(0.5, for: added.id)
        XCTAssertEqual(output.calls.last, .volume(0.5))
        model.removeSound(for: added.id)
        XCTAssertNil(model.sound(for: added.id))
        XCTAssertEqual(copies, [])
    }

    func testAFileOfAnotherSizeIsNotKept() async throws {
        let (model, _) = app()
        let (data, sound, link) = try published()
        for other in [data.dropLast(), data + Data([0])] {
            fetcher.files[try XCTUnwrap(sound.url)] = Data(other)
            let added = try add(link, to: model)
            await model.soundsSettled()
            XCTAssertNil(model.sound(for: added.id))
            XCTAssertEqual(model.soundOffer(for: added.id), .failed)
            XCTAssertNotNil(model.customShow(id: added.id), "the show stays")
            XCTAssertEqual(copies, [])
            model.deleteCustomShow(id: added.id)
        }
    }

    func testAFileWithAnotherSumIsNotKept() async throws {
        let (model, _) = app()
        let (data, sound, link) = try published()
        // As long as promised, and not the file.
        var other = data
        other[other.count - 1] ^= 0xff
        fetcher.files[try XCTUnwrap(sound.url)] = other
        let added = try add(link, to: model)
        await model.soundsSettled()
        XCTAssertNil(model.sound(for: added.id))
        XCTAssertEqual(model.soundOffer(for: added.id), .failed)
        XCTAssertEqual(copies, [])
    }

    func testMoreBytesThanPromisedEndTheFetch() async throws {
        let (model, _) = app()
        let (_, _, link) = try published()
        fetcher.failure = .tooLarge
        let added = try add(link, to: model)
        await model.soundsSettled()
        XCTAssertNil(model.sound(for: added.id))
        XCTAssertEqual(model.soundOffer(for: added.id), .failed)
    }

    func testAFileThisDeviceCannotPlayIsNotKept() async throws {
        let (model, output) = app()
        let (_, _, link) = try published()
        output.playable = false
        let added = try add(link, to: model)
        await model.soundsSettled()
        XCTAssertNil(model.sound(for: added.id))
        XCTAssertEqual(model.soundOffer(for: added.id), .failed)
        XCTAssertEqual(copies, [], "nothing of it is left behind")
    }

    func testOfflineTheShowStaysAndItsScreenOffersToTryAgain() async throws {
        let defaults = UserDefaults(suiteName: "community-sound-\(UUID().uuidString)")!
        let (model, _) = app(storage: Storage(defaults: defaults))
        let (data, _, link) = try published()
        fetcher.failure = .unreachable
        let added = try add(link, to: model)
        await model.soundsSettled()
        XCTAssertNotNil(model.customShow(id: added.id), "the show stays")
        XCTAssertNil(model.sound(for: added.id))
        XCTAssertEqual(model.soundOffer(for: added.id), .failed)
        // The show plays meanwhile, silently.
        await model.start(try XCTUnwrap(model.show(id: added.id)))
        XCTAssertTrue(model.isPlaying)
        model.stopAll()

        // Still offline: trying again changes nothing.
        model.fetchOfferedSound(for: added.id)
        XCTAssertEqual(model.soundOffer(for: added.id), .fetching)
        await model.soundsSettled()
        XCTAssertEqual(model.soundOffer(for: added.id), .failed)
        XCTAssertEqual(fetcher.asked.count, 2)

        // The offer is kept on the device until the person chooses: it is there when the app starts again.
        let (again, output) = app(storage: Storage(defaults: defaults))
        XCTAssertEqual(again.soundOffer(for: added.id), .failed)
        XCTAssertEqual(fetcher.asked.count, 2, "and nothing is fetched until they do")
        for (key, value) in defaults.dictionaryRepresentation() {
            let text = (value as? Data).map { String(decoding: $0, as: UTF8.self) } ?? "\(value)"
            XCTAssertFalse(text.contains("forest-walk"), "\(key): the offer is not among the settings a backup takes along")
        }

        // Back online, the person tries again.
        fetcher.failure = nil
        again.fetchOfferedSound(for: added.id)
        await again.soundsSettled()
        let kept = try XCTUnwrap(again.sound(for: added.id))
        XCTAssertEqual(try Data(contentsOf: library.url(for: kept)), data)
        XCTAssertNil(again.soundOffer(for: added.id))
        XCTAssertTrue(library.loadOffers().isEmpty)
        await again.start(try XCTUnwrap(again.show(id: added.id)))
        XCTAssertEqual(output.played, [kept.file])
    }

    func testLeavingItEndsTheOfferAndKeepsTheShow() async throws {
        let (model, _) = app()
        let (_, _, link) = try published()
        fetcher.failure = .unreachable
        let added = try add(link, to: model)
        await model.soundsSettled()
        XCTAssertEqual(model.soundOffer(for: added.id), .failed)
        XCTAssertEqual(library.loadOffers().keys.map { $0 }, [added.id])

        model.leaveOfferedSound(for: added.id)
        XCTAssertNil(model.soundOffer(for: added.id))
        XCTAssertNotNil(model.customShow(id: added.id))
        XCTAssertNil(model.sound(for: added.id))
        XCTAssertTrue(library.loadOffers().isEmpty)
        // Nothing is left to try again with.
        fetcher.failure = nil
        model.fetchOfferedSound(for: added.id)
        await model.soundsSettled()
        XCTAssertNil(model.sound(for: added.id))
        XCTAssertEqual(fetcher.asked.count, 1)
    }

    func testTheShowPlaysWhileItsSoundIsOnTheWayAndTheSoundJoins() async throws {
        let (model, output) = app()
        let (_, _, link) = try published()
        let network = Gate()
        fetcher.gate = network
        let added = try add(link, to: model)
        await model.start(try XCTUnwrap(model.show(id: added.id)))
        XCTAssertTrue(model.isPlaying)
        XCTAssertEqual(output.played, [])
        XCTAssertEqual(model.soundOffer(for: added.id), .fetching)

        await network.open()
        await model.soundsSettled()
        let kept = try XCTUnwrap(model.sound(for: added.id))
        XCTAssertEqual(output.played, [kept.file], "as if it had just been added")
    }

    func testASoundThatArrivesAfterThePersonLeftItOrPickedTheirOwnIsLetGo() async throws {
        let (model, _) = app()
        let (_, _, link) = try published()
        let network = Gate()
        fetcher.gate = network
        let added = try add(link, to: model)

        // The person picks a file of their own meanwhile.
        let own = root.appendingPathComponent("My own.wav")
        try SoundLibrary.testTone(seconds: 0.1).write(to: own)
        _ = await model.setSound(from: own, for: added.id)
        XCTAssertNil(model.soundOffer(for: added.id), "the person has chosen")
        await network.open()
        await model.soundsSettled()
        XCTAssertEqual(model.sound(for: added.id)?.name, "My own.wav")
        XCTAssertEqual(copies.count, 1)
    }

    func testDeletingTheShowForgetsTheSoundItWasToGet() async throws {
        let (model, _) = app()
        let (_, _, link) = try published()
        fetcher.failure = .unreachable
        let added = try add(link, to: model)
        await model.soundsSettled()
        model.deleteCustomShow(id: added.id)
        XCTAssertNil(model.soundOffer(for: added.id))
        XCTAssertTrue(library.loadOffers().isEmpty)
    }

    func testALinkWhoseSoundIsNotAsTheContractSaysBringsItsShowWithoutOne() async throws {
        let (model, _) = app()
        let (_, sound, link) = try published()
        let broken = link.replacingOccurrences(of: sound.sum, with: String(sound.sum.dropLast()))
        guard case .offer(let show, let offered) = model.read(link: broken) else { return XCTFail("a sound made the show unreadable") }
        XCTAssertEqual(show.name, "Forest walk")
        XCTAssertNil(offered)
    }

    func testAShowThePersonHasAlreadyIsNotOfferedAgainForItsSound() async throws {
        let (model, _) = app()
        let (_, _, link) = try published()
        let added = try add(link, to: model, withSound: false)
        XCTAssertEqual(model.read(link: link), .already(id: added.id))
        XCTAssertTrue(fetcher.asked.isEmpty)
    }

    func testAnAppThatCannotFetchReadsTheShowAlone() async throws {
        let (_, _, link) = try published()
        // An Apple TV: it adds, changes and removes no sound, and fetches none.
        let television = AppModel(
            storage: Storage(defaults: UserDefaults(suiteName: "community-sound-\(UUID().uuidString)")!),
            cloudWrites: false, sounds: library
        )
        television.soundOutput = FakeSoundOutput()
        television.soundFetcher = fetcher
        television.enterDemo()
        XCTAssertFalse(television.fetchesCommunitySounds)
        guard case .offer(let show, let offered) = television.read(link: link) else { return XCTFail("the link was not read") }
        XCTAssertNil(offered)
        let added = television.add(shared: show, sound: try XCTUnwrap(ShowLink.sound(in: link)))
        await television.soundsSettled()
        XCTAssertNil(television.soundOffer(for: added.id))
        XCTAssertTrue(fetcher.asked.isEmpty)

        // And an app that was given nothing to ask the website with.
        let plain = AppModel(storage: Storage(defaults: UserDefaults(suiteName: "community-sound-\(UUID().uuidString)")!), sounds: library)
        plain.soundOutput = FakeSoundOutput()
        plain.enterDemo()
        guard case .offer(_, let none) = plain.read(link: link) else { return XCTFail("the link was not read") }
        XCTAssertNil(none)
    }

    func testAFetchedSoundGoesToThePersonsOtherDevicesLikeOneThatWasPicked() async throws {
        let store = FakeCloudStore()
        let cloud = FakeSoundCloud(events: store.events)
        let (model, _) = app(cloud: store, soundCloud: cloud)
        let (data, sound, link) = try published()
        let added = try add(link, to: model)
        await model.soundsSettled()

        XCTAssertEqual(cloud.records[added.id], FakeSoundCloud.Record(data: data, sum: sound.sum))
        XCTAssertEqual(store.sounds[added.id]?["name"] as? String, "forest-walk.m4a")
        XCTAssertEqual(store.sounds[added.id]?["sum"] as? String, sound.sum)
        for value in store.values.values {
            XCTAssertFalse(String(decoding: value, as: UTF8.self).contains("community/sounds"), "where it came from is not told")
        }
    }

    func testAnOfferThatFailedIsNotToldToThePersonsOtherDevices() async throws {
        let store = FakeCloudStore()
        let cloud = FakeSoundCloud(events: store.events)
        let (model, _) = app(cloud: store, soundCloud: cloud)
        let (_, _, link) = try published()
        fetcher.failure = .unreachable
        let added = try add(link, to: model)
        await model.soundsSettled()
        XCTAssertEqual(model.soundOffer(for: added.id), .failed)
        XCTAssertNil(store.values[SoundSync.key])
        XCTAssertTrue(cloud.records.isEmpty)
        for value in store.values.values {
            XCTAssertFalse(String(decoding: value, as: UTF8.self).contains("forest-walk"))
        }
    }

    func testAnOfferThatIsNotAsALinkCouldHaveWrittenItIsDroppedWhenRead() throws {
        let good = try published().sound
        try FileManager.default.createDirectory(at: library.directory, withIntermediateDirectories: true)
        let written = """
        {"custom-a": {"file": "\(good.file)", "size": \(good.size), "sum": "\(good.sum)"},
         "custom-b": {"file": "../../secrets.mp3", "size": 10, "sum": "\(good.sum)"},
         "custom-c": {"file": "a.mp3", "size": 99999999, "sum": "\(good.sum)"}}
        """
        try Data(written.utf8).write(to: library.directory.appendingPathComponent("offers.json"))
        XCTAssertEqual(library.loadOffers(), ["custom-a": good])
    }

    // MARK: - The fetch itself, against a stand-in for the network
    // The Linux app asks through another library; its tests are in WebSoundFetcherTests.
    #if !os(Linux)

    private func fetcherOnStandIn() -> WebSoundFetcher {
        StandInWebsite.reset()
        return WebSoundFetcher(network: [StandInWebsite.self])
    }

    private let address = URL(string: CommunitySound.address + "forest-walk.mp3")!

    private func failure(of fetcher: WebSoundFetcher, _ url: URL, limit: Int) async -> SoundFetchError? {
        do {
            _ = try await fetcher.fetch(url, limit: limit)
            return nil
        } catch {
            return error as? SoundFetchError
        }
    }

    func testTheFileIsFetchedFromTheWebsite() async throws {
        let fetcher = fetcherOnStandIn()
        let body = Data((0..<5_000).map { UInt8($0 % 251) })
        StandInWebsite.set(.init(body: body, pieces: 7), for: address)
        let fetched = try await fetcher.fetch(address, limit: body.count)
        XCTAssertEqual(fetched, body)
        let asked = StandInWebsite.asked
        XCTAssertEqual(asked.map(\.url), [address])
        XCTAssertNil(asked.first?.value(forHTTPHeaderField: "Cookie"))
        XCTAssertNil(asked.first?.value(forHTTPHeaderField: "Authorization"))
    }

    func testNothingAboutThePersonOrTheDeviceGoesAlong() {
        let configuration = WebSoundFetcher().configuration
        XCTAssertNil(configuration.httpCookieStorage)
        XCTAssertFalse(configuration.httpShouldSetCookies)
        XCTAssertEqual(configuration.httpCookieAcceptPolicy, .never)
        XCTAssertNil(configuration.urlCredentialStorage)
        XCTAssertNil(configuration.urlCache)
        // The same few headers from every device, in place of the app's and the system's versions and
        // the person's languages.
        XCTAssertEqual(configuration.httpAdditionalHeaders as? [String: String], [
            "User-Agent": "LightOfHuedot", "Accept-Language": "en", "Accept": "*/*",
        ])
    }

    func testOnlyTheWebsiteOverHTTPSIsEverAsked() async throws {
        let fetcher = fetcherOnStandIn()
        for other in [
            "http://xfreebird.github.io/light-of-huedot/community/sounds/forest-walk.mp3",
            "https://example.org/light-of-huedot/community/sounds/forest-walk.mp3",
            "https://xfreebird.github.io.example.org/forest-walk.mp3",
            "file:///etc/hosts",
        ] {
            let url = try XCTUnwrap(URL(string: other))
            StandInWebsite.set(.init(body: Data([1, 2, 3])), for: url)
            let failed = await failure(of: fetcher, url, limit: 10)
            XCTAssertEqual(failed, .notAllowed, other)
        }
        XCTAssertTrue(StandInWebsite.asked.isEmpty, "none of them was asked at all")
    }

    func testARedirectToAnotherHostIsNotFollowed() async throws {
        let fetcher = fetcherOnStandIn()
        let elsewhere = try XCTUnwrap(URL(string: "https://example.org/sounds/forest-walk.mp3"))
        StandInWebsite.set(.init(redirect: elsewhere), for: address)
        StandInWebsite.set(.init(body: Data([1, 2, 3])), for: elsewhere)
        let failed = await failure(of: fetcher, address, limit: 10)
        XCTAssertEqual(failed, .notAllowed)
        XCTAssertEqual(StandInWebsite.asked.map(\.url), [address], "the other host was never asked")

        // Nor one that leaves HTTPS on the same host.
        let plain = try XCTUnwrap(URL(string: "http://xfreebird.github.io/light-of-huedot/community/sounds/forest-walk.mp3"))
        StandInWebsite.reset()
        StandInWebsite.set(.init(redirect: plain), for: address)
        StandInWebsite.set(.init(body: Data([1, 2, 3])), for: plain)
        let failedToo = await failure(of: fetcher, address, limit: 10)
        XCTAssertEqual(failedToo, .notAllowed)
        XCTAssertEqual(StandInWebsite.asked.map(\.url), [address])
    }

    func testARedirectWithinTheWebsiteIsFollowed() async throws {
        let fetcher = fetcherOnStandIn()
        let moved = try XCTUnwrap(URL(string: CommunitySound.address + "moved/forest-walk.mp3"))
        StandInWebsite.set(.init(redirect: moved), for: address)
        StandInWebsite.set(.init(body: Data([1, 2, 3])), for: moved)
        let fetched = try await fetcher.fetch(address, limit: 3)
        XCTAssertEqual(fetched, Data([1, 2, 3]))
    }

    func testItStopsAsSoonAsMoreThanThePromisedBytesHaveArrived() async throws {
        let fetcher = fetcherOnStandIn()
        let body = Data(repeating: 7, count: 4_000)
        // The website does not say how much is coming: the fetch ends when one byte too many is there.
        StandInWebsite.set(.init(body: body, pieces: 8), for: address)
        let failed = await failure(of: fetcher, address, limit: 1_000)
        XCTAssertEqual(failed, .tooLarge)
        // The website says that more is coming than was promised: nothing of it is waited for.
        StandInWebsite.set(.init(headers: ["Content-Length": "4000"], body: body), for: address)
        let failedAtOnce = await failure(of: fetcher, address, limit: 3_999)
        XCTAssertEqual(failedAtOnce, .tooLarge)
        // Exactly as much as promised is taken.
        let fetched = try await fetcher.fetch(address, limit: 4_000)
        XCTAssertEqual(fetched.count, 4_000)
    }

    func testAnAnswerThatIsNotTheFileAndNoAnswerAtAll() async throws {
        let fetcher = fetcherOnStandIn()
        StandInWebsite.set(.init(status: 404, body: Data("Not found".utf8)), for: address)
        let missing = await failure(of: fetcher, address, limit: 100)
        XCTAssertEqual(missing, .notFound)
        StandInWebsite.set(.init(failure: .notConnectedToInternet), for: address)
        let offline = await failure(of: fetcher, address, limit: 100)
        XCTAssertEqual(offline, .unreachable)
    }
    #endif
}

#if !os(Linux)
/// Stands in for the network under `WebSoundFetcher`: it answers every request itself, with what a test
/// put here, so that nothing ever leaves the machine.
final class StandInWebsite: URLProtocol, @unchecked Sendable {
    struct Answer {
        var status = 200
        var headers: [String: String] = [:]
        var body = Data()
        /// In how many pieces the body arrives.
        var pieces = 1
        /// Sends the app on to this address.
        var redirect: URL?
        /// No answer: the request fails with this.
        var failure: URLError.Code?
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var answers: [URL: Answer] = [:]
    nonisolated(unsafe) private static var requests: [URLRequest] = []

    static func reset() {
        lock.withLock {
            answers = [:]
            requests = []
        }
    }

    static func set(_ answer: Answer, for url: URL) {
        lock.withLock { answers[url] = answer }
    }

    /// Every request that reached the "network", in order.
    static var asked: [URLRequest] {
        lock.withLock { requests }
    }

    override class func canInit(with request: URLRequest) -> Bool { true }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let answer = Self.lock.withLock { () -> Answer? in
            Self.requests.append(request)
            return request.url.flatMap { Self.answers[$0] }
        }
        guard let url = request.url, let answer else {
            client?.urlProtocol(self, didFailWithError: URLError(.cannotFindHost))
            return
        }
        if let failure = answer.failure {
            client?.urlProtocol(self, didFailWithError: URLError(failure))
            return
        }
        if let redirect = answer.redirect {
            let response = HTTPURLResponse(url: url, statusCode: 302, httpVersion: "HTTP/1.1", headerFields: ["Location": redirect.absoluteString])!
            client?.urlProtocol(self, wasRedirectedTo: URLRequest(url: redirect), redirectResponse: response)
            return
        }
        let response = HTTPURLResponse(url: url, statusCode: answer.status, httpVersion: "HTTP/1.1", headerFields: answer.headers)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        let size = max(1, answer.body.count / max(1, answer.pieces))
        var sent = 0
        while sent < answer.body.count {
            let piece = answer.body.subdata(in: sent..<min(sent + size, answer.body.count))
            client?.urlProtocol(self, didLoad: piece)
            sent += piece.count
        }
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
#endif
