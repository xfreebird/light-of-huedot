package com.lightofdot.app.assistant

import android.content.Context
import androidx.core.content.pm.ShortcutInfoCompat
import androidx.core.content.pm.ShortcutManagerCompat
import androidx.core.graphics.drawable.IconCompat
import com.lightofdot.app.R
import com.lightofdot.app.l10n.L10n
import com.lightofdot.app.shows.ShowConfig

/**
 * The shortcuts under the app's icon. "Stop the show" is always there (it is declared in
 * `res/xml/shortcuts.xml`); the shows played most recently are added here, each as "Play <name>".
 *
 * A shortcut is reported to the system each time its show is played, which is what lets the launcher and
 * assistants suggest the shows the user actually plays.
 */
object ShowShortcuts {
    /** With "Stop the show" this makes four, which is as many as launchers show. */
    const val RECENT_LIMIT = 3

    /** The id of the shortcut declared in `res/xml/shortcuts.xml`. */
    const val STOP_ID = "stop-show"
    private const val PLAY_PREFIX = "play-"

    /** The shows played most recently, newest first, after [playedId] has been played. */
    fun recentAfter(recent: List<String>, playedId: String, limit: Int = RECENT_LIMIT): List<String> =
        (listOf(playedId) + recent.filter { it != playedId }).take(limit)

    /**
     * Offers [recent], the shows played most recently with the one just played first, as shortcuts and drops
     * the ones for shows no longer among them.
     */
    fun played(context: Context, recent: List<ShowConfig>) {
        val latest = recent.firstOrNull() ?: return
        quietly {
            ShortcutManagerCompat.pushDynamicShortcut(context, shortcut(context, latest, rank = 0))
            val older = recent.drop(1).mapIndexed { index, show -> shortcut(context, show, rank = index + 1) }
            if (older.isNotEmpty()) ShortcutManagerCompat.updateShortcuts(context, older)
            val kept = recent.map { PLAY_PREFIX + it.id }.toSet()
            val stale = ShortcutManagerCompat.getDynamicShortcuts(context)
                .map { it.id }
                .filter { it.startsWith(PLAY_PREFIX) && it !in kept }
            if (stale.isNotEmpty()) ShortcutManagerCompat.removeDynamicShortcuts(context, stale)
        }
    }

    /** The show [showId] is gone, and its shortcut with it. */
    fun forget(context: Context, showId: String) {
        quietly { ShortcutManagerCompat.removeDynamicShortcuts(context, listOf(PLAY_PREFIX + showId)) }
    }

    /** The show was renamed: its shortcut, if it has one, takes the new name. */
    fun renamed(context: Context, show: ShowConfig) {
        quietly {
            val existing = ShortcutManagerCompat.getDynamicShortcuts(context).firstOrNull { it.id == PLAY_PREFIX + show.id }
            if (existing != null) {
                ShortcutManagerCompat.updateShortcuts(context, listOf(shortcut(context, show, existing.rank)))
            }
        }
    }

    fun reportStopUsed(context: Context) {
        quietly { ShortcutManagerCompat.reportShortcutUsed(context, STOP_ID) }
    }

    private fun shortcut(context: Context, show: ShowConfig, rank: Int): ShortcutInfoCompat =
        ShortcutInfoCompat.Builder(context, PLAY_PREFIX + show.id)
            .setShortLabel(show.name)
            .setLongLabel(L10n.shortcutPlayLongLabel(show.name))
            .setIcon(IconCompat.createWithResource(context, R.drawable.ic_shortcut_play))
            .setIntent(ShortcutActivity.playIntent(context, show.id))
            .setRank(rank)
            .build()

    /**
     * Shortcuts are a convenience. A launcher that has none, a device still locked after a restart, or the
     * system's limit on how often they may change must never get in the way of playing a show.
     */
    private inline fun quietly(change: () -> Unit) {
        try {
            change()
        } catch (e: IllegalStateException) {
            // The user's storage is still locked, or the launcher is not ready.
        } catch (e: IllegalArgumentException) {
            // More shortcuts than this launcher allows.
        }
    }
}
