import XCTest
@testable import LightOfDot

final class MotionTests: XCTestCase {
    private func assertPose(
        _ pose: MotionPose, dx: Double = 0, dy: Double = 0, degrees: Double = 0, scale: Double = 1, opacity: Double = 1,
        file: StaticString = #filePath, line: UInt = #line
    ) {
        XCTAssertEqual(pose.dx, dx, accuracy: 1e-9, "dx", file: file, line: line)
        XCTAssertEqual(pose.dy, dy, accuracy: 1e-9, "dy", file: file, line: line)
        XCTAssertEqual(pose.degrees, degrees, accuracy: 1e-9, "degrees", file: file, line: line)
        XCTAssertEqual(pose.scale, scale, accuracy: 1e-9, "scale", file: file, line: line)
        XCTAssertEqual(pose.opacity, opacity, accuracy: 1e-9, "opacity", file: file, line: line)
    }

    // MARK: - Sway

    func testASwayStartsInTheMiddle() {
        let motion = Motion.sway(4, dx: 6, dy: -2, turn: 10, grow: 0.2, fade: 0.5)
        assertPose(motion.pose(at: 0), opacity: 0.75)
    }

    func testASwayReachesBothEnds() {
        let motion = Motion.sway(4, dx: 6, dy: -2, turn: 10, grow: 0.2, fade: 0.5)
        assertPose(motion.pose(at: 1), dx: 6, dy: -2, degrees: 10, scale: 1.2, opacity: 1)
        assertPose(motion.pose(at: 3), dx: -6, dy: 2, degrees: -10, scale: 0.8, opacity: 0.5)
    }

    func testASwayRepeats() {
        let motion = Motion.sway(3.6, phase: 0.2, dx: 5, turn: 24, fade: 0.4)
        for time in [0.0, 0.7, 2.9] {
            let now = motion.pose(at: time)
            let later = motion.pose(at: time + 3.6 * 5)
            assertPose(later, dx: now.dx, dy: now.dy, degrees: now.degrees, scale: now.scale, opacity: now.opacity)
        }
    }

    func testThePhaseMovesTheStart() {
        let motion = Motion.sway(4, phase: 0.25, dx: 6)
        assertPose(motion.pose(at: 0), dx: 6)
    }

    // MARK: - Loop

    func testALoopGoesFromOneEndToTheOther() {
        let motion = Motion.loop(10, dx: 40, turn: 360, grow: 0.5)
        assertPose(motion.pose(at: 0), dx: -20, degrees: -180, scale: 0.75)
        assertPose(motion.pose(at: 5), dx: 0, degrees: 0, scale: 1)
        assertPose(motion.pose(at: 7.5), dx: 10, degrees: 90, scale: 1.125)
    }

    func testAFullTurnLoopJoinsUpWhereItStartsAgain() {
        let motion = Motion.loop(18, turn: 360)
        let end = motion.pose(at: 18 - 1e-9)
        let start = motion.pose(at: 18)
        XCTAssertEqual(end.degrees - start.degrees, 360, accuracy: 1e-5, "a whole turn apart, which looks the same")
    }

    func testAFadingLoopIsGoneWhereItJumpsBack() {
        let motion = Motion.loop(2, dy: -30, fade: 1)
        XCTAssertEqual(motion.pose(at: 0).opacity, 0, accuracy: 1e-9)
        XCTAssertEqual(motion.pose(at: 2 - 1e-9).opacity, 0, accuracy: 1e-6)
        XCTAssertEqual(motion.pose(at: 1).opacity, 1, accuracy: 1e-9, "fully there half way")
    }

    func testAMovementWithNoLengthDoesNotDivideByZero() {
        let pose = Motion.sway(0, dx: 3).pose(at: 1)
        XCTAssertTrue(pose.dx.isFinite)
        XCTAssertTrue(pose.opacity.isFinite)
    }

    // MARK: - Values to play back

    func testOnlyWhatChangesGetsATrack() {
        XCTAssertEqual(Motion.sway(4, dx: 6).tracks.map(\.property), [.moveX])
        XCTAssertEqual(
            Motion.loop(4, dx: 1, dy: 2, turn: 3, grow: 0.1, fade: 0.5).tracks.map(\.property),
            [.moveX, .moveY, .turn, .scale, .opacity]
        )
        XCTAssertEqual(Motion.sway(4).tracks, [])
    }

    func testASwayTrackFollowsTheCurveAndEndsWhereItStarts() throws {
        let track = try XCTUnwrap(Motion.sway(4, dx: 6).tracks.first)
        XCTAssertEqual(track.values.count, Motion.samplesPerRound + 1)
        XCTAssertEqual(track.duration, 4)
        XCTAssertEqual(track.values[0], 0, accuracy: 1e-9)
        XCTAssertEqual(track.values[6], 6, accuracy: 1e-9, "a quarter of the way: the far end")
        XCTAssertEqual(track.values[18], -6, accuracy: 1e-9)
        XCTAssertEqual(track.values[24], 0, accuracy: 1e-9, "so the next round joins on")
    }

    func testALoopTrackRunsToTheFarEndWithoutJumpingBack() throws {
        let motion = Motion.loop(18, turn: 360)
        let track = try XCTUnwrap(motion.tracks.first)
        XCTAssertEqual(track.property, .turn)
        XCTAssertEqual(track.values.count, 2, "an even movement needs only its two ends")
        XCTAssertEqual(track.values[0], -Double.pi, accuracy: 1e-9)
        XCTAssertEqual(track.values[1], Double.pi, accuracy: 1e-9)
    }

    func testAFadingLoopTrackIsGoneAtBothEnds() throws {
        let track = try XCTUnwrap(Motion.loop(2, dy: -30, fade: 1).tracks.last)
        XCTAssertEqual(track.property, .opacity)
        XCTAssertEqual(track.values.count, Motion.samplesPerRound + 1)
        XCTAssertEqual(track.values.first ?? 1, 0, accuracy: 1e-9)
        XCTAssertEqual(track.values.last ?? 1, 0, accuracy: 1e-9)
        XCTAssertEqual(track.values[12], 1, accuracy: 1e-9)
    }

    func testThePhaseBecomesAStartingTime() throws {
        let track = try XCTUnwrap(Motion.sway(4, phase: 0.25, dx: 6).tracks.first)
        XCTAssertEqual(track.timeOffset, 1, accuracy: 1e-9)
        XCTAssertEqual(track.values[0], 0, accuracy: 1e-9, "the values themselves start at the round's start")
        let wrapped = try XCTUnwrap(Motion.sway(4, phase: 2.5, dx: 6).tracks.first)
        XCTAssertEqual(wrapped.timeOffset, 2, accuracy: 1e-9)
    }

    func testPlayingATrackGivesTheSamePlaceAsAskingForTheTime() throws {
        // What Core Animation does with a track: add the offset, wrap to one round, go straight between points.
        func played(_ track: MotionTrack, at time: Double) -> Double {
            let local = (time + track.timeOffset).truncatingRemainder(dividingBy: track.duration) / track.duration
            let place = local * Double(track.values.count - 1)
            let index = min(Int(place), track.values.count - 2)
            return track.values[index] + (track.values[index + 1] - track.values[index]) * (place - Double(index))
        }
        let sway = Motion.sway(3.6, phase: 0.3, dx: 10)
        let swayTrack = try XCTUnwrap(sway.tracks.first)
        let loop = Motion.loop(7, phase: 0.6, dy: 40)
        let loopTrack = try XCTUnwrap(loop.tracks.first)
        for time in stride(from: 0.0, to: 20, by: 0.37) {
            XCTAssertEqual(played(swayTrack, at: time), sway.pose(at: time).dx, accuracy: 0.1, "within a hundredth of 10")
            XCTAssertEqual(played(loopTrack, at: time), loop.pose(at: time).dy, accuracy: 1e-6)
        }
    }

    // MARK: - The drawings

    func testEveryDrawingMoves() {
        for show in ShowCatalog.all {
            let shapes = IllustrationData.shapes(for: show.id)
            XCTAssertTrue(shapes.contains { $0.motion != nil }, "\(show.id) stands still")
        }
    }

    func testNoMovementMakesAnOutlineVanishOrFlipAtAnyMoment() {
        let shapes = ShowCatalog.all.flatMap { IllustrationData.shapes(for: $0.id) }
        for motion in shapes.compactMap(\.motion) {
            XCTAssertGreaterThan(motion.period, 0.3, "nothing may flicker faster than three times a second")
            for step in 0..<40 {
                let pose = motion.pose(at: Double(step) * motion.period / 40)
                XCTAssertGreaterThan(pose.scale, 0)
                XCTAssertGreaterThanOrEqual(pose.opacity, -1e-9)
                XCTAssertLessThanOrEqual(pose.opacity, 1 + 1e-9)
            }
        }
    }
}
