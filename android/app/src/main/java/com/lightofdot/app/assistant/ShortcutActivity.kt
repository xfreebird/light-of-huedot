package com.lightofdot.app.assistant

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Bundle
import android.os.SystemClock
import android.widget.Toast
import com.lightofdot.app.MainActivity
import com.lightofdot.app.l10n.L10n
import com.lightofdot.app.playback.ShowRemote
import com.lightofdot.app.playback.StoredShows

/**
 * Where the launcher shortcuts, and the "open the app and play" answer given to assistants, arrive. It has no
 * screen of its own: it does what was asked and is gone.
 *
 * It is the only way into the app that can start a show, and it is not exported, so only the app's own
 * shortcuts and the intents the app itself hands out reach it. A link or another app can open a show's screen
 * through [MainActivity], but can never make the lights do anything.
 *
 * "Stop the show" does not bring the app forward, and stops the shows of every place. "Play" does bring it
 * forward, because a show is started by the app's screen, where the user is also asked for anything the show
 * needs first. It plays in the place chosen in the app unless the request names another.
 */
class ShortcutActivity : Activity() {

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        when (intent?.action) {
            ACTION_STOP -> stop()
            ACTION_PLAY -> ShowLink.showId(intent?.dataString)?.let { play(it, ShowLink.place(intent?.dataString)) }
        }
        finish()
    }

    /**
     * "Stop the show" names no place, so it stops the shows of every place (spec/rooms.md), and with them
     * what the bridges carry on by themselves, which is all there is to stop while the app has no screen
     * (spec/on-the-bridge.md).
     */
    private fun stop() {
        val stopped = (ShowRemote.live ?: StoredShows(this)).stop() ?: 0
        ShowShortcuts.reportStopUsed(this)
        // Nothing else appears on screen, so a short line says what happened.
        val line = when (stopped) {
            0 -> L10n.shortcutNothingPlaying
            1 -> L10n.shortcutShowStopped
            else -> L10n.intentStopStoppedSeveral(stopped)
        }
        Toast.makeText(applicationContext, line, Toast.LENGTH_SHORT).show()
    }

    private fun play(showId: String, place: String?) {
        // The request travels inside the app, not in the intent, so it cannot be imitated from outside.
        ShowRemote.requestPlay(showId, SystemClock.elapsedRealtime(), place)
        startActivity(Intent(this, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
    }

    companion object {
        /** Also named in `res/xml/shortcuts.xml`. */
        const val ACTION_STOP = "com.lightofdot.app.action.STOP_SHOW"
        const val ACTION_PLAY = "com.lightofdot.app.action.PLAY_SHOW"

        /**
         * Plays the show [showId] once the app is on screen: in [place] (the id of a place, or its name) when
         * one is given, and in the place chosen in the app otherwise, which is what the launcher's shortcuts
         * do.
         */
        fun playIntent(context: Context, showId: String, place: String? = null): Intent =
            Intent(context, ShortcutActivity::class.java)
                .setAction(ACTION_PLAY)
                .setData(Uri.parse(ShowLink.forPlaying(showId, place)))
    }
}
