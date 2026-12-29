package com.lightofdot.app.assistant

import android.app.PendingIntent
import androidx.annotation.RequiresApi
import androidx.appfunctions.AppFunctionDeclaration
import androidx.appfunctions.AppFunctionElementNotFoundException
import androidx.appfunctions.AppFunctionInvalidArgumentException
import androidx.appfunctions.AppFunctionSerializable
import androidx.appfunctions.AppFunctionService
import androidx.appfunctions.AppFunctionServiceEntryPoint
import com.lightofdot.app.playback.ShowRemote
import com.lightofdot.app.playback.StoredShows
import com.lightofdot.app.shows.ShowConfig
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.withTimeoutOrNull

/** One light show the app can play. */
@AppFunctionSerializable(isDescribedByKDoc = true)
data class ShowSummary(
    /** The id of the show, which the other functions take, for example "aurora". It never changes. */
    val id: String,
    /** The name of the show as the user sees it, for example "Aurora". */
    val name: String,
    /** What the show looks like on the lights. */
    val description: String,
    /** True when the show has sudden flashes of light, which can affect people who are sensitive to them. */
    val containsFlashes: Boolean,
    /** True when the show follows sound from the microphone. Such a show only runs while the app is on screen. */
    val usesMicrophone: Boolean,
    /** The brightness setting of the show in percent, from 10 to 100. */
    val brightnessPercent: Int,
)

/** A room, a zone or all the lights of one of the user's Hue Bridges: somewhere a show can play. */
@AppFunctionSerializable(isDescribedByKDoc = true)
data class PlaceSummary(
    /**
     * The id of the place. playShow and stopShow take it as place, and it always means this one place, also
     * when the user has several Hue Bridges with places of the same name.
     */
    val id: String,
    /** The name of the place as the user sees it, for example "Living room". playShow and stopShow take it too. */
    val name: String,
    /**
     * The name of the Hue Bridge the place is on, when the user has more than one. Null with one bridge,
     * which is the usual case. Say it with the name of the place when two places have the same name.
     */
    val bridge: String?,
    /** What kind of place it is: "room", "zone" or "home". "home" is every light of its bridge. */
    val kind: String,
    /** How many lights a show plays on there. */
    val lightCount: Int,
    /** True for the place chosen in the app, which is where a show plays when no place is named. */
    val isChosenInApp: Boolean,
    /** The id of the show that is playing there, or null when none is. */
    val playingShowId: String?,
)

/** One show that is playing on the lights at this moment, and where. */
@AppFunctionSerializable(isDescribedByKDoc = true)
data class PlaybackStatus(
    /** The id of the show that is playing. */
    val showId: String,
    /** The name of the show that is playing. */
    val showName: String,
    /**
     * The room, zone or home whose lights the show plays on. When the user has several Hue Bridges and another
     * of them has a place of the same name, the name of the bridge is with it, as in "Kitchen (Garden house)".
     * In the app's demo mode, the name of one of its demo places.
     */
    val place: String,
    /** The id of that place, as listPlaces returns it. stopShow takes it as place. */
    val placeId: String,
    /** True while the show plays in the app's demo mode, which shows it on the screen only and changes no lights. */
    val isDemo: Boolean,
    /** How many lights the show plays on. */
    val lightCount: Int,
    /** True when the show is waiting before it carries on: for the app to be opened again, or for the user. */
    val isPaused: Boolean,
    /**
     * True when the Hue Bridge carries the show on by itself, because the app is not running or cannot keep
     * playing: the show's colours drift across the lights at the show's pace. It is playing, and stopShow
     * stops it like any other.
     */
    val isCarriedByBridge: Boolean,
    /** The brightness setting of the show that is playing in percent, from 10 to 100. */
    val brightnessPercent: Int,
)

/** The result of asking for a show to play. */
@AppFunctionSerializable(isDescribedByKDoc = true)
data class PlayShowResult(
    /** True when the show is playing now. False when nothing was started. */
    val started: Boolean,
    /** What happened, in one or two sentences. */
    val message: String,
    /**
     * Set when the show could not start because the app is not open on screen. Launching it opens the app on
     * the show and starts it. Null in every other case.
     */
    val openApp: PendingIntent?,
)

/** The result of asking for shows to stop. */
@AppFunctionSerializable(isDescribedByKDoc = true)
data class StopShowResult(
    /** True when at least one show was playing and has been stopped. False when none was playing. */
    val stopped: Boolean,
    /** What happened, in one sentence. */
    val message: String,
)

/** The result of changing the brightness of a show. */
@AppFunctionSerializable(isDescribedByKDoc = true)
data class ShowBrightnessResult(
    /** The id of the show whose brightness was changed. */
    val showId: String,
    /** The name of that show. */
    val showName: String,
    /** The brightness setting the show has now in percent, from 10 to 100. */
    val brightnessPercent: Int,
    /**
     * True when the show is playing, so the lights changed at once in every place it plays in. False when it
     * applies the next time.
     */
    val appliedNow: Boolean,
)

/**
 * The functions on-device assistants can call, on Android 16 and later. The build writes the service that
 * receives the calls (`ShowAppFunctionService`) and the description of each function, taken from the comments
 * here, which is what an assistant's model reads to decide what to call. So these comments are written for a
 * model: what the function does and what comes back, first things first.
 *
 * Every function runs on the main thread, where the app's state lives. While the app has no screen, the
 * answers come from what it has stored (see [StoredShows]).
 */
@RequiresApi(36)
@AppFunctionServiceEntryPoint(
    serviceName = "ShowAppFunctionService",
    appFunctionXmlFileName = "show_app_functions",
)
abstract class BaseShowAppFunctionService : AppFunctionService() {

    private val assistant: ShowAssistant
        get() = ShowAssistant(ShowRemote.live ?: StoredShows(this))

    /**
     * Lists the light shows that can be played on the user's Philips Hue lights: the built-in shows and the
     * shows the user made.
     *
     * @return Every show, with the id that playShow and setShowBrightness take.
     */
    @AppFunctionDeclaration(isDescribedByKDoc = true)
    fun listShows(): List<ShowSummary> {
        val assistant = assistant
        return assistant.shows().map { it.toSummary(assistant) }
    }

    /**
     * Lists the places where a light show can play: the rooms and zones of the user's Hue Bridge, and the
     * whole home. Shows can play in several places at the same time, a different show in each, as long as
     * the places share no light. A user with several Hue Bridges has the places of all of them here, bridge
     * by bridge, each with the name of its bridge.
     *
     * @return Every place, with the id and the name that playShow and stopShow take. Empty while the app is
     *   not open on screen, because the app only asks the bridge for its places while it is open.
     */
    @AppFunctionDeclaration(isDescribedByKDoc = true)
    fun listPlaces(): List<PlaceSummary> {
        val assistant = assistant
        val playing = assistant.playing()
        return assistant.places().map { place ->
            PlaceSummary(
                id = place.id,
                name = place.name,
                bridge = place.bridgeName,
                kind = place.kind.name.lowercase(),
                lightCount = place.lightCount,
                isChosenInApp = place.current,
                playingShowId = playing.firstOrNull { it.placeId == place.id }?.showId,
            )
        }
    }

    /**
     * Gets the light shows that are playing right now and where. Several places can play at the same time,
     * each with its own show.
     *
     * @return One entry for each place that is playing, in the order the shows were started. Empty when no
     *   show is playing.
     */
    @AppFunctionDeclaration(isDescribedByKDoc = true)
    fun getPlayingShows(): List<PlaybackStatus> {
        val assistant = assistant
        return assistant.playing().map { playing ->
            PlaybackStatus(
                showId = playing.showId,
                showName = playing.showName,
                place = playing.placeName,
                placeId = playing.placeId,
                isDemo = playing.demo,
                lightCount = playing.lightCount,
                isPaused = playing.paused,
                isCarriedByBridge = playing.onBridge,
                brightnessPercent = assistant.brightnessPercent(playing.showId),
            )
        }
    }

    /**
     * Plays a light show on the user's Philips Hue lights. It plays in the place that is named, or in the
     * room chosen in the app when none is. It replaces the show that plays in that place, and first stops
     * the show of any other place that shares a light with it; shows in other places keep playing. The show
     * keeps playing until it is stopped.
     *
     * A show is sent to the lights by the app while it runs, so it can only be started while the app is open
     * on screen. If the app is not open, nothing is started: started is false and openApp opens the app and
     * starts the show when it is launched.
     *
     * @param showId The id of the show to play, as returned by listShows, for example "aurora".
     * @param place The room or zone to play in: its id or its name, as returned by listPlaces, for example
     *   "Living room". Leave it out to play in the place chosen in the app. A place that does not exist is
     *   an error: the show is not started anywhere else. When several Hue Bridges have a place of that name,
     *   it is the one on the bridge of the place chosen in the app; if that bridge has none, it is an error
     *   and the id says which place is meant.
     * @return Whether the show is playing now and, if not, why and how to start it.
     */
    @AppFunctionDeclaration(isDescribedByKDoc = true)
    suspend fun playShow(showId: String, place: String? = null): PlayShowResult = answering {
        val assistant = assistant
        val show = assistant.find(showId)
        val answer = assistant.play(show.id, place)
        PlayShowResult(
            started = answer.started,
            message = answer.message,
            openApp = if (answer.needsApp) openAndPlay(show.id, answer.place) else null,
        )
    }

    /**
     * Stops light shows. Without a place it stops every show that is playing, in every place. With a place
     * it stops the show of that place only. The lights go back to how they were before the show started,
     * unless the user switched that off in the app. It also stops a show that the Hue Bridge carries on by
     * itself, whether or not the app is open.
     *
     * @param place The room or zone whose show to stop: its id or its name, as returned by listPlaces.
     *   Leave it out to stop every show. A place that does not exist is an error, and so is a name that
     *   several Hue Bridges have when the bridge of the place chosen in the app has none of that name.
     * @return Whether a show was playing and has been stopped.
     */
    @AppFunctionDeclaration(isDescribedByKDoc = true)
    suspend fun stopShow(place: String? = null): StopShowResult {
        val result = answering {
            val answer = assistant.stop(place)
            StopShowResult(stopped = answer.stopped, message = answer.message)
        }
        // The system may put the app to sleep once it has answered, and what stops the lights is still on
        // its way to the bridge: the answer waits until that is out.
        if (result.stopped) {
            withTimeoutOrNull(STOP_WAIT_MS) {
                combine(ShowRemote.sending, ShowRemote.working) { sending, working -> sending || working > 0 }
                    .first { busy -> !busy }
            }
        }
        return result
    }

    /**
     * Sets how bright a light show is, in percent of the show's own brightness. The setting is remembered for
     * that show, wherever it plays. If the show is playing, the lights change at once.
     *
     * @param percent The brightness in percent, a whole number from 10 to 100.
     * @param showId The id of the show to change, as returned by listShows. Leave it out to change the show
     *   that is playing. When different shows play in several places, name the show.
     * @return The show that was changed and its new brightness.
     */
    @AppFunctionDeclaration(isDescribedByKDoc = true)
    fun setShowBrightness(percent: Int, showId: String? = null): ShowBrightnessResult = answering {
        val answer = assistant.setBrightness(percent, showId)
        ShowBrightnessResult(
            showId = answer.show.id,
            showName = answer.show.name,
            brightnessPercent = answer.percent,
            appliedNow = answer.appliedNow,
        )
    }

    private fun ShowConfig.toSummary(assistant: ShowAssistant) = ShowSummary(
        id = id,
        name = name,
        description = "$tagline. $description",
        containsFlashes = intense,
        usesMicrophone = listens,
        brightnessPercent = assistant.brightnessPercent(id),
    )

    /**
     * What an assistant launches to open the app on a show and start it. It leads to an activity that only the
     * app itself can start, and it cannot be changed by whoever holds it.
     */
    private fun openAndPlay(showId: String, place: String?): PendingIntent = PendingIntent.getActivity(
        this,
        0,
        ShortcutActivity.playIntent(this, showId, place),
        PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
    )

    private companion object {
        /** Longer than putting the lights of a few rooms back takes. */
        const val STOP_WAIT_MS = 8_000L
    }

    /**
     * Runs [block] and turns its refusals into the errors assistants understand: which kind of mistake it was,
     * with a sentence that says how to put it right.
     */
    private inline fun <T> answering(block: () -> T): T = try {
        block()
    } catch (e: UnknownShowException) {
        throw AppFunctionElementNotFoundException(e.message)
    } catch (e: UnknownPlaceException) {
        throw AppFunctionElementNotFoundException(e.message)
    } catch (e: AmbiguousPlaceException) {
        // The name is not wrong, it is not enough: the id of the place says which one.
        throw AppFunctionInvalidArgumentException(e.message)
    } catch (e: IllegalArgumentException) {
        throw AppFunctionInvalidArgumentException(e.message)
    }
}
