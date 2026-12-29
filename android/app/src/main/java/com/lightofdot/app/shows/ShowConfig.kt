package com.lightofdot.app.shows

import com.lightofdot.app.core.Rgb

/**
 * The algorithms a show can be built from. The built-in shows are configurations of the first eight and of
 * [SOUND], which follows what the microphone hears; [TIMELINE] plays the steps of a show the user made in the
 * editor.
 */
enum class PatternKind { WAVE, FLICKER, LIGHTNING, CHASE, BEAT, SPARKLE, LAVA, BREATHE, TIMELINE, SOUND }

/**
 * One light show: a pattern plus the numbers that shape it. All times are show-time milliseconds at
 * speed 1×; brightness values are 0..1.
 */
data class ShowConfig(
    val id: String,
    val name: String,
    val tagline: String,
    val description: String,
    val pattern: PatternKind,
    val palette: List<Rgb>,
    /** Resting colour of the room for patterns that light single dots (chase, sparkle, lightning). */
    val base: Rgb = Rgb.Black,
    val baseBrightness: Double = 0.05,
    val minBrightness: Double = 0.5,
    val maxBrightness: Double = 1.0,
    /** Time between steps; for breathe, the length of one inhale. */
    val stepMs: Double = 400.0,
    /** Wave: time for the palette to travel once through a dot. */
    val cycleMs: Double = 30_000.0,
    /** Wave: how much of the palette is spread across the dots at one moment (1 = all of it). */
    val spread: Double = 0.5,
    /** Wave: period of the brightness swell. */
    val swellMs: Double = 10_000.0,
    /** Sparkle: fade-in and fade-out times of one sparkle. */
    val attackMs: Double = 100.0,
    val decayMs: Double = 1_200.0,
    /** Sparkle: sometimes light two neighbouring dots at once. */
    val burst: Boolean = false,
    /** The show has abrupt flashes; the app says so before it is played. */
    val intense: Boolean = false,
    /** Timeline: the steps of a show made in the editor, played in order and repeated. */
    val timeline: List<TimelineStep> = emptyList(),
    /**
     * What a bridge is given to carry the show on by itself (spec/on-the-bridge.md). Null for a show that
     * cannot be carried on: the one that follows sound.
     */
    val bridge: BridgeShow? = null,
) {
    /** True for a show the user made, false for a built-in one. */
    val isCustom: Boolean get() = id.startsWith(CustomShow.ID_PREFIX)

    /** True for a show that follows what the microphone hears, so it can only play while the app is on screen. */
    val listens: Boolean get() = pattern == PatternKind.SOUND
}

/** What the user can adjust per show. */
data class ShowTuning(val speed: Double = DEFAULT_SPEED, val brightness: Double = DEFAULT_BRIGHTNESS) {
    companion object {
        const val MIN_SPEED = 0.25
        const val MAX_SPEED = 2.0
        const val DEFAULT_SPEED = 1.0
        const val MIN_BRIGHTNESS = 0.1
        const val MAX_BRIGHTNESS = 1.0
        const val DEFAULT_BRIGHTNESS = 1.0
    }
}
