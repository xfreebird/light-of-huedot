package com.lightofdot.app.assistant

import com.lightofdot.app.playback.NowPlaying
import com.lightofdot.app.playback.PlaceFound
import com.lightofdot.app.playback.PlaceInfo
import com.lightofdot.app.playback.PlayOutcome
import com.lightofdot.app.playback.ShowPlayer
import com.lightofdot.app.playback.find
import com.lightofdot.app.playback.named
import com.lightofdot.app.shows.ShowConfig
import com.lightofdot.app.shows.ShowTuning
import kotlin.math.roundToInt

/** An assistant named a show that does not exist. */
class UnknownShowException(message: String) : Exception(message)

/** An assistant named a room or zone no bridge has. Nothing is done in another place instead. */
class UnknownPlaceException(message: String) : Exception(message)

/**
 * An assistant named a place by a name that several bridges have, and the bridge of the place chosen in the
 * app is not one of them, so it cannot be told which is meant (spec/bridges.md, section 5). Nothing is done.
 */
class AmbiguousPlaceException(message: String) : Exception(message)

/**
 * What an assistant can ask of the app, answered in plain values. [BaseShowAppFunctionService] hands these to
 * the system; keeping the decisions here keeps them testable without a device.
 *
 * A request acts on the place chosen in the app unless it names one, and "stop" without a place stops every
 * show (spec/rooms.md). A place that is named and does not exist is refused; it never falls back to another.
 * With several bridges a place is named by its id, which says which bridge it is on, or by its name: a name
 * several bridges have means the one on the bridge of the place chosen in the app, and is refused when that
 * bridge has none of that name (spec/bridges.md, section 5).
 *
 * The sentences are written for the assistant's model, which puts them in its own words for the user. They say
 * plainly when nothing happened, so the model never reports lights that are not on.
 */
class ShowAssistant(private val player: ShowPlayer) {

    data class PlayAnswer(
        val started: Boolean,
        val message: String,
        val needsApp: Boolean,
        /** The place that was named, for the app to play in once it is open; null for the current place. */
        val place: String? = null,
    )

    data class StopAnswer(val stopped: Boolean, val message: String)

    data class BrightnessAnswer(val show: ShowConfig, val percent: Int, val appliedNow: Boolean)

    fun shows(): List<ShowConfig> = player.shows

    fun places(): List<PlaceInfo> = player.places

    /** The playing places, each with its show, in the order they were started. */
    fun playing(): List<NowPlaying> = player.playing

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

    suspend fun play(showId: String, place: String? = null): PlayAnswer {
        val show = find(showId)
        val named = place?.trim()?.takeIf { it.isNotEmpty() }
        return when (val outcome = player.play(show.id, named)) {
            PlayOutcome.Started -> PlayAnswer(started = true, message = started(show, named), needsApp = false)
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
                place = named,
            )
            PlayOutcome.NeedsMicrophone -> PlayAnswer(
                started = false,
                message = "${show.name} was not started, because $APP is not allowed to use the microphone " +
                    "yet. Launch openApp to open the show, where the user is asked to allow it.",
                needsApp = true,
                place = named,
            )
            PlayOutcome.NotSetUp -> PlayAnswer(
                started = false,
                message = "${show.name} was not started, because $APP is not connected to a Hue Bridge yet. " +
                    "The user has to open the app and connect it first.",
                needsApp = false,
            )
            PlayOutcome.NoSuchPlace -> throw unknownPlace(named.orEmpty())
            PlayOutcome.PlaceOnSeveralBridges -> throw ambiguousPlace(named.orEmpty())
            is PlayOutcome.Failed -> PlayAnswer(
                started = false,
                message = "${show.name} was not started. " + (outcome.reason ?: "The app could not start it."),
                needsApp = false,
            )
        }
    }

    private fun started(show: ShowConfig, place: String?): String {
        val all = player.playing
        val where = place?.let { player.places.named(it) }
        val playing = all.lastOrNull { it.showId == show.id && (where == null || it.placeId == where.id) }
        val others = all.count { it !== playing }
        val also = when {
            playing == null || others == 0 -> ""
            others == 1 -> " One other place is playing a show as well."
            else -> " $others other places are playing shows as well."
        }
        return when {
            playing == null -> "${show.name} is now playing."
            // Demo mode plays on the app's screen only. Saying so keeps the model from promising lit lamps.
            playing.demo -> "${show.name} is now playing in the app's demo mode, on the screen only. " +
                "No lights are connected, so no lights changed.$also"
            else -> "${show.name} is now playing in ${playing.placeName} on ${lights(playing.lightCount)}.$also"
        }
    }

    /** Stops the show of the place an assistant names, or every show when it names none. */
    fun stop(place: String? = null): StopAnswer {
        val named = place?.trim()?.takeIf { it.isNotEmpty() }
        if (named != null) {
            val (id, name) = when (val found = player.places.find(named)) {
                is PlaceFound.One -> found.place.id to found.place.nameAlone
                PlaceFound.OnSeveralBridges -> throw ambiguousPlace(named)
                // A place the app does not list, because it has no screen or cannot reach the bridge, can
                // still be one whose show its bridge carries on.
                PlaceFound.None -> carriedIn(named) ?: throw unknownPlace(named)
            }
            // By its id, so that the place that was found is the one that stops.
            val stopped = player.stop(id) ?: throw unknownPlace(named)
            return if (stopped > 0) {
                StopAnswer(stopped = true, message = "The show in $name was stopped.")
            } else {
                StopAnswer(stopped = false, message = "No show was playing in $name.")
            }
        }
        val stopped = player.stop(null) ?: 0
        return when (stopped) {
            0 -> StopAnswer(stopped = false, message = "No show was playing.")
            1 -> StopAnswer(stopped = true, message = "The show was stopped.")
            else -> StopAnswer(stopped = true, message = "$stopped shows were stopped, in every place that was playing.")
        }
    }

    /**
     * The place a bridge carries a show on in that is meant by [named], its id or its name: its id and what
     * it is called. Null when there is none, and refused when several are called that.
     */
    private fun carriedIn(named: String): Pair<String, String>? {
        val carried = player.playing.filter { it.onBridge }
        val meant = carried.filter { it.placeId == named }.ifEmpty {
            carried.filter { it.placeName.equals(named, ignoreCase = true) }
        }
        if (meant.size > 1) throw ambiguousPlace(named)
        return meant.firstOrNull()?.let { it.placeId to it.placeName }
    }

    private fun unknownPlace(place: String) = UnknownPlaceException(
        "There is no room or zone called \"$place\". listPlaces returns the places. Nothing was done in any other place.",
    )

    private fun ambiguousPlace(place: String) = AmbiguousPlaceException(
        "More than one Hue Bridge has a place called \"$place\", so it is not clear which one is meant. " +
            "Nothing was done. listPlaces returns every place with its id and the name of its bridge: pass " +
            "the id of the place that is meant as place, or ask the user which bridge they mean.",
    )

    /**
     * Sets the brightness of the show [showId]. When none is named it is the show of the place chosen in the
     * app or, when nothing plays there, the one show that is playing. The new setting is kept for the next
     * time the show plays.
     */
    fun setBrightness(percent: Int, showId: String?): BrightnessAnswer {
        require(percent in MIN_PERCENT..MAX_PERCENT) {
            "percent has to be a whole number from $MIN_PERCENT to $MAX_PERCENT, but was $percent."
        }
        val playing = player.playing
        val show = when {
            !showId.isNullOrBlank() -> find(showId)
            playing.isEmpty() -> throw IllegalArgumentException(
                "No show is playing. Pass showId to set the brightness that show has the next time it plays.",
            )
            else -> find(playingShowWithoutAName(playing))
        }
        player.changeBrightness(show.id, percent / 100.0)
        return BrightnessAnswer(show = show, percent = percent, appliedNow = playing.any { it.showId == show.id })
    }

    private fun playingShowWithoutAName(playing: List<NowPlaying>): String {
        val current = player.places.firstOrNull { it.current }?.id
        val here = playing.firstOrNull { it.placeId == current }
        val shows = playing.map { it.showId }.distinct()
        return here?.showId ?: shows.singleOrNull() ?: throw IllegalArgumentException(
            "Different shows are playing in ${playing.size} places. Pass showId to say which one to change; " +
                "getPlayingShows returns them.",
        )
    }

    companion object {
        const val APP = "Light of Huedot"
        val MIN_PERCENT = (ShowTuning.MIN_BRIGHTNESS * 100).roundToInt()
        val MAX_PERCENT = (ShowTuning.MAX_BRIGHTNESS * 100).roundToInt()

        private fun lights(count: Int): String = if (count == 1) "1 light" else "$count lights"
    }
}
