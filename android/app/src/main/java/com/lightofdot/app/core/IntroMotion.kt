package com.lightofdot.app.core

import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.pow
import kotlin.math.sin

/**
 * Where everything in the intro is at a given moment (spec/intro.md). The reference is `tools/intro.py`, and
 * the tests compare this with the moments in `spec/intro-vectors.json`. Nothing here draws.
 *
 * @param calm true when animations are switched off on the device: nothing moves, the scene fades in at rest.
 */
class IntroMotion(val calm: Boolean = false) {

    /** One small sphere of the scene. */
    class Orb(
        val name: String,
        /** Where it rests on the ring, in degrees: 0 on the right, counter-clockwise, the lower half near. */
        val restAngle: Double,
        /** Its radius at the ring's own distance. */
        val radius: Double,
        val red: Int, val green: Int, val blue: Int,
    )

    /** One small sphere at a moment: where it is, how near, how large with the depth applied, how visible. */
    class Placed(val orb: Orb, val x: Double, val y: Double, val near: Double, val radius: Double, val opacity: Double)

    /** How long the intro is before it may give way to the first screen, and how long it takes to fade. */
    val length: Double get() = if (calm) 1.0 else 2.2
    val leave: Double get() = if (calm) 0.25 else 0.35

    fun sphereScale(t: Double): Double = if (calm) 1.0 else 0.55 + 0.45 * easeOutBack(t / 0.60)
    fun sphereOpacity(t: Double): Double = if (calm) calmOpacity(t) else clamp(t / 0.25)

    /** How strong the sphere's light is. After the intro it breathes for as long as the app is not ready. */
    fun glow(t: Double): Double {
        val breath = if (t > length) 1 + 0.06 * sin(2 * PI * (t - length) / 2.4) else 1.0
        return (if (calm) calmOpacity(t) else smooth((t - 0.10) / 0.70)) * breath
    }

    fun ringOpacity(t: Double): Double = if (calm) calmOpacity(t) else smooth((t - 0.30) / 0.50)

    /** The angle of small sphere [index] on the ring, in degrees. */
    fun orbAngle(index: Int, t: Double): Double {
        val rest = ORBS[index].restAngle
        if (calm) return rest
        val start = orbStart(index)
        val left = 1 - easeOutCubic((t - start) / (1.70 - start))
        return rest - left * (420 + 30 * index)
    }

    fun orbOpacity(index: Int, t: Double): Double =
        if (calm) calmOpacity(t) else clamp((t - orbStart(index)) / 0.25)

    fun nameOpacity(t: Double): Double = if (calm) calmOpacity(t) else smooth((t - 1.05) / 0.50)

    /** How far below its place the name still is, in units of the stage's height. */
    fun nameRise(t: Double): Double = if (calm) 0.0 else 0.03 * (1 - nameOpacity(t))

    /** The small spheres at [t], the farthest first: the order to draw them in, around the big sphere. */
    fun placed(t: Double): List<Placed> = ORBS.indices.map { index ->
        val orb = ORBS[index]
        val point = onRing(orbAngle(index, t))
        Placed(orb, point.x, point.y, point.near, orb.radius * (1 + DEPTH * point.near), orbOpacity(index, t))
    }.sortedBy { it.near }

    /** A point of the ring, and how near it is: 1 nearest, -1 farthest. */
    class RingPoint(val x: Double, val y: Double, val near: Double)

    companion object {
        // The scene, in units of the stage's height from its middle, y upwards.
        const val SPHERE_RADIUS = 0.212
        const val RING_ACROSS = 0.405
        const val RING_ALONG = 0.128
        const val RING_ROLL_DEGREES = -16.0
        const val DEPTH = 0.30

        /** How much of the stage the scene takes, so that the light around the spheres has room. */
        const val STAGE_SCALE = 0.86

        /** In the order they set off. */
        val ORBS = listOf(
            Orb("blue", 300.0, 0.040, 41, 121, 255),
            Orb("red", 212.0, 0.035, 255, 45, 85),
            Orb("violet", 38.0, 0.036, 140, 92, 255),
            Orb("green", 148.0, 0.034, 0, 230, 150),
        )

        fun clamp(u: Double): Double = u.coerceIn(0.0, 1.0)
        fun smooth(u: Double): Double = clamp(u).let { it * it * (3 - 2 * it) }
        fun easeOutCubic(u: Double): Double = 1 - (1 - clamp(u)).pow(3)
        fun easeOutBack(u: Double): Double {
            val c1 = 1.70158
            val c3 = c1 + 1
            val v = clamp(u) - 1
            return 1 + c3 * v.pow(3) + c1 * v.pow(2)
        }

        /** The fade of the whole scene when nothing moves. */
        fun calmOpacity(t: Double): Double = smooth(t / 0.40)

        fun orbStart(index: Int): Double = 0.25 + 0.09 * index

        fun onRing(degrees: Double): RingPoint {
            val angle = degrees * PI / 180
            val roll = RING_ROLL_DEGREES * PI / 180
            val x = RING_ACROSS * cos(angle)
            val y = RING_ALONG * sin(angle)
            return RingPoint(x * cos(roll) - y * sin(roll), x * sin(roll) + y * cos(roll), -sin(angle))
        }
    }
}
