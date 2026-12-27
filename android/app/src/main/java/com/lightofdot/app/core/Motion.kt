package com.lightofdot.app.core

import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.floor
import kotlin.math.sin

/**
 * How one outline of an illustration moves. Every movement repeats, so a picture can play for ever.
 * The same sums are in `tools/illustrations.py` and in the iOS app; keep the three in step.
 *
 * @property period seconds for one round
 * @property phase where in its round the movement is at time 0, as a part of the round (0..1)
 * @property dx how far it moves, in canvas units
 * @property turn how far it turns, in degrees
 * @property grow how much it grows and shrinks, as a part of its size
 * @property fade how much of its opacity it loses at the faint end, 0..1
 * @property px the point it turns and grows around
 */
data class Motion(
    val kind: Kind,
    val period: Float,
    val phase: Float = 0f,
    val dx: Float = 0f,
    val dy: Float = 0f,
    val turn: Float = 0f,
    val grow: Float = 0f,
    val fade: Float = 0f,
    val px: Float = 60f,
    val py: Float = 40f,
) {
    enum class Kind {
        /** Back and forth, like a pendulum. */
        SWAY,

        /** From one end to the other, then again from the start. */
        LOOP,
    }

    /** Where the movement has brought its outline, [time] seconds in. */
    fun poseAt(time: Double): MotionPose {
        val round = time / period.coerceAtLeast(0.001f) + phase
        return when (kind) {
            Kind.SWAY -> {
                val w = sin(2 * PI * round)
                MotionPose(
                    dx = (dx * w).toFloat(),
                    dy = (dy * w).toFloat(),
                    degrees = (turn * w).toFloat(),
                    scale = (1 + grow * w).toFloat(),
                    opacity = (1 - fade * (0.5 - 0.5 * w)).toFloat(),
                )
            }
            Kind.LOOP -> {
                val c = round - floor(round) - 0.5
                MotionPose(
                    dx = (dx * c).toFloat(),
                    dy = (dy * c).toFloat(),
                    degrees = (turn * c).toFloat(),
                    scale = (1 + grow * c).toFloat(),
                    // Faintest where the round ends and starts again, so the jump back cannot be seen.
                    opacity = (1 - fade * (1 - cos(PI * c))).toFloat(),
                )
            }
        }
    }

    companion object {
        fun sway(
            period: Float, phase: Float = 0f, dx: Float = 0f, dy: Float = 0f,
            turn: Float = 0f, grow: Float = 0f, fade: Float = 0f, px: Float = 60f, py: Float = 40f,
        ) = Motion(Kind.SWAY, period, phase, dx, dy, turn, grow, fade, px, py)

        fun loop(
            period: Float, phase: Float = 0f, dx: Float = 0f, dy: Float = 0f,
            turn: Float = 0f, grow: Float = 0f, fade: Float = 0f, px: Float = 60f, py: Float = 40f,
        ) = Motion(Kind.LOOP, period, phase, dx, dy, turn, grow, fade, px, py)
    }
}

/** An outline's place at one moment: moved, turned and scaled around the movement's point, and its opacity. */
data class MotionPose(val dx: Float, val dy: Float, val degrees: Float, val scale: Float, val opacity: Float)

/** A movement with a round shorter than this is quick: it needs more pictures a second to look smooth. */
const val QUICK_ROUND_SECONDS = 2f

/**
 * How many pictures a second a drawing with these movements needs. Slow drifting looks the same at 20 as
 * at 60, because each step is a fraction of a pixel; only quick movement, like a beat, is given 30.
 */
fun framesPerSecondFor(motions: List<Motion>): Int =
    if (motions.any { it.period < QUICK_ROUND_SECONDS }) 30 else 20

