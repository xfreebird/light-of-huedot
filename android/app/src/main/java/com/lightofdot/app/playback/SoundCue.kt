package com.lightofdot.app.playback

import kotlin.math.abs
import kotlin.math.roundToLong

/** The sound a show has (spec/show-sound.md): the name its file had, for showing, and how loud it plays. */
data class ShowSoundInfo(val name: String, val volume: Double = DEFAULT_VOLUME) {
    companion object {
        const val MIN_VOLUME = 0.0
        const val MAX_VOLUME = 1.0
        const val DEFAULT_VOLUME = 1.0
    }
}

/**
 * The one sound to be heard right now, as the player is told. [key] names this playing of it: the same key
 * carries on, another key starts from the beginning.
 */
data class SoundCue(
    val key: String,
    val showId: String,
    /** The place whose show it belongs to. */
    val placeId: String,
    /** The app's own copy of the file. */
    val path: String,
    /** 0..1. */
    val volume: Double,
    /** False while the show is paused: the sound waits where it is. */
    val playing: Boolean,
)

/** How the sound is doing, for the screens. */
data class SoundState(
    /** The show whose sound is loaded, heard or waiting; null when there is none. */
    val showId: String? = null,
    /**
     * Something else took the device's sound for good (another app started to play, or the headphones were
     * pulled out). The show carries on without its sound until the person asks for it again.
     */
    val takenOver: Boolean = false,
    /** A call, or something as short, has the device's sound for a moment. It comes back by itself. */
    val held: Boolean = false,
    /** The shows whose sound could not be played: the copy is gone or damaged. They play silently. */
    val failed: Set<String> = emptySet(),
)

/** The rules about which sound is heard and how it comes and goes. */
object SoundRules {
    /** How long a sound takes to fade in, and to fade out, so that it never clicks. */
    const val FADE_MS = 500L

    /** How far apart the steps of a fade are, when the device keeps up. */
    const val FADE_STEP_MS = 20L

    /**
     * One sound at a time: of the playing places, [sessions], the one whose show was started last among those
     * that have a sound. When that show stops the one before it is the answer again, and its sound comes
     * back from the beginning. A show that listens has no sound of its own; it would hear itself.
     */
    fun owner(sessions: List<PlaceSession>, hasSound: (PlaceSession) -> Boolean): PlaceSession? =
        sessions.filter { !it.config.listens && hasSound(it) }.maxByOrNull { it.order }

    /**
     * How long the way from [from] to [to] takes. The whole way between silence and [full], the sound's own
     * volume, takes [FADE_MS]; a part of the way, as when a fade is turned round half way, takes that part of
     * the time. Where there is no way to go it takes none.
     */
    fun fadeMs(from: Float, to: Float, full: Float): Long {
        val distance = abs(to - from)
        if (distance <= 0f) return 0L
        val share = if (full > 0f) (distance / full).coerceAtMost(1f) else 1f
        return (share * FADE_MS).roundToLong().coerceAtLeast(1L)
    }

    /**
     * The loudness [elapsedMs] into a fade from [from] to [to] that takes [totalMs]: a straight line that
     * ends on [to]. It goes by the time that has passed and not by how often it is asked, so a fade takes as
     * long as it should on a device that is busy, too.
     */
    fun level(from: Float, to: Float, elapsedMs: Long, totalMs: Long): Float {
        if (totalMs <= 0L || elapsedMs >= totalMs) return to
        return from + (to - from) * (elapsedMs.coerceAtLeast(0L).toFloat() / totalMs)
    }
}
