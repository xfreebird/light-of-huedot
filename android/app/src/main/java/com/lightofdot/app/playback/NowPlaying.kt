package com.lightofdot.app.playback

/** The show that is playing and where, as the notification and assistants describe it. */
data class NowPlaying(
    val showId: String,
    val showName: String,
    /** The room, zone or home it plays in; null in demo mode, where it plays on the screen only. */
    val roomName: String?,
    val lightCount: Int,
    /** True while the show waits for the app to come back on screen. */
    val paused: Boolean,
    /** When the show started, on the wall clock; the notification counts up from it. */
    val startedAtMs: Long,
)

/**
 * Whether a show may keep sending to the lights.
 *
 * On screen it always may. Behind other apps or with the screen off it may only while its notification is
 * showing, because that notification is then the one visible way to stop it. A show that listens never runs
 * off screen: the microphone is closed the moment the app leaves the screen.
 */
fun showMayRun(onScreen: Boolean, notificationShowing: Boolean, listens: Boolean): Boolean =
    onScreen || (notificationShowing && !listens)
