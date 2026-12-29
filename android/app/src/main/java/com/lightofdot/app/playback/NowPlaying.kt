package com.lightofdot.app.playback

import com.lightofdot.app.l10n.L10n

/** A show that is playing and where, as the notification and assistants describe it. */
data class NowPlaying(
    val showId: String,
    val showName: String,
    val placeId: String,
    /** The room, zone or home it plays in; in demo mode, the name of the demo place. */
    val placeName: String,
    /** True in demo mode, where a show plays on the screen only and no light changes. */
    val demo: Boolean,
    val lightCount: Int,
    /** True while the show waits: for the app to come back on screen, or for the person to carry on. */
    val paused: Boolean,
    /** The show follows the microphone, which is why it waits while the app is off screen. */
    val listens: Boolean,
    /** When the show started, on the wall clock; the notification counts up from it. */
    val startedAtMs: Long,
    /**
     * The bridge carries the show on by itself, because the app could not keep playing there
     * (spec/on-the-bridge.md). It counts as playing, and Stop ends it like any other.
     */
    val onBridge: Boolean = false,
)

/** The show whose sound is heard (spec/show-sound.md): the notification then is a media one. */
data class SoundStatus(
    val placeId: String,
    /** False while the sound waits: its show is paused, or another app or a call has the device's sound. */
    val sounding: Boolean,
)

/**
 * Everything that is playing, as it is told to the system (spec/rooms.md, section 4): the playing places,
 * each with its show, in the order they were started. There is always at least one.
 */
data class PlayingStatus(val places: List<NowPlaying>, val sound: SoundStatus? = null) {
    /** The place started last: the one to name where there is room for one only. */
    val latest: NowPlaying get() = places.last()

    /** The place whose show's sound is heard, when there is one. */
    val sounding: NowPlaying? get() = sound?.let { heard -> places.firstOrNull { it.placeId == heard.placeId } }

    /** Nothing here is being sent by the app: every show waits, or its bridge carries it on. */
    val allPaused: Boolean get() = places.all { it.paused || it.onBridge }
}

/**
 * What the notification says, worked out from what is playing. It is kept apart from the notification itself
 * so that it can be checked without a device.
 *
 * With one place it is the show and where it plays. With several, the title is the show started last, the
 * line under it its place with the number of the others, and [lines] has every place for the opened
 * notification. While a show's sound is heard the notification is a media one and names that show, because
 * its buttons pause and carry on that show.
 */
data class NotificationContent(
    val title: String,
    val text: String,
    /** One line for each playing place, in the order they were started. Empty with one place. */
    val lines: List<String>,
    /** The few letters of a Live Update's chip in the status bar. */
    val chip: String,
    /** "Stop", or "Stop all" when several places play: the button stops every show. */
    val stopLabel: String,
    /** The show whose screen a tap opens. */
    val showId: String,
    /** The moment the clock counts up from, or null when the show it names is waiting. */
    val countingFromMs: Long?,
    /** A show's sound is heard: the notification carries the sound's controls. */
    val media: Boolean,
    /** For a media notification: whether its button is Pause (true) or Carry on. */
    val sounding: Boolean,
    /** One more line for the opened notification, or null: that the bridge is carrying the show on. */
    val note: String? = null,
) {
    companion object {
        fun of(status: PlayingStatus): NotificationContent {
            val named = status.sounding ?: status.latest
            val others = status.places.size - 1
            val several = others > 0
            return NotificationContent(
                title = named.showName,
                text = if (several) L10n.playingPlaceAndOthers(where(named), others) else line(named),
                lines = if (several) status.places.map { L10n.commonTwoParts(it.showName, where(it)) } else emptyList(),
                chip = if (named.paused) L10n.commonPaused else named.showName,
                stopLabel = if (several) L10n.playingStopAll else L10n.commonStop,
                showId = named.showId,
                countingFromMs = named.startedAtMs.takeIf { !named.paused || named.onBridge },
                media = status.sound != null,
                sounding = status.sound?.sounding == true,
                note = if (!several && named.onBridge) L10n.carriedNote else null,
            )
        }

        /** The one line under the show's name when a single place plays. */
        private fun line(playing: NowPlaying): String = when {
            playing.onBridge -> L10n.commonTwoParts(L10n.commonOnTheBridge, playing.placeName)
            playing.paused && playing.listens -> L10n.notificationPausedListening
            playing.paused -> L10n.commonTwoParts(L10n.commonPaused, playing.placeName)
            else -> L10n.notificationPlayingInRoom(playing.placeName, count(playing))
        }

        /** A place among several: its name, and that its show waits, or that its bridge carries it on. */
        private fun where(playing: NowPlaying): String = when {
            playing.onBridge -> L10n.commonTwoParts(playing.placeName, L10n.commonOnTheBridge)
            playing.paused -> L10n.commonTwoParts(playing.placeName, L10n.commonPaused)
            else -> playing.placeName
        }

        private fun count(playing: NowPlaying): String =
            if (playing.demo) L10n.countDots(playing.lightCount) else L10n.countLights(playing.lightCount)
    }
}

/**
 * Whether a show may keep sending to the lights.
 *
 * On screen it always may. Behind other apps or with the screen off it may only while its notification is
 * showing, because that notification is then the one visible way to stop it. A show that listens never runs
 * off screen: the microphone is closed the moment the app leaves the screen.
 */
fun showMayRun(onScreen: Boolean, notificationShowing: Boolean, listens: Boolean): Boolean =
    onScreen || (notificationShowing && !listens)
