import Foundation

/// Where everything in the intro is at a given moment (spec/intro.md). The reference is `tools/intro.py`,
/// and the tests compare this with the moments in `spec/intro-vectors.json`. Nothing here draws.
struct IntroMotion {
    /// True when the system asks for less motion: nothing moves, the scene fades in at rest.
    var calm = false

    // The scene, in units of the stage's height from its middle, y upwards.
    static let sphereRadius = 0.212
    static let ringAcross = 0.405
    static let ringAlong = 0.128
    static let ringRoll = -16.0 * Double.pi / 180
    static let depth = 0.30
    /// How much of the stage the scene takes, so that the light around the spheres has room.
    static let stageScale = 0.86

    struct Orb {
        let name: String
        /// Where it rests on the ring, in degrees: 0 on the right, counter-clockwise, the lower half near.
        let restAngle: Double
        /// Its radius at the ring's own distance.
        let radius: Double
        let red: Double, green: Double, blue: Double
    }

    /// In the order they set off.
    static let orbs = [
        Orb(name: "blue", restAngle: 300, radius: 0.040, red: 41, green: 121, blue: 255),
        Orb(name: "red", restAngle: 212, radius: 0.035, red: 255, green: 45, blue: 85),
        Orb(name: "violet", restAngle: 38, radius: 0.036, red: 140, green: 92, blue: 255),
        Orb(name: "green", restAngle: 148, radius: 0.034, red: 0, green: 230, blue: 150),
    ]

    /// How long the intro is before it may give way to the first screen, and how long it takes to fade.
    var length: Double { calm ? 1.0 : 2.2 }
    var leave: Double { calm ? 0.25 : 0.35 }

    static func clamp(_ u: Double) -> Double { min(max(u, 0), 1) }
    static func smooth(_ u: Double) -> Double { let u = clamp(u); return u * u * (3 - 2 * u) }
    static func easeOutCubic(_ u: Double) -> Double { 1 - pow(1 - clamp(u), 3) }
    static func easeOutBack(_ u: Double) -> Double {
        let u = clamp(u), c1 = 1.70158, c3 = c1 + 1
        return 1 + c3 * pow(u - 1, 3) + c1 * pow(u - 1, 2)
    }

    /// The fade of the whole scene when nothing moves.
    static func calmOpacity(_ t: Double) -> Double { smooth(t / 0.40) }

    func sphereScale(_ t: Double) -> Double { calm ? 1 : 0.55 + 0.45 * Self.easeOutBack(t / 0.60) }
    func sphereOpacity(_ t: Double) -> Double { calm ? Self.calmOpacity(t) : Self.clamp(t / 0.25) }

    /// How strong the sphere's light is. After the intro it breathes for as long as the app is not ready.
    func glow(_ t: Double) -> Double {
        let breath = t > length ? 1 + 0.06 * sin(2 * Double.pi * (t - length) / 2.4) : 1
        return (calm ? Self.calmOpacity(t) : Self.smooth((t - 0.10) / 0.70)) * breath
    }

    func ringOpacity(_ t: Double) -> Double { calm ? Self.calmOpacity(t) : Self.smooth((t - 0.30) / 0.50) }

    static func orbStart(_ index: Int) -> Double { 0.25 + 0.09 * Double(index) }

    /// The angle of small sphere `index` on the ring, in degrees.
    func orbAngle(_ index: Int, _ t: Double) -> Double {
        let rest = Self.orbs[index].restAngle
        guard !calm else { return rest }
        let start = Self.orbStart(index)
        let left = 1 - Self.easeOutCubic((t - start) / (1.70 - start))
        return rest - left * (420 + 30 * Double(index))
    }

    func orbOpacity(_ index: Int, _ t: Double) -> Double {
        calm ? Self.calmOpacity(t) : Self.clamp((t - Self.orbStart(index)) / 0.25)
    }

    func nameOpacity(_ t: Double) -> Double { calm ? Self.calmOpacity(t) : Self.smooth((t - 1.05) / 0.50) }
    /// How far below its place the name still is, in units of the stage's height.
    func nameRise(_ t: Double) -> Double { calm ? 0 : 0.03 * (1 - nameOpacity(t)) }

    /// A point of the ring, and how near it is: 1 nearest, -1 farthest.
    static func onRing(_ degrees: Double) -> (x: Double, y: Double, near: Double) {
        let angle = degrees * Double.pi / 180
        let x = ringAcross * cos(angle), y = ringAlong * sin(angle)
        return (x * cos(ringRoll) - y * sin(ringRoll), x * sin(ringRoll) + y * cos(ringRoll), -sin(angle))
    }

    /// One small sphere at a moment: where it is, how near, how large with the depth applied, how visible.
    struct Placed {
        let orb: Orb
        let x: Double, y: Double, near: Double, radius: Double, opacity: Double
    }

    /// The small spheres at `t`, the farthest first: the order to draw them in, around the big sphere.
    func placed(_ t: Double) -> [Placed] {
        Self.orbs.indices.map { index in
            let orb = Self.orbs[index]
            let point = Self.onRing(orbAngle(index, t))
            return Placed(orb: orb, x: point.x, y: point.y, near: point.near,
                          radius: orb.radius * (1 + Self.depth * point.near), opacity: orbOpacity(index, t))
        }
        .sorted { $0.near < $1.near }
    }
}
