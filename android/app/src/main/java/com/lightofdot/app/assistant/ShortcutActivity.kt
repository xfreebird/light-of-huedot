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

/**
 * Where the launcher shortcuts, and the "open the app and play" answer given to assistants, arrive. It has no
 * screen of its own: it does what was asked and is gone.
 *
 * It is the only way into the app that can start a show, and it is not exported, so only the app's own
 * shortcuts and the intents the app itself hands out reach it. A link or another app can open a show's screen
 * through [MainActivity], but can never make the lights do anything.
 *
 * "Stop the show" does not bring the app forward. "Play" does, because a show is started by the app's screen,
 * where the user is also asked for anything the show needs first.
 */
class ShortcutActivity : Activity() {

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        when (intent?.action) {
            ACTION_STOP -> stop()
            ACTION_PLAY -> ShowLink.showId(intent?.dataString)?.let { play(it) }
        }
        finish()
    }

    private fun stop() {
        val stopped = ShowRemote.live?.stop() ?: false
        ShowShortcuts.reportStopUsed(this)
        // Nothing else appears on screen, so a short line says what happened.
        val line = if (stopped) L10n.shortcutShowStopped else L10n.shortcutNothingPlaying
        Toast.makeText(applicationContext, line, Toast.LENGTH_SHORT).show()
    }

    private fun play(showId: String) {
        // The request travels inside the app, not in the intent, so it cannot be imitated from outside.
        ShowRemote.requestPlay(showId, SystemClock.elapsedRealtime())
        startActivity(Intent(this, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
    }

    companion object {
        /** Also named in `res/xml/shortcuts.xml`. */
        const val ACTION_STOP = "com.lightofdot.app.action.STOP_SHOW"
        const val ACTION_PLAY = "com.lightofdot.app.action.PLAY_SHOW"

        fun playIntent(context: Context, showId: String): Intent =
            Intent(context, ShortcutActivity::class.java)
                .setAction(ACTION_PLAY)
                .setData(Uri.parse(ShowLink.forShow(showId)))
    }
}
