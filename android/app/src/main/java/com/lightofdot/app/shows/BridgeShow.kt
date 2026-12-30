package com.lightofdot.app.shows

import com.lightofdot.app.core.DotColor
import com.lightofdot.app.core.Rgb
import kotlin.math.floor
import kotlin.math.log2
import kotlin.math.pow

/** One colour a bridge is given for a show: [hue] 0…360, [saturation] and [brightness] 0…1. */
data class BridgeColour(val hue: Double, val saturation: Double, val brightness: Double) {
    /** The colour at full strength; the brightness travels separately, as it does to the lamps. */
    val rgb: Rgb get() = DotColor.hsv(hue / 360.0, saturation, 1.0)
}

/**
 * What a bridge is given for a show, so that it can carry the show on by itself when the app cannot go on
 * (spec/on-the-bridge.md, section 3): the show's colours, nine at most, and a pace from 0.05 to 1. A bridge
 * cannot follow the steps of a show; on the bridge a show is its colours, drifting at its pace.
 *
 * The built-in shows carry theirs in the catalogue, the same values as `spec/bridge-shows.json`. A show made
 * in the editor gets them from its steps, by [of]; `spec/on-the-bridge-vectors.json` has cases every app runs.
 */
data class BridgeShow(val colours: List<BridgeColour>, val speed: Double) {

    /** The brightness every light starts from, and the one brightness of the scene: the mean of the colours'. */
    val meanBrightness: Double get() = colours.sumOf { it.brightness } / colours.size

    /**
     * The `speed` of the scene; [speed] is the show's pace. Lights that drift at less than about 0.65 seem to
     * stand still, so the paces are spread over what is left: a calm show still moves slower than a lively one.
     */
    val sceneSpeed: Double get() = thousandth(0.65 + 0.35 * speed.coerceIn(MIN_SPEED, MAX_SPEED).pow(1.5))

    /**
     * This with the show's own settings: its speed setting multiplies the pace, which stays between 0.05 and
     * 1, and its brightness setting multiplies every brightness.
     */
    fun tunedBy(tuning: ShowTuning): BridgeShow = BridgeShow(
        colours = colours.map { it.copy(brightness = (it.brightness * tuning.brightness).coerceIn(0.0, 1.0)) },
        speed = thousandth((speed * tuning.speed).coerceIn(MIN_SPEED, MAX_SPEED)),
    )

    companion object {
        const val MOST_COLOURS = 9
        const val MIN_SPEED = 0.05
        const val MAX_SPEED = 1.0

        /** What a show without a single lit colour is given: a plain white at half brightness. */
        private val NOTHING_LIT = BridgeColour(0.0, 0.0, 0.5)

        /** What the bridge is given for a show made in the editor, from a link or from the community gallery. */
        fun of(steps: List<TimelineStep>): BridgeShow = BridgeShow(coloursOf(steps), speedOf(steps))

        /**
         * The colours of the steps in the order they first appear, a colour counting as the same when hue,
         * saturation and brightness all round to the same hundredth. A light that is off in a step adds no
         * colour. Of more than nine, nine are taken evenly spread over the list, the first and the last
         * included.
         */
        fun coloursOf(steps: List<TimelineStep>): List<BridgeColour> {
            val seen = HashSet<Triple<Long, Long, Long>>()
            val found = ArrayList<BridgeColour>()
            for (step in steps) {
                for (colour in step.colors) {
                    val h = unit(colour.hue)
                    val s = unit(colour.saturation)
                    val b = unit(colour.brightness)
                    // A light that is off in this step: nothing to drift to.
                    if (b <= 0.001) continue
                    if (seen.add(Triple(hundredth(h), hundredth(s), hundredth(b)))) {
                        found += BridgeColour(rounded(h * 360.0, 10.0), thousandth(s), thousandth(b))
                    }
                }
            }
            if (found.isEmpty()) return listOf(NOTHING_LIT)
            if (found.size <= MOST_COLOURS) return found
            val last = found.size - 1
            return List(MOST_COLOURS) { i -> found[floor(i * last / (MOST_COLOURS - 1.0) + 0.5).toInt()] }
        }

        /**
         * The pace, from the mean length of a step, `s` seconds: `clamp(1 − log2(s) / 5, 0.05, 1)`. One second
         * or less is 1, four seconds 0.6, thirty seconds 0.05. [setting] is the show's own speed setting.
         */
        fun speedOf(steps: List<TimelineStep>, setting: Double = 1.0): Double {
            if (steps.isEmpty()) return MAX_SPEED
            val mean = steps.sumOf { it.durationMs } / steps.size / 1_000.0
            val speed = if (mean > 0.0) (1 - log2(mean) / 5).coerceIn(MIN_SPEED, MAX_SPEED) else MAX_SPEED
            return thousandth((speed * setting).coerceIn(MIN_SPEED, MAX_SPEED))
        }

        /** Rounds half up, the same in every language. */
        internal fun hundredth(value: Double): Long = floor(value * 100 + 0.5).toLong()

        private fun unit(value: Double): Double = if (value.isFinite()) value.coerceIn(0.0, 1.0) else 0.0

        private fun rounded(value: Double, by: Double): Double = floor(value * by + 0.5) / by

        private fun thousandth(value: Double): Double = rounded(value, 1_000.0)
    }
}
