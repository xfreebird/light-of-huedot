package com.lightofdot.app.playback

import android.app.Notification
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.net.Uri
import androidx.core.app.NotificationChannelCompat
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.ContextCompat
import com.lightofdot.app.MainActivity
import com.lightofdot.app.R
import com.lightofdot.app.assistant.ShowLink
import com.lightofdot.app.l10n.L10n

/**
 * The notification that stays up while a show plays: what is playing and where, for how long, and a Stop
 * button. Tapping it opens the show's screen.
 *
 * On Android 16 and later it asks to be shown as a Live Update, which puts it at the top of the notification
 * drawer, on the lock screen and as a chip in the status bar. The system grants that only to a notification
 * that is ongoing, has a title, uses a standard style with no custom layout, is not colorized, is not a group
 * summary, and whose channel is not of minimum importance; this one is built to meet all of that. Where it is
 * not granted, or on older versions, it is an ordinary ongoing notification.
 */
object ShowNotification {
    const val ID = 1
    private const val CHANNEL_ID = "show"
    private const val OPEN_REQUEST = 0
    private const val STOP_REQUEST = 1
    private const val DISMISS_REQUEST = 2

    /** Low importance: it is there to be found, not to make a sound each time a show starts. */
    fun createChannel(context: Context) {
        val channel = NotificationChannelCompat.Builder(CHANNEL_ID, NotificationManagerCompat.IMPORTANCE_LOW)
            .setName(L10n.notificationChannelName)
            .setDescription(L10n.notificationChannelDescription)
            .setShowBadge(false)
            .build()
        NotificationManagerCompat.from(context).createNotificationChannel(channel)
    }

    /**
     * Whether the user would see the notification: the app may notify (which on Android 13 and later the user
     * has to allow) and has not had this kind of notification switched off.
     */
    fun canShow(context: Context): Boolean {
        val manager = NotificationManagerCompat.from(context)
        if (!manager.areNotificationsEnabled()) return false
        val channel = manager.getNotificationChannelCompat(CHANNEL_ID)
        if (channel == null) {
            createChannel(context)
            return true
        }
        return channel.importance != NotificationManagerCompat.IMPORTANCE_NONE
    }

    fun build(context: Context, playing: NowPlaying): Notification {
        val builder = NotificationCompat.Builder(context, CHANNEL_ID)
            .setSmallIcon(R.drawable.ic_notification)
            .setContentTitle(playing.showName)
            .setContentText(line(context, playing))
            .setColor(ContextCompat.getColor(context, R.color.accent))
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
            // Without this the system holds a service's notification back for ten seconds.
            .setForegroundServiceBehavior(NotificationCompat.FOREGROUND_SERVICE_IMMEDIATE)
            .setContentIntent(openShow(context, playing.showId))
            .setDeleteIntent(toService(context, ShowService.ACTION_DISMISSED, DISMISS_REQUEST))
            .addAction(
                R.drawable.ic_stop,
                L10n.commonStop,
                toService(context, ShowService.ACTION_STOP, STOP_REQUEST),
            )
            .setRequestPromotedOngoing(true)

        if (playing.paused) {
            builder.setShowWhen(false).setShortCriticalText(L10n.commonPaused)
        } else {
            // Counts up from the moment the show started. The status bar chip names the show.
            builder.setWhen(playing.startedAtMs).setShowWhen(true).setUsesChronometer(true)
                .setShortCriticalText(playing.showName)
        }
        return builder.build()
    }

    private fun line(context: Context, playing: NowPlaying): String {
        val room = playing.roomName
        return when {
            playing.paused -> L10n.notificationPausedListening
            room == null -> L10n.notificationPlayingInDemo
            else -> L10n.notificationPlayingInRoom(room, L10n.countLights(playing.lightCount))
        }
    }

    /** Opens the show's screen. It is the same link the app answers to from outside, so it starts nothing. */
    private fun openShow(context: Context, showId: String): PendingIntent {
        val intent = Intent(Intent.ACTION_VIEW, Uri.parse(ShowLink.forShow(showId)), context, MainActivity::class.java)
        return PendingIntent.getActivity(
            context,
            OPEN_REQUEST,
            intent,
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
    }

    private fun toService(context: Context, action: String, request: Int): PendingIntent =
        PendingIntent.getService(
            context,
            request,
            Intent(context, ShowService::class.java).setAction(action),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
}
