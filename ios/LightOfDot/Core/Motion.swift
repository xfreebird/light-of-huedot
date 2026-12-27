import Foundation

/// How one outline of an illustration moves. Every movement repeats, so a picture can play for ever.
/// The same sums are in `tools/illustrations.py` and in the Android app; keep the three in step.
struct Motion: Equatable, Sendable {
    enum Kind: Sendable {
        /// Back and forth, like a pendulum.
        case sway
        /// From one end to the other, then again from the start.
        case loop
    }

    var kind: Kind
    /// Seconds for one round.
    var period: Double
    /// Where in its round the movement is at time 0, as a part of the round (0...1).
    var phase = 0.0
    /// How far it moves, in canvas units.
    var dx = 0.0
    var dy = 0.0
    /// How far it turns, in degrees.
    var turn = 0.0
    /// How much it grows and shrinks, as a part of its size.
    var grow = 0.0
    /// How much of its opacity it loses at the faint end, 0...1.
    var fade = 0.0
    /// The point it turns and grows around.
    var px = 60.0
    var py = 40.0

    static func sway(
        _ period: Double, phase: Double = 0, dx: Double = 0, dy: Double = 0,
        turn: Double = 0, grow: Double = 0, fade: Double = 0, at px: Double = 60, _ py: Double = 40
    ) -> Motion {
        Motion(kind: .sway, period: period, phase: phase, dx: dx, dy: dy, turn: turn, grow: grow, fade: fade, px: px, py: py)
    }

    static func loop(
        _ period: Double, phase: Double = 0, dx: Double = 0, dy: Double = 0,
        turn: Double = 0, grow: Double = 0, fade: Double = 0, at px: Double = 60, _ py: Double = 40
    ) -> Motion {
        Motion(kind: .loop, period: period, phase: phase, dx: dx, dy: dy, turn: turn, grow: grow, fade: fade, px: px, py: py)
    }

    /// Where the movement has brought its outline, `time` seconds in.
    func pose(at time: Double) -> MotionPose {
        let round = time / max(period, 0.001) + phase
        return pose(through: round - floor(round))
    }

    /// Where the outline is a given part of the way through one round, from 0 at its start to 1 at its
    /// end, whatever the phase. A loop is at its far end at 1; it has not jumped back yet.
    func pose(through part: Double) -> MotionPose {
        switch kind {
        case .sway:
            let w = sin(2 * .pi * part)
            return MotionPose(dx: dx * w, dy: dy * w, degrees: turn * w, scale: 1 + grow * w, opacity: 1 - fade * (0.5 - 0.5 * w))
        case .loop:
            let c = part - 0.5
            // Faintest where the round ends and starts again, so the jump back cannot be seen.
            return MotionPose(dx: dx * c, dy: dy * c, degrees: turn * c, scale: 1 + grow * c, opacity: 1 - fade * (1 - cos(.pi * c)))
        }
    }

    /// The movement as values to play back: for each thing that changes, what it is at evenly spaced
    /// moments of one round. A system that plays such values by itself, like Core Animation, can then
    /// move the outline without the app doing anything per frame.
    var tracks: [MotionTrack] {
        // A loop moves, turns and grows evenly, so its two ends say everything. A curve needs more points.
        let curved = Self.samplesPerRound
        let even = kind == .loop ? 1 : curved
        func track(_ property: MotionTrack.Property, _ steps: Int, _ value: (MotionPose) -> Double) -> MotionTrack {
            MotionTrack(
                property: property,
                values: (0...steps).map { value(pose(through: Double($0) / Double(steps))) },
                duration: max(period, 0.001),
                timeOffset: (phase - floor(phase)) * max(period, 0.001)
            )
        }
        var tracks: [MotionTrack] = []
        if dx != 0 { tracks.append(track(.moveX, even) { $0.dx }) }
        if dy != 0 { tracks.append(track(.moveY, even) { $0.dy }) }
        if turn != 0 { tracks.append(track(.turn, even) { $0.degrees * .pi / 180 }) }
        if grow != 0 { tracks.append(track(.scale, even) { $0.scale }) }
        if fade != 0 { tracks.append(track(.opacity, curved) { $0.opacity }) }
        return tracks
    }

    /// Points per round for a value that follows a curve. Between them the value goes in a straight line,
    /// which at this many points is within a hundredth of the curve.
    static let samplesPerRound = 24
}

/// One changing property of an outline over one round of its movement.
struct MotionTrack: Equatable, Sendable {
    enum Property: String, Sendable {
        case moveX = "transform.translation.x"
        case moveY = "transform.translation.y"
        /// In radians.
        case turn = "transform.rotation.z"
        case scale = "transform.scale"
        case opacity
    }

    let property: Property
    /// Evenly spaced over the round, the first at its start and the last at its end.
    let values: [Double]
    /// Seconds for one round.
    let duration: Double
    /// How far into the round the movement is at time 0, in seconds.
    let timeOffset: Double
}

/// An outline's place at one moment: moved, turned and scaled around the movement's point, and its opacity.
struct MotionPose: Equatable, Sendable {
    var dx: Double
    var dy: Double
    var degrees: Double
    var scale: Double
    var opacity: Double
}
