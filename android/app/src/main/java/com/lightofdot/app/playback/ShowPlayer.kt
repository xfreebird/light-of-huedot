package com.lightofdot.app.playback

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

    /** Nothing was started. [reason] is what the app would show the user, when it has something to show. */
    data class Failed(val reason: String?) : PlayOutcome
}

/**
 * What the notification, the launcher shortcuts and assistants can do with shows. The app's view model is the
 * one that really plays; [StoredShows] answers while none of the app's screens exists.
 */
interface ShowPlayer {
    /** Every show there is: the built-in ones, then the user's own. */
    val shows: List<ShowConfig>

    /** The show that is playing, or null. */
    val nowPlaying: NowPlaying?

    /** The brightness setting of a show, 0.1..1. */
    fun brightnessOf(showId: String): Double

    /** Changes the brightness setting of a show, at once if it is playing, and remembers it. */
    fun changeBrightness(showId: String, brightness: Double)

    /** Starts the show [showId], which must be one of [shows], and reports how that went. */
    suspend fun play(showId: String): PlayOutcome

    /** Stops the show that is playing, as the Stop button does. Returns false when none was. */
    fun stop(): Boolean
}
