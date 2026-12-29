import XCTest
@testable import LightOfDot

/// The intro's moments, compared with the ones every app's tests read (spec/intro.md, section 4).
final class IntroMotionTests: XCTestCase {
    private struct Vectors: Decodable {
        struct Scene: Decodable {
            struct Orb: Decodable { let name: String; let restAngle: Double; let radius: Double }
            let sphereRadius, ringAcross, ringAlong, ringRollDegrees, depth: Double
            let orbs: [Orb]
        }
        struct Moment: Decodable {
            struct Orb: Decodable { let name: String; let angle, x, y, near, radius, opacity: Double }
            let t, sphereScale, sphereOpacity, glow, ringOpacity, nameOpacity, nameRise: Double
            let orbs: [Orb]
        }
        struct Calm: Decodable { let t, opacity: Double }
        let scene: Scene
        let length, leave, calmLength, calmLeave: Double
        let moments: [Moment]
        let calm: [Calm]
    }

    private func vectors() throws -> Vectors {
        #if os(Linux)
        // The Linux tests have no bundle: they read the file where it is in the repository.
        let url = SpecFile.url("intro-vectors.json")
        #else
        let url = try XCTUnwrap(
            Bundle(for: Self.self).url(forResource: "intro-vectors", withExtension: "json"),
            "spec/intro-vectors.json is not in the test bundle"
        )
        #endif
        return try JSONDecoder().decode(Vectors.self, from: Data(contentsOf: url))
    }

    private let tolerance = 0.00001

    func testTheSceneIsTheOneInTheSpec() throws {
        let scene = try vectors().scene
        XCTAssertEqual(IntroMotion.sphereRadius, scene.sphereRadius, accuracy: tolerance)
        XCTAssertEqual(IntroMotion.ringAcross, scene.ringAcross, accuracy: tolerance)
        XCTAssertEqual(IntroMotion.ringAlong, scene.ringAlong, accuracy: tolerance)
        XCTAssertEqual(IntroMotion.ringRoll * 180 / .pi, scene.ringRollDegrees, accuracy: tolerance)
        XCTAssertEqual(IntroMotion.depth, scene.depth, accuracy: tolerance)
        XCTAssertEqual(IntroMotion.orbs.map(\.name), scene.orbs.map(\.name), "the order they set off in")
        for (mine, theirs) in zip(IntroMotion.orbs, scene.orbs) {
            XCTAssertEqual(mine.restAngle, theirs.restAngle, accuracy: tolerance, mine.name)
            XCTAssertEqual(mine.radius, theirs.radius, accuracy: tolerance, mine.name)
        }
    }

    func testEveryMomentIsWhereTheSpecHasIt() throws {
        let vectors = try vectors()
        let motion = IntroMotion()
        XCTAssertEqual(motion.length, vectors.length, accuracy: tolerance)
        XCTAssertEqual(motion.leave, vectors.leave, accuracy: tolerance)
        XCTAssertFalse(vectors.moments.isEmpty)
        for moment in vectors.moments {
            let t = moment.t, at = "at \(t) s"
            XCTAssertEqual(motion.sphereScale(t), moment.sphereScale, accuracy: tolerance, at)
            XCTAssertEqual(motion.sphereOpacity(t), moment.sphereOpacity, accuracy: tolerance, at)
            XCTAssertEqual(motion.glow(t), moment.glow, accuracy: tolerance, at)
            XCTAssertEqual(motion.ringOpacity(t), moment.ringOpacity, accuracy: tolerance, at)
            XCTAssertEqual(motion.nameOpacity(t), moment.nameOpacity, accuracy: tolerance, at)
            XCTAssertEqual(motion.nameRise(t), moment.nameRise, accuracy: tolerance, at)
            let placed = Dictionary(uniqueKeysWithValues: motion.placed(t).map { ($0.orb.name, $0) })
            for (index, expected) in moment.orbs.enumerated() {
                let what = "\(expected.name) \(at)"
                let found = try XCTUnwrap(placed[expected.name], what)
                XCTAssertEqual(motion.orbAngle(index, t), expected.angle, accuracy: tolerance, what)
                XCTAssertEqual(found.x, expected.x, accuracy: tolerance, what)
                XCTAssertEqual(found.y, expected.y, accuracy: tolerance, what)
                XCTAssertEqual(found.near, expected.near, accuracy: tolerance, what)
                XCTAssertEqual(found.radius, expected.radius, accuracy: tolerance, what)
                XCTAssertEqual(found.opacity, expected.opacity, accuracy: tolerance, what)
            }
        }
    }

    func testTheFarthestIsDrawnFirst() {
        let motion = IntroMotion()
        for t in stride(from: 0.0, through: 2.4, by: 0.05) {
            let nearness = motion.placed(t).map(\.near)
            XCTAssertEqual(nearness, nearness.sorted(), "at \(t) s")
        }
    }

    func testWithLessMotionNothingMovesAndTheSceneFadesIn() throws {
        let vectors = try vectors()
        let motion = IntroMotion(calm: true)
        XCTAssertEqual(motion.length, vectors.calmLength, accuracy: tolerance)
        XCTAssertEqual(motion.leave, vectors.calmLeave, accuracy: tolerance)
        for moment in vectors.calm {
            XCTAssertEqual(motion.sphereOpacity(moment.t), moment.opacity, accuracy: tolerance)
            XCTAssertEqual(motion.ringOpacity(moment.t), moment.opacity, accuracy: tolerance)
            XCTAssertEqual(motion.nameOpacity(moment.t), moment.opacity, accuracy: tolerance)
            XCTAssertEqual(motion.sphereScale(moment.t), 1, accuracy: tolerance)
            XCTAssertEqual(motion.nameRise(moment.t), 0, accuracy: tolerance)
            for index in IntroMotion.orbs.indices {
                XCTAssertEqual(motion.orbAngle(index, moment.t), IntroMotion.orbs[index].restAngle, accuracy: tolerance)
                XCTAssertEqual(motion.orbOpacity(index, moment.t), moment.opacity, accuracy: tolerance)
            }
        }
    }
}
