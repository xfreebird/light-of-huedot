package com.lightofdot.app.playback

import com.lightofdot.app.hue.GroupKind
import com.lightofdot.app.shows.ShowConfig

/** How an attempt to play a show ended. */
sealed interface PlayOutcome {
    data object Started : PlayOutcome

    /** Nothing was started: a show can only be started, and Live Sound can only run, with the app on screen. */
    data object NeedsAppOnScreen : PlayOutcome

    /** Nothing was started: the show listens, and the user has not allowed the microphone yet. */
    data object NeedsMicrophone : PlayOutcome

    /** Nothing was started: the app has no Hue Bridge yet and is not in demo mode. */
    data object NotSetUp : PlayOutcome

    /** Nothing was started: the place that was named is not one the bridge has. No other place is used instead. */
    data object NoSuchPlace : PlayOutcome

    /** Nothing was started. [reason] is what the app would show the user, when it has something to show. */
    data class Failed(val reason: String?) : PlayOutcome
}

/** A room, a zone or the whole home, as assistants and shortcuts are told about it. */
data class PlaceInfo(
    val id: String,
    val name: String,
    val kind: GroupKind,
    val lightCount: Int,
    /** True for the place the app's screens act on, which is where a show plays when no place is named. */
    val current: Boolean,
)

/** The place meant by [place]: its id, or its name in any letter case. Null when there is none. */
fun List<PlaceInfo>.named(place: String): PlaceInfo? {
    val wanted = place.trim()
    return firstOrNull { it.id == wanted } ?: firstOrNull { it.name.equals(wanted, ignoreCase = true) }
}

/**
 * What the notification, the launcher shortcuts and assistants can do with shows. The app's view model is the
 * one that really plays; [StoredShows] answers while none of the app's screens exists.
 *
 * A request acts on the current place unless it names one, by its id or by its name (spec/rooms.md). A place
 * that is named and is not there is refused: nothing is done in another place instead.
 */
interface ShowPlayer {
    /** Every show there is: the built-in ones, then the user's own. */
    val shows: List<ShowConfig>

    /** Where a show can play. Empty while the app has no screen: the bridge has not been asked yet. */
    val places: List<PlaceInfo>

    /** The places that are playing, each with its show, in the order they were started. */
    val playing: List<NowPlaying>

    /** The brightness setting of a show, 0.1..1. */
    fun brightnessOf(showId: String): Double

    /** Changes the brightness setting of a show, at once wherever it is playing, and remembers it. */
    fun changeBrightness(showId: String, brightness: Double)

    /**
     * Starts the show [showId], which must be one of [shows], in the place [place] or, without one, in the
     * current place, and reports how that went.
     */
    suspend fun play(showId: String, place: String? = null): PlayOutcome

    /**
     * Stops the show of the place [place] or, without one, every show, as the Stop button does. Returns how
     * many shows were stopped, or null when [place] names a place that is not there.
     */
    fun stop(place: String? = null): Int?
}
