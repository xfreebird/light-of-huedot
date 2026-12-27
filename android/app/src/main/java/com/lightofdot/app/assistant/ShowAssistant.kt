package com.lightofdot.app.assistant

import com.lightofdot.app.playback.NowPlaying
import com.lightofdot.app.playback.PlayOutcome
import com.lightofdot.app.playback.ShowPlayer
import com.lightofdot.app.shows.ShowConfig
import com.lightofdot.app.shows.ShowTuning
import kotlin.math.roundToInt

/** An assistant named a show that does not exist. */
class UnknownShowException(message: String) : Exception(message)

/**
 * What an assistant can ask of the app, answered in plain values. [BaseShowAppFunctionService] hands these to
 * the system; keeping the decisions here keeps them testable without a device.
 *
 * The sentences are written for the assistant's model, which puts them in its own words for the user. They say
 * plainly when nothing happened, so the model never reports lights that are not on.
 */
class ShowAssistant(private val player: ShowPlayer) {

    data class PlayAnswer(val started: Boolean, val message: String, val needsApp: Boolean)

    data class StopAnswer(val stopped: Boolean, val message: String)

    data class BrightnessAnswer(val show: ShowConfig, val percent: Int, val appliedNow: Boolean)

    fun shows(): List<ShowConfig> = player.shows

    fun nowPlaying(): NowPlaying? = player.nowPlaying

    fun brightnessPercent(showId: String): Int = (player.brightnessOf(showId) * 100).roundToInt()

    /** The show an assistant means by [showId]: its id, or failing that its name, in any letter case. */
    fun find(showId: String): ShowConfig {
        val wanted = showId.trim()
        val all = player.shows
        return all.firstOrNull { it.id == wanted }
            ?: all.firstOrNull { it.id.equals(wanted, ignoreCase = true) }
            ?: all.firstOrNull { it.name.equals(wanted, ignoreCase = true) }
            ?: throw UnknownShowException("There is no show with the id \"$wanted\". listShows returns the ids.")
    }

    suspend fun play(showId: String): PlayAnswer {
        val show = find(showId)
        return when (val outcome = player.play(show.id)) {
            PlayOutcome.Started -> PlayAnswer(started = true, message = started(show), needsApp = false)
            PlayOutcome.NeedsAppOnScreen -> PlayAnswer(
                started = false,
                message = if (show.listens) {
                    "${show.name} was not started. It follows sound from the microphone, which $APP only " +
                        "uses while it is open on screen. Launch openApp to open it and start ${show.name}."
                } else {
                    "${show.name} was not started. $APP sends a show from this device while it runs, so it " +
                        "has to be open on screen to start one. Launch openApp to open it and start ${show.name}."
                },
                needsApp = true,
            )
            PlayOutcome.NeedsMicrophone -> PlayAnswer(
                started = false,
                message = "${show.name} was not started, because $APP is not allowed to use the microphone " +
                    "yet. Launch openApp to open the show, where the user is asked to allow it.",
                needsApp = true,
            )
            PlayOutcome.NotSetUp -> PlayAnswer(
                started = false,
                message = "${show.name} was not started, because $APP is not connected to a Hue Bridge yet. " +
                    "The user has to open the app and connect it first.",
                needsApp = false,
            )
            is PlayOutcome.Failed -> PlayAnswer(
                started = false,
                message = "${show.name} was not started. " + (outcome.reason ?: "The app could not start it."),
                needsApp = false,
            )
        }
    }

    private fun started(show: ShowConfig): String {
        val playing = player.nowPlaying
        val room = playing?.roomName
        return when {
            playing == null -> "${show.name} is now playing."
            // Demo mode plays on the app's screen only. Saying so keeps the model from promising lit lamps.
            room == null -> "${show.name} is now playing in the app's demo mode, on the screen only. " +
                "No lights are connected, so no lights changed."
            else -> "${show.name} is now playing in $room on ${lights(playing.lightCount)}."
        }
    }

    fun stop(): StopAnswer =
        if (player.stop()) {
            StopAnswer(stopped = true, message = "The show was stopped.")
        } else {
            StopAnswer(stopped = false, message = "No show was playing.")
        }

    /**
     * Sets the brightness of the show [showId], or of the show that is playing when none is named. The new
     * setting is kept for the next time the show plays.
     */
    fun setBrightness(percent: Int, showId: String?): BrightnessAnswer {
        require(percent in MIN_PERCENT..MAX_PERCENT) {
            "percent has to be a whole number from $MIN_PERCENT to $MAX_PERCENT, but was $percent."
        }
        val playingId = player.nowPlaying?.showId
        val show = when {
            !showId.isNullOrBlank() -> find(showId)
            playingId != null -> find(playingId)
            else -> throw IllegalArgumentException(
                "No show is playing. Pass showId to set the brightness that show has the next time it plays.",
            )
        }
        player.changeBrightness(show.id, percent / 100.0)
        return BrightnessAnswer(show = show, percent = percent, appliedNow = show.id == playingId)
    }

    companion object {
        const val APP = "Light of Huedot"
        val MIN_PERCENT = (ShowTuning.MIN_BRIGHTNESS * 100).roundToInt()
        val MAX_PERCENT = (ShowTuning.MAX_BRIGHTNESS * 100).roundToInt()

        private fun lights(count: Int): String = if (count == 1) "1 light" else "$count lights"
    }
}
