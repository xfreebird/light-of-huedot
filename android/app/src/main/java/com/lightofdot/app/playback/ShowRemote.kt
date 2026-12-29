package com.lightofdot.app.playback

import android.media.session.MediaSession
import com.lightofdot.app.widget.WidgetFacts
import kotlinx.coroutines.Job
import kotlinx.coroutines.flow.MutableStateFlow

/**
 * The one place where the parts of the app that live outside its screens meet the show that is playing: the
 * service with its notification, the launcher shortcuts and assistants. The view model owns the show; it
 * attaches itself here while it exists and says what the notification should show.
 *
 * Everything here is read and written on the main thread.
 */
object ShowRemote {

    /** What the notification shows. Null means there should be none. Written by the view model. */
    val nowPlaying = MutableStateFlow<PlayingStatus?>(null)

    /**
     * The media session of the sound that is heard, for the notification to carry the sound's controls and
     * the system's choice of speakers. Null while no show with a sound plays. Written by [ShowSound].
     */
    var mediaSession: MediaSession.Token? = null

    /**
     * True while commands are still on their way to the bridge after a show has stopped: the ones that put the
     * lights back. The service keeps the app alive until they are out. Written by the view model.
     */
    val sending = MutableStateFlow(false)

    /**
     * How many things are under way besides, that the app has to stay alive for: a place being handed over to
     * its bridge, a Stop for a show a bridge carries, the app's scenes being deleted on a bridge that was
     * disconnected (spec/on-the-bridge.md). The service waits for them as it waits for [sending].
     */
    val working = MutableStateFlow(0)

    /** Runs [work] and counts it in [working] for as long as it takes. */
    suspend fun <T> whileWorking(work: suspend () -> T): T {
        working.value += 1
        try {
            return work()
        } finally {
            working.value -= 1
        }
    }

    /**
     * The app's screens were closed while shows played, and the places are being handed over to their
     * bridges: this ends when that is done. Screens that open in the meantime wait for it before they ask the
     * bridges what plays. Written by the view model.
     */
    var leaving: Job? = null

    /**
     * True while the service keeps the app running behind other apps, with its notification up. Written by the
     * service.
     */
    val keptAlive = MutableStateFlow(false)

    /** The view model while there is one: while the app has a screen, or plays a show a widget started. */
    var live: LivePlayer? = null
        private set

    /** A show that a launcher shortcut or an assistant asked to play, until the app's screen takes it up. */
    private var request: PlayRequest? = null
    private var requestedAtMs = 0L

    fun attach(player: LivePlayer) {
        live = player
    }

    fun detach(player: LivePlayer) {
        if (live === player) live = null
    }

    /**
     * Remembers that the show [showId] should start as soon as the app's screen is there to start it, in the
     * place [place] when one is named and in the current place otherwise. [nowMs] is the time on a clock that
     * only runs forward.
     */
    fun requestPlay(showId: String, nowMs: Long, place: String? = null) {
        request = PlayRequest(showId, place?.takeIf { it.isNotBlank() })
        requestedAtMs = nowMs
    }

    /**
     * Hands out what was asked for with [requestPlay], once. A request the screen did not come for within
     * [REQUEST_LIVES_MS] is dropped, so a show never starts long after it was asked for.
     */
    fun takePlayRequest(nowMs: Long): PlayRequest? {
        val asked = request
        request = null
        return asked?.takeIf { nowMs - requestedAtMs in 0..REQUEST_LIVES_MS }
    }

    const val REQUEST_LIVES_MS = 10_000L
}

/**
 * A request to play a show. [place] names where: the id of a place, or its name as an assistant heard it.
 * Null means the current place.
 */
data class PlayRequest(val showId: String, val place: String? = null)

/** What the service needs from the view model beyond what every [ShowPlayer] offers. */
interface LivePlayer : ShowPlayer {
    /** The user swiped the notification away. */
    fun onNotificationDismissed()

    /** What the widgets on the home screen are told. */
    fun forWidgets(): WidgetFacts

    /** Pause, on the controls of the sound that is heard: its show waits, and the sound with it. */
    fun pauseSoundingShow()

    /** Carry on, on those controls: the show goes on, and its sound from where it was. */
    fun carryOnSoundingShow()

    /** The service started or stopped keeping the app alive, or the user changed whether it may notify. */
    fun onKeepAliveChanged()

    /**
     * The app is about to stop playing without Stop having been pressed: it was swiped away from the recent
     * apps, its last screen was closed, or the device is shutting down. Every place that can be is handed
     * over to its bridge, which carries the show on (spec/on-the-bridge.md, section 4); the others end as
     * they always did. [ShowRemote.leaving] ends when that is done.
     */
    fun leave()
}
