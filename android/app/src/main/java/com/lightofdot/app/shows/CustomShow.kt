package com.lightofdot.app.shows

import com.lightofdot.app.core.DotColor
import com.lightofdot.app.core.Rgb
import com.lightofdot.app.hue.HueJson
import com.lightofdot.app.l10n.L10n
import org.json.JSONArray
import org.json.JSONException
import kotlin.math.roundToLong

/**
 * One colour in a step of a show made in the editor. [hue] and [saturation] say which colour, [brightness] how
 * much light; all are 0..1 and a brightness of 0 switches the light off.
 */
data class StepColor(val hue: Double, val saturation: Double, val brightness: Double) {
    /** The colour at full strength; the brightness travels separately, as it does to the lamps. */
    val rgb: Rgb get() = DotColor.hsv(hue, saturation, 1.0)

    /** Below this the lamp is switched off, the same threshold the lights themselves are driven with. */
    val isLit: Boolean get() = brightness > 0.001

    fun sanitized(): StepColor = StepColor(unit(hue), unit(saturation), unit(brightness))

    private fun unit(value: Double): Double = if (value.isFinite()) value.coerceIn(0.0, 1.0) else 0.0
}

/**
 * One step of a show made in the editor: the lights fade to [colors] over [fadeMs] and the step lasts
 * [durationMs] in all. One colour goes to every light; several repeat along the lights in order.
 */
data class TimelineStep(val durationMs: Double, val fadeMs: Double, val colors: List<StepColor>) {

    fun sanitized(): TimelineStep {
        val duration = (if (durationMs.isFinite()) durationMs else CustomShow.MIN_DURATION_MS)
            .coerceIn(CustomShow.MIN_DURATION_MS, CustomShow.MAX_DURATION_MS)
        val fade = (if (fadeMs.isFinite()) fadeMs else 0.0).coerceIn(0.0, duration)
        val kept = colors.take(CustomShow.MAX_COLORS).map { it.sanitized() }
        return TimelineStep(duration, fade, kept.ifEmpty { listOf(CustomShow.FALLBACK_COLOR) })
    }

    /**
     * The shortest this step can really last on [count] lights: the bridge takes one light command every
     * 125 ms and one room-wide command a second. A shorter step is stretched when the show plays.
     */
    fun neededMs(count: Int, groupAvailable: Boolean): Double =
        if (colors.size == 1 && groupAvailable && count > 1) {
            ShowEngine.GROUP_INTERVAL_MS
        } else {
            count * ShowEngine.LIGHT_INTERVAL_MS
        }
}

/** A show the user built in the editor: a name and the steps that repeat for as long as it plays. */
data class CustomShow(val id: String, val name: String, val steps: List<TimelineStep>) {

    /** The length of one pass through all the steps. */
    val loopMs: Double get() = steps.sumOf { it.durationMs }

    /** This show with everything brought inside the limits the editor and the engine rely on. */
    fun sanitized(): CustomShow {
        val cleanName = cutName(name.trim()).trim().ifBlank { DEFAULT_NAME }
        val cleanSteps = steps.take(MAX_STEPS).map { it.sanitized() }.ifEmpty { starterSteps() }
        return CustomShow(id, cleanName, cleanSteps)
    }

    /** The show as the engine and the screens know every show. */
    fun toConfig(): ShowConfig {
        val count = steps.size
        val lit = steps.flatMap { it.colors }.filter { it.isLit }.map { it.rgb }.distinct().take(MAX_PALETTE)
        val palette = lit.ifEmpty { listOf(Rgb.White) }
        return ShowConfig(
            id = id,
            name = name,
            tagline = L10n.customTagline(L10n.countSteps(count), formatDuration(loopMs)),
            description = L10n.customDescription(count),
            pattern = PatternKind.TIMELINE,
            palette = palette,
            base = palette.first(),
            intense = count > 1 && steps.any { it.fadeMs < TimelinePattern.ABRUPT_FADE_MS && it.durationMs < 1_000.0 },
            timeline = steps,
            bridge = BridgeShow.of(steps),
        )
    }

    // region Editing: each returns a changed copy; a request that cannot be met returns the show unchanged.

    fun withStep(index: Int, step: TimelineStep): CustomShow {
        if (index !in steps.indices) return this
        return copy(steps = steps.toMutableList().also { it[index] = step })
    }

    /** Puts a copy of step [index] right after it. */
    fun duplicatingStep(index: Int): CustomShow {
        if (index !in steps.indices || steps.size >= MAX_STEPS) return this
        return copy(steps = steps.toMutableList().also { it.add(index + 1, steps[index]) })
    }

    /** Puts a copy of step [index] at the end of the show. */
    fun appendingCopyOfStep(index: Int): CustomShow {
        if (index !in steps.indices || steps.size >= MAX_STEPS) return this
        return copy(steps = steps + steps[index])
    }

    /** Removes step [index]; a show always keeps at least one step. */
    fun removingStep(index: Int): CustomShow {
        if (index !in steps.indices || steps.size <= 1) return this
        return copy(steps = steps.toMutableList().also { it.removeAt(index) })
    }

    /** Swaps step [index] with the one [offset] places away (-1 earlier, +1 later). */
    fun movingStep(index: Int, offset: Int): CustomShow {
        val target = index + offset
        if (index !in steps.indices || target !in steps.indices || offset == 0) return this
        return copy(
            steps = steps.toMutableList().also {
                it[index] = steps[target]
                it[target] = steps[index]
            },
        )
    }

    // endregion

    companion object {
        const val ID_PREFIX = "custom-"
        val DEFAULT_NAME: String get() = L10n.customDefaultName
        const val MAX_NAME_LENGTH = 30
        const val MAX_STEPS = 24
        const val MAX_COLORS = 6
        const val MAX_PALETTE = 6
        const val MIN_DURATION_MS = 300.0
        const val MAX_DURATION_MS = 60_000.0

        /** [text] cut to the longest name the app keeps, and never through the middle of an emoji or the like. */
        fun cutName(text: String): String {
            val cut = text.take(MAX_NAME_LENGTH)
            return if (cut.length < text.length && cut.last().isHighSurrogate()) cut.dropLast(1) else cut
        }

        /** Used when a step arrives with no colour at all: a plain white at a comfortable level. */
        val FALLBACK_COLOR = StepColor(0.0, 0.0, 0.8)

        /** What a new show starts with: amber, rose and violet, four seconds each, gliding for two. */
        fun starterSteps(): List<TimelineStep> = listOf(
            TimelineStep(4_000.0, 2_000.0, listOf(StepColor(0.09, 0.75, 0.9))),
            TimelineStep(4_000.0, 2_000.0, listOf(StepColor(0.95, 0.6, 0.8))),
            TimelineStep(4_000.0, 2_000.0, listOf(StepColor(0.74, 0.7, 0.7))),
        )
    }
}

/**
 * A length of time the way the app shows it: "4 s", "0.3 s", "1.5 s", "0.75 s", and from a minute up
 * "1 min" or "1 min 12 s".
 */
fun formatDuration(ms: Double): String {
    val safe = if (ms.isFinite()) ms.coerceAtLeast(0.0) else 0.0
    val hundredths = (safe / 10.0).roundToLong()
    if (hundredths >= 6_000) {
        val seconds = (safe / 1_000.0).roundToLong()
        val minutes = seconds / 60
        val rest = seconds % 60
        return if (rest == 0L) L10n.durationMinutes(minutes.toInt()) else L10n.durationMinutesSeconds(minutes.toInt(), rest.toInt())
    }
    val whole = hundredths / 100
    val part = hundredths % 100
    return when {
        part == 0L -> L10n.durationSeconds("$whole")
        part % 10 == 0L -> L10n.durationSeconds("$whole.${part / 10}")
        else -> L10n.durationSeconds("$whole.${part.toString().padStart(2, '0')}")
    }
}

/** Writes the user's shows to text and reads them back. Reading forgives: what cannot be read is left out. */
object CustomShowJson {

    fun encode(shows: List<CustomShow>): String = HueJson.encode(
        shows.map { show ->
            linkedMapOf(
                "id" to show.id,
                "name" to show.name,
                "steps" to show.steps.map { step ->
                    linkedMapOf(
                        "durationMs" to step.durationMs,
                        "fadeMs" to step.fadeMs,
                        "colors" to step.colors.map { color ->
                            linkedMapOf("h" to color.hue, "s" to color.saturation, "b" to color.brightness)
                        },
                    )
                },
            )
        },
    )

    fun decode(text: String?): List<CustomShow> {
        if (text.isNullOrBlank()) return emptyList()
        val items = try {
            JSONArray(text)
        } catch (e: JSONException) {
            return emptyList()
        }
        val shows = ArrayList<CustomShow>()
        for (i in 0 until items.length()) {
            val item = items.optJSONObject(i) ?: continue
            val id = item.optString("id")
            if (!id.startsWith(CustomShow.ID_PREFIX) || shows.any { it.id == id }) continue
            val steps = ArrayList<TimelineStep>()
            val stepItems = item.optJSONArray("steps")
            for (s in 0 until (stepItems?.length() ?: 0)) {
                val stepItem = stepItems?.optJSONObject(s) ?: continue
                val duration = stepItem.optDouble("durationMs")
                if (duration.isNaN()) continue
                val colors = ArrayList<StepColor>()
                val colorItems = stepItem.optJSONArray("colors")
                for (c in 0 until (colorItems?.length() ?: 0)) {
                    val colorItem = colorItems?.optJSONObject(c) ?: continue
                    val hue = colorItem.optDouble("h")
                    val saturation = colorItem.optDouble("s")
                    val brightness = colorItem.optDouble("b")
                    if (hue.isNaN() || saturation.isNaN() || brightness.isNaN()) continue
                    colors += StepColor(hue, saturation, brightness)
                }
                steps += TimelineStep(duration, stepItem.optDouble("fadeMs", 0.0), colors)
            }
            shows += CustomShow(id, if (item.isNull("name")) "" else item.optString("name"), steps).sanitized()
        }
        return shows
    }
}
