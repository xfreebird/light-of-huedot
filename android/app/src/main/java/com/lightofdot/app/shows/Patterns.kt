package com.lightofdot.app.shows

import com.lightofdot.app.core.DotColor
import com.lightofdot.app.core.Rgb
import com.lightofdot.app.sound.SoundReading
import kotlin.math.PI
import kotlin.math.ceil
import kotlin.math.pow
import kotlin.math.sin
import kotlin.random.Random

/** What one dot (one light) should look like: a colour and a brightness from 0 (off) to 1. */
data class DotState(val color: Rgb, val brightness: Double)

/** Move a dot to [state], taking [transitionMs] to get there. */
data class DotCommand(val state: DotState, val transitionMs: Double)

/**
 * One step of a show. Either single dots change ([dots], keyed by dot index) or every dot gets the same
 * command ([all]). [holdMs] is how long to wait before the next frame at speed 1×; [minHoldMs] is a real-time
 * lower bound that speed cannot shorten, which keeps abrupt flashes below three per second.
 */
data class ShowFrame(
    val dots: Map<Int, DotCommand> = emptyMap(),
    val all: DotCommand? = null,
    val holdMs: Double,
    val minHoldMs: Double = 0.0,
)

/** What a pattern knows when it is asked for the next frame. The engine advances [step] and [elapsedMs]. */
class PatternContext(
    val count: Int,
    val config: ShowConfig,
    val random: Random,
    var step: Int = 0,
    var elapsedMs: Double = 0.0,
) {
    /**
     * The brightness setting changed since the last frame, so the dots no longer show what was sent. A pattern
     * that leaves unchanged dots alone must send them all again.
     */
    var refresh = false

    /** What is being heard right now; the engine sets it before every frame. Only [SoundPattern] reads it. */
    var sound: SoundReading = SoundReading.SILENT
}

interface ShowPattern {
    fun next(ctx: PatternContext): ShowFrame
}

fun patternFor(kind: PatternKind): ShowPattern = when (kind) {
    PatternKind.WAVE -> WavePattern()
    PatternKind.FLICKER -> FlickerPattern()
    PatternKind.LIGHTNING -> LightningPattern()
    PatternKind.CHASE -> ChasePattern()
    PatternKind.BEAT -> BeatPattern()
    PatternKind.SPARKLE -> SparklePattern()
    PatternKind.LAVA -> LavaPattern()
    PatternKind.BREATHE -> BreathePattern()
    PatternKind.TIMELINE -> TimelinePattern()
    PatternKind.SOUND -> SoundPattern()
}

/** A random dot index that differs from [previous] whenever there is more than one dot. */
internal fun pickDifferent(random: Random, count: Int, previous: Int?): Int {
    if (count <= 1) return 0
    if (previous == null || previous !in 0 until count) return random.nextInt(count)
    val pick = random.nextInt(count - 1)
    return if (pick >= previous) pick + 1 else pick
}

private fun introFrame(state: DotState, transitionMs: Double, holdMs: Double) =
    ShowFrame(all = DotCommand(state, transitionMs), holdMs = holdMs)

/**
 * The palette travels across the dots. One dot is updated per step, in turn, and is sent where the wave
 * will be when its turn comes round again, so the lamps glide instead of stepping.
 */
class WavePattern : ShowPattern {
    override fun next(ctx: PatternContext): ShowFrame {
        val c = ctx.config
        if (ctx.step == 0) {
            val opening = DotState(DotColor.samplePalette(c.palette, 0.0), (c.minBrightness + c.maxBrightness) / 2)
            return introFrame(opening, transitionMs = 800.0, holdMs = 900.0)
        }
        val index = (ctx.step - 1) % ctx.count
        val revisitMs = ctx.count * c.stepMs
        val t = ctx.elapsedMs + revisitMs
        val place = index.toDouble() / ctx.count
        val color = DotColor.samplePalette(c.palette, t / c.cycleMs + c.spread * place)
        val swell = 0.5 + 0.5 * sin(2 * PI * (t / c.swellMs + place))
        val brightness = c.minBrightness + (c.maxBrightness - c.minBrightness) * swell
        return ShowFrame(
            dots = mapOf(index to DotCommand(DotState(color, brightness), revisitMs)),
            holdMs = c.stepMs,
        )
    }
}

/** Random dots dip and recover, mostly bright with the odd deep dip, like a fire. */
class FlickerPattern : ShowPattern {
    private var last: Int? = null
    private var colors: MutableList<Rgb> = mutableListOf()

    override fun next(ctx: PatternContext): ShowFrame {
        val c = ctx.config
        if (ctx.step == 0 || colors.size != ctx.count) {
            colors = MutableList(ctx.count) { c.palette[0] }
        }
        if (ctx.step == 0) {
            last = null
            val opening = DotState(c.palette[0], (c.minBrightness + c.maxBrightness) / 2)
            return introFrame(opening, transitionMs = 600.0, holdMs = 700.0)
        }
        val random = ctx.random
        val index = pickDifferent(random, ctx.count, last)
        last = index
        val dip = random.nextDouble()
        val brightness = c.maxBrightness - (c.maxBrightness - c.minBrightness) * dip * dip
        val color = if (random.nextDouble() < 0.4) DotColor.samplePalette(c.palette, random.nextDouble()) else colors[index]
        colors[index] = color
        val transition = 120.0 + random.nextDouble() * 280.0
        return ShowFrame(
            dots = mapOf(index to DotCommand(DotState(color, brightness), transition)),
            holdMs = c.stepMs * (0.6 + random.nextDouble() * 0.9),
        )
    }
}

/** A dim storm sky with slow drifts, broken by strikes: a hard flash, a fade, sometimes a second flicker. */
class LightningPattern : ShowPattern {
    private val pending = ArrayDeque<ShowFrame>()

    override fun next(ctx: PatternContext): ShowFrame {
        val c = ctx.config
        if (ctx.step == 0) {
            pending.clear()
            return introFrame(DotState(c.base, c.baseBrightness), transitionMs = 1_200.0, holdMs = 1_500.0)
        }
        if (pending.isEmpty()) generate(ctx)
        return pending.removeFirst()
    }

    private fun generate(ctx: PatternContext) {
        val c = ctx.config
        val random = ctx.random
        val rest = DotState(c.base, c.baseBrightness)

        if (random.nextDouble() < 0.55) {
            val index = random.nextInt(ctx.count)
            val drift = DotState(c.base, c.baseBrightness * (0.7 + random.nextDouble() * 0.6))
            pending += ShowFrame(
                dots = mapOf(index to DotCommand(drift, 1_800.0)),
                holdMs = 1_200.0 + random.nextDouble() * 2_200.0,
            )
            return
        }

        val everywhere = ctx.count > 1 && random.nextDouble() < 0.2
        val struck = 1 + random.nextInt(minOf(3, ctx.count))
        val targets = (0 until ctx.count).shuffled(random).take(struck)
        val flashColor = c.palette[random.nextInt(c.palette.size)]

        fun frame(state: DotState, transitionMs: Double, holdMs: Double, minHoldMs: Double): ShowFrame {
            val command = DotCommand(state, transitionMs)
            return if (everywhere) {
                ShowFrame(all = command, holdMs = holdMs, minHoldMs = minHoldMs)
            } else {
                ShowFrame(dots = targets.associateWith { command }, holdMs = holdMs, minHoldMs = minHoldMs)
            }
        }

        pending += frame(DotState(flashColor, c.maxBrightness), 0.0, FLASH_HOLD_MS, FLASH_MIN_HOLD_MS)
        pending += frame(rest, 500.0 + random.nextDouble() * 500.0, 450.0, FADE_MIN_HOLD_MS)
        if (random.nextDouble() < 0.4) {
            pending += frame(DotState(flashColor, 0.6 * c.maxBrightness), 0.0, 90.0, FLASH_MIN_HOLD_MS)
            pending += frame(rest, 700.0, 900.0 + random.nextDouble() * 1_500.0, FADE_MIN_HOLD_MS)
        }
    }

    companion object {
        const val FLASH_HOLD_MS = 110.0
        const val FLASH_MIN_HOLD_MS = 90.0
        const val FADE_MIN_HOLD_MS = 320.0
    }
}

/** One bright dot runs to the far end and back; the dot it leaves fades slowly, which draws the tail. */
class ChasePattern : ShowPattern {
    private var previousHead: Int? = null

    override fun next(ctx: PatternContext): ShowFrame {
        val c = ctx.config
        val rest = DotState(c.base, c.baseBrightness)
        if (ctx.step == 0) {
            previousHead = null
            return introFrame(rest, transitionMs = 700.0, holdMs = 800.0)
        }
        val n = ctx.step - 1
        if (ctx.count == 1) {
            val command = if (n % 2 == 0) {
                DotCommand(DotState(DotColor.samplePalette(c.palette, n / 6.0), c.maxBrightness), c.stepMs * 0.4)
            } else {
                DotCommand(rest, c.stepMs * 0.8)
            }
            return ShowFrame(dots = mapOf(0 to command), holdMs = c.stepMs)
        }
        val period = 2 * (ctx.count - 1)
        val p = n % period
        val head = if (p < ctx.count) p else period - p
        val headColor = DotColor.samplePalette(c.palette, n / (ctx.count * 6.0))
        val dots = LinkedHashMap<Int, DotCommand>()
        dots[head] = DotCommand(DotState(headColor, c.maxBrightness), c.stepMs * 0.35)
        val previous = previousHead
        if (previous != null && previous != head) {
            dots[previous] = DotCommand(rest, c.stepMs * 2.5)
        }
        previousHead = head
        return ShowFrame(dots = dots, holdMs = c.stepMs)
    }
}

/** On every beat a different interleaved set of at most four dots jumps to the next palette colour. */
class BeatPattern : ShowPattern {
    override fun next(ctx: PatternContext): ShowFrame {
        val c = ctx.config
        if (ctx.step == 0) {
            return introFrame(DotState(c.palette[0], c.minBrightness), transitionMs = 300.0, holdMs = 500.0)
        }
        val n = ctx.step - 1
        val groupCount = ceil(ctx.count / 4.0).toInt().coerceAtLeast(1)
        val brightness = if (n % 4 == 0) {
            c.maxBrightness
        } else {
            c.minBrightness + (c.maxBrightness - c.minBrightness) * 0.6
        }
        val dots = LinkedHashMap<Int, DotCommand>()
        for (index in 0 until ctx.count) {
            if (index % groupCount != n % groupCount) continue
            val color = c.palette[(n + index) % c.palette.size]
            dots[index] = DotCommand(DotState(color, brightness), 60.0)
        }
        return ShowFrame(dots = dots, holdMs = c.stepMs, minHoldMs = MIN_HOLD_MS)
    }

    companion object {
        const val MIN_HOLD_MS = 350.0
    }
}

/** Single dots light up out of a dark room and fade back; with [ShowConfig.burst], sometimes two at once. */
class SparklePattern : ShowPattern {
    private var lit = false
    private var lastTarget: Int? = null
    private var targets: List<Int> = emptyList()

    override fun next(ctx: PatternContext): ShowFrame {
        val c = ctx.config
        val random = ctx.random
        val rest = DotState(c.base, c.baseBrightness)
        if (ctx.step == 0) {
            lit = false
            lastTarget = null
            targets = emptyList()
            return introFrame(rest, transitionMs = 900.0, holdMs = 1_000.0)
        }
        if (!lit) {
            val target = pickDifferent(random, ctx.count, lastTarget)
            lastTarget = target
            targets = if (c.burst && ctx.count >= 4 && random.nextDouble() < 0.35) {
                listOf(target, (target + 1) % ctx.count)
            } else {
                listOf(target)
            }
            val color = c.palette[random.nextInt(c.palette.size)]
            val brightness = c.minBrightness + (c.maxBrightness - c.minBrightness) * (0.6 + 0.4 * random.nextDouble())
            val command = DotCommand(DotState(color, brightness), c.attackMs)
            lit = true
            return ShowFrame(
                dots = targets.associateWith { command },
                holdMs = c.attackMs + 120.0,
                minHoldMs = IGNITE_MIN_HOLD_MS,
            )
        }
        lit = false
        val command = DotCommand(rest, c.decayMs)
        return ShowFrame(
            dots = targets.associateWith { command },
            holdMs = c.stepMs * (0.5 + random.nextDouble()),
            minHoldMs = FADE_MIN_HOLD_MS,
        )
    }

    companion object {
        const val IGNITE_MIN_HOLD_MS = 150.0
        const val FADE_MIN_HOLD_MS = 200.0
    }
}

/** Each dot wanders to a new random blend of the palette, very slowly, in a shuffled order. */
class LavaPattern : ShowPattern {
    private var order: List<Int> = emptyList()
    private var position = 0

    override fun next(ctx: PatternContext): ShowFrame {
        val c = ctx.config
        val random = ctx.random
        if (ctx.step == 0) {
            order = emptyList()
            position = 0
            val opening = DotState(c.palette[0], (c.minBrightness + c.maxBrightness) / 2)
            return introFrame(opening, transitionMs = 1_000.0, holdMs = 1_100.0)
        }
        if (order.size != ctx.count || position >= ctx.count) {
            order = (0 until ctx.count).shuffled(random)
            position = 0
        }
        val index = order[position]
        position += 1
        val color = DotColor.samplePalette(c.palette, random.nextDouble())
        val brightness = c.minBrightness + (c.maxBrightness - c.minBrightness) * random.nextDouble()
        val transition = (ctx.count * c.stepMs * (0.8 + 0.6 * random.nextDouble())).coerceIn(1_500.0, 12_000.0)
        return ShowFrame(
            dots = mapOf(index to DotCommand(DotState(color, brightness), transition)),
            holdMs = c.stepMs,
        )
    }
}

/** Every dot swells and fades together: a slow inhale, a slower exhale, then the next palette colour. */
class BreathePattern : ShowPattern {
    private var breath = 0
    private var exhaling = false

    override fun next(ctx: PatternContext): ShowFrame {
        val c = ctx.config
        if (ctx.step == 0) {
            breath = 0
            exhaling = false
        }
        val color = c.palette[breath % c.palette.size]
        if (!exhaling) {
            exhaling = true
            return ShowFrame(
                all = DotCommand(DotState(color, c.maxBrightness), c.stepMs),
                holdMs = c.stepMs + 300.0,
            )
        }
        exhaling = false
        breath += 1
        return ShowFrame(
            all = DotCommand(DotState(color, c.minBrightness), c.stepMs * 1.5),
            holdMs = c.stepMs * 1.5 + 300.0,
        )
    }
}

/**
 * Plays the steps of a show made in the editor, one after the other, and starts again after the last. Each
 * step fades the lights to its colours and holds them. A step with one colour goes to every light at once;
 * with several, the colours repeat along the lights. Only lights whose colour actually changes are sent a
 * command, so a step that moves two lights costs two commands however many lights there are. After a change
 * of the brightness setting every light is sent again, because none of them shows what it was sent any more.
 */
class TimelinePattern : ShowPattern {
    /** The colour each dot was last sent, or null before its first command. */
    private var shown: Array<StepColor?> = emptyArray()

    override fun next(ctx: PatternContext): ShowFrame {
        val c = ctx.config
        if (ctx.step == 0 || shown.size != ctx.count || ctx.refresh) shown = arrayOfNulls(ctx.count)
        val steps = c.timeline
        if (steps.isEmpty()) {
            return ShowFrame(all = DotCommand(DotState(c.base, 0.5), 800.0), holdMs = 1_000.0)
        }
        val step = steps[ctx.step % steps.size]
        val minHoldMs = if (step.fadeMs < ABRUPT_FADE_MS) MIN_HOLD_MS else 0.0
        val colors = step.colors
        if (colors.isEmpty()) return ShowFrame(holdMs = step.durationMs, minHoldMs = minHoldMs)

        if (colors.size == 1) {
            val color = colors[0]
            if (shown.all { it == color }) {
                // Every light already shows this: nothing to send, only time to pass.
                return ShowFrame(holdMs = step.durationMs, minHoldMs = minHoldMs)
            }
            shown.fill(color)
            return ShowFrame(
                all = DotCommand(DotState(color.rgb, color.brightness), step.fadeMs),
                holdMs = step.durationMs,
                minHoldMs = minHoldMs,
            )
        }

        val dots = LinkedHashMap<Int, DotCommand>()
        for (index in 0 until ctx.count) {
            val color = colors[index % colors.size]
            if (shown[index] == color) continue
            shown[index] = color
            dots[index] = DotCommand(DotState(color.rgb, color.brightness), step.fadeMs)
        }
        return ShowFrame(dots = dots, holdMs = step.durationMs, minHoldMs = minHoldMs)
    }

    companion object {
        /** A fade shorter than this reads as a jump, so the step is kept long enough not to strobe. */
        const val ABRUPT_FADE_MS = 150.0
        const val MIN_HOLD_MS = 350.0
    }
}

/**
 * The lights follow what is heard: the note sets the colour, the loudness the brightness. One dot is updated
 * per step, in turn, which is as fast as the bridge passes commands on. A dot brightens quickly and dims
 * slowly, so the room answers a sound at once and does not flicker between words.
 */
class SoundPattern : ShowPattern {
    /** The colour of the last clear note. Sounds without a note, and silence, keep it. */
    private var lastHue = 0.0

    /** The brightness each dot was last sent, which decides whether its next change is a rise or a fall. */
    private var shown = DoubleArray(0)

    override fun next(ctx: PatternContext): ShowFrame {
        val c = ctx.config
        if (ctx.step == 0 || shown.size != ctx.count) shown = DoubleArray(ctx.count)
        if (ctx.step == 0) {
            lastHue = 0.0
            return introFrame(DotState(c.palette[0], c.baseBrightness), transitionMs = 600.0, holdMs = 700.0)
        }
        val index = (ctx.step - 1) % ctx.count
        val heard = ctx.sound
        val command = if (heard.level <= 0.0) {
            DotCommand(DotState(DotColor.hsv(lastHue, QUIET_SATURATION, 1.0), c.baseBrightness), QUIET_FADE_MS)
        } else {
            val pitch = heard.pitchHz
            val saturation = if (pitch != null) {
                lastHue = SoundReading.hueOf(pitch)
                0.55 + 0.45 * heard.clarity
            } else {
                NOISE_SATURATION
            }
            val brightness = c.minBrightness + (c.maxBrightness - c.minBrightness) * heard.level.pow(0.6)
            val transition = if (brightness > shown[index]) RISE_MS else FALL_MS
            DotCommand(DotState(DotColor.hsv(lastHue, saturation, 1.0), brightness), transition)
        }
        shown[index] = command.state.brightness
        return ShowFrame(dots = mapOf(index to command), holdMs = c.stepMs, minHoldMs = REVISIT_MS / ctx.count)
    }

    companion object {
        const val RISE_MS = 120.0

        /**
         * A light gets a new target at most this often, so one or two lights on their own still change less
         * than three times a second, however fast the sound is.
         */
        const val REVISIT_MS = 350.0
        const val FALL_MS = 350.0
        const val QUIET_FADE_MS = 600.0
        const val QUIET_SATURATION = 0.6

        /** A sound with no clear note, such as a clap or a hiss, shows as a pale colour. */
        const val NOISE_SATURATION = 0.3
    }
}
