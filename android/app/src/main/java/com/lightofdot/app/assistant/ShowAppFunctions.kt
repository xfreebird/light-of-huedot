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

/** What is playing on the lights at this moment. */
@AppFunctionSerializable(isDescribedByKDoc = true)
data class PlaybackStatus(
    /** True when a show is playing. When false, the other fields are null or 0. */
    val isPlaying: Boolean,
    /** The id of the show that is playing. */
    val showId: String?,
    /** The name of the show that is playing. */
    val showName: String?,
    /**
     * The room, zone or home whose lights the show plays on. Null while a show plays in the app's demo mode,
     * which shows it on the screen only and changes no lights.
     */
    val room: String?,
    /** How many lights the show plays on. */
    val lightCount: Int,
    /** True when the show is waiting for the app to be opened again before it carries on. */
    val isPaused: Boolean,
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

/** The result of asking for the show to stop. */
@AppFunctionSerializable(isDescribedByKDoc = true)
data class StopShowResult(
    /** True when a show was playing and has been stopped. False when none was playing. */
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
    /** True when the show is playing, so the lights changed at once. False when it applies the next time. */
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
     * Gets the light show that is playing right now, if any, and where it plays.
     *
     * @return The show that is playing, or isPlaying false when none is.
     */
    @AppFunctionDeclaration(isDescribedByKDoc = true)
    fun getPlayingShow(): PlaybackStatus {
        val assistant = assistant
        val playing = assistant.nowPlaying()
            ?: return PlaybackStatus(
                isPlaying = false,
                showId = null,
                showName = null,
                room = null,
                lightCount = 0,
                isPaused = false,
                brightnessPercent = 0,
            )
        return PlaybackStatus(
            isPlaying = true,
            showId = playing.showId,
            showName = playing.showName,
            room = playing.roomName,
            lightCount = playing.lightCount,
            isPaused = playing.paused,
            brightnessPercent = assistant.brightnessPercent(playing.showId),
        )
    }

    /**
     * Plays a light show on the user's Philips Hue lights, in the room chosen in the app. It replaces a show
     * that is already playing. The show keeps playing until it is stopped.
     *
     * A show is sent to the lights by the app while it runs, so it can only be started while the app is open
     * on screen. If the app is not open, nothing is started: started is false and openApp opens the app and
     * starts the show when it is launched.
     *
     * @param showId The id of the show to play, as returned by listShows, for example "aurora".
     * @return Whether the show is playing now and, if not, why and how to start it.
     */
    @AppFunctionDeclaration(isDescribedByKDoc = true)
    suspend fun playShow(showId: String): PlayShowResult = answering {
        val assistant = assistant
        val show = assistant.find(showId)
        val answer = assistant.play(show.id)
        PlayShowResult(
            started = answer.started,
            message = answer.message,
            openApp = if (answer.needsApp) openAndPlay(show.id) else null,
        )
    }

    /**
     * Stops the light show that is playing. The lights go back to how they were before the show started,
     * unless the user switched that off in the app.
     *
     * @return Whether a show was playing and has been stopped.
     */
    @AppFunctionDeclaration(isDescribedByKDoc = true)
    fun stopShow(): StopShowResult {
        val answer = assistant.stop()
        return StopShowResult(stopped = answer.stopped, message = answer.message)
    }

    /**
     * Sets how bright a light show is, in percent of the show's own brightness. The setting is remembered for
     * that show. If the show is playing, the lights change at once.
     *
     * @param percent The brightness in percent, a whole number from 10 to 100.
     * @param showId The id of the show to change, as returned by listShows. Leave it out to change the show
     *   that is playing.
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
    private fun openAndPlay(showId: String): PendingIntent = PendingIntent.getActivity(
        this,
        0,
        ShortcutActivity.playIntent(this, showId),
        PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
    )

    /**
     * Runs [block] and turns its refusals into the errors assistants understand: which kind of mistake it was,
     * with a sentence that says how to put it right.
     */
    private inline fun <T> answering(block: () -> T): T = try {
        block()
    } catch (e: UnknownShowException) {
        throw AppFunctionElementNotFoundException(e.message)
    } catch (e: IllegalArgumentException) {
        throw AppFunctionInvalidArgumentException(e.message)
    }
}
