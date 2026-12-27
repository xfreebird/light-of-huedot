package com.lightofdot.app.playback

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
    val nowPlaying = MutableStateFlow<NowPlaying?>(null)

    /**
     * True while commands are still on their way to the bridge after a show has stopped: the ones that put the
     * lights back. The service keeps the app alive until they are out. Written by the view model.
     */
    val sending = MutableStateFlow(false)

    /**
     * True while the service keeps the app running behind other apps, with its notification up. Written by the
     * service.
     */
    val keptAlive = MutableStateFlow(false)

    /** The view model while the app has a screen, or null. */
    var live: LivePlayer? = null
        private set

    /** A show that a launcher shortcut or an assistant asked to play, until the app's screen takes it up. */
    private var requestedShowId: String? = null
    private var requestedAtMs = 0L

    fun attach(player: LivePlayer) {
        live = player
    }

    fun detach(player: LivePlayer) {
        if (live === player) live = null
    }

    /**
     * Remembers that the show [showId] should start as soon as the app's screen is there to start it.
     * [nowMs] is the time on a clock that only runs forward.
     */
    fun requestPlay(showId: String, nowMs: Long) {
        requestedShowId = showId
        requestedAtMs = nowMs
    }

    /**
     * Hands out the show asked for with [requestPlay], once. A request the screen did not come for within
     * [REQUEST_LIVES_MS] is dropped, so a show never starts long after it was asked for.
     */
    fun takePlayRequest(nowMs: Long): String? {
        val showId = requestedShowId
        requestedShowId = null
        return showId?.takeIf { nowMs - requestedAtMs in 0..REQUEST_LIVES_MS }
    }

    const val REQUEST_LIVES_MS = 10_000L
}

/** What the service needs from the view model beyond what every [ShowPlayer] offers. */
interface LivePlayer : ShowPlayer {
    /** The user swiped the notification away. */
    fun onNotificationDismissed()

    /** The service started or stopped keeping the app alive, or the user changed whether it may notify. */
    fun onKeepAliveChanged()
}
