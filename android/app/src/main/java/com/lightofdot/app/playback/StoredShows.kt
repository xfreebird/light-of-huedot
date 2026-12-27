package com.lightofdot.app.playback

import android.content.Context
import com.lightofdot.app.data.Storage
import com.lightofdot.app.shows.ShowCatalog
import com.lightofdot.app.shows.ShowConfig
import com.lightofdot.app.shows.ShowTuning

/**
 * Answers for the app while none of its screens exists, which is when an assistant reaches it without the app
 * having been opened. It knows the shows and their settings from what the app has stored. Nothing can be
 * playing then, and nothing can be started: a show is sent by the app while it runs.
 */
class StoredShows(context: Context) : ShowPlayer {

    private val storage = Storage(context)

    override val shows: List<ShowConfig>
        get() = ShowCatalog.all + storage.loadCustomShows().map { it.toConfig() }

    override val nowPlaying: NowPlaying? get() = null

    override fun brightnessOf(showId: String): Double =
        storage.loadTuning(showId)?.brightness ?: ShowTuning.DEFAULT_BRIGHTNESS

    override fun changeBrightness(showId: String, brightness: Double) {
        val tuning = storage.loadTuning(showId) ?: ShowTuning()
        storage.saveTuning(
            showId,
            tuning.copy(brightness = brightness.coerceIn(ShowTuning.MIN_BRIGHTNESS, ShowTuning.MAX_BRIGHTNESS)),
        )
    }

    override suspend fun play(showId: String): PlayOutcome =
        if (storage.demo || storage.loadBridge() != null) PlayOutcome.NeedsAppOnScreen else PlayOutcome.NotSetUp

    override fun stop(): Boolean = false
}
