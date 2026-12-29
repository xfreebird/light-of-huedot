package com.lightofdot.app.ui

import android.graphics.Bitmap
import android.util.LruCache
import com.lightofdot.app.core.Rgb
import com.lightofdot.app.shows.ShowConfig
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

/**
 * The shows' pictures standing still, as bitmaps, for what the system draws in the app's name: the widgets
 * on the home screen and the player's controls on the lock screen. They are drawn away from the main thread
 * and kept for as long as there is room.
 */
object StillPictures {
    /** The side of the square picture the player's controls show. */
    const val PLAYER_PX = 512

    private const val MAX_BYTES = 6 * 1024 * 1024

    /** A show made in the editor can change its colours and keep its id. */
    private data class Key(val showId: String, val palette: List<Rgb>, val width: Int, val height: Int)

    private val drawn = object : LruCache<Key, Bitmap>(MAX_BYTES) {
        override fun sizeOf(key: Key, value: Bitmap): Int = value.allocationByteCount
    }

    suspend fun of(show: ShowConfig, width: Int, height: Int): Bitmap {
        val key = Key(show.id, show.palette, width, height)
        return drawn.get(key) ?: withContext(Dispatchers.Default) { drawStillPicture(show, width, height) }
            .also { drawn.put(key, it) }
    }
}
