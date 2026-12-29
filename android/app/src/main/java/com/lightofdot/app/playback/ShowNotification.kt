package com.lightofdot.app.playback

import android.annotation.SuppressLint
import android.app.Notification
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.graphics.drawable.Icon
import android.media.session.MediaSession
import android.net.Uri
import android.os.Build
import androidx.core.app.NotificationChannelCompat
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.ContextCompat
import com.lightofdot.app.MainActivity
import com.lightofdot.app.R
import com.lightofdot.app.assistant.ShowLink
import com.lightofdot.app.l10n.L10n

/**
 * The notification that stays up while shows play: what is playing and where, for how long, and a Stop
 * button. Tapping it opens the show's screen. What it says is worked out by [NotificationContent]; with shows
 * in several places it names the one started last and how many more there are, lists them all when it is
 * opened, and its button stops them all.
 *
 * On Android 16 and later it asks to be shown as a Live Update, which puts it at the top of the notification
 * drawer, on the lock screen and as a chip in the status bar. The system grants that only to a notification
 * that is ongoing, has a title, uses a standard style with no custom layout, is not colorized, is not a group
 * summary, and whose channel is not of minimum importance; this one is built to meet all of that. Where it is
 * not granted, or on older versions, it is an ordinary ongoing notification.
 *
 * While a show's sound is heard (spec/show-sound.md) it is a media notification instead: it belongs to the
 * sound's media session, so the system shows it with the sound's controls, on the lock screen as well, and
 * with its own choice of speakers and headphones. A media notification cannot be a Live Update.
 */
object ShowNotification {
    const val ID = 1

    /**
     * The notification for shows that only their bridges play (spec/on-the-bridge.md): the app keeps no
     * service running for them, so it is a notification of its own. It says what goes on and where, and its
     * Stop button ends it, whether or not the app is running.
     */
    const val CARRIED_ID = 2

    /** That a show gave way to another device's (spec/on-the-bridge.md, section 9). One for each place. */
    private const val GAVE_WAY_ID = 3
    private const val CHANNEL_ID = "show"
    private const val OPEN_REQUEST = 0
    private const val STOP_REQUEST = 1
    private const val DISMISS_REQUEST = 2
    private const val PAUSE_REQUEST = 3
    private const val CARRY_ON_REQUEST = 4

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

    /**
     * The notification for [status]. [session] is the media session of the sound that is heard; with it, and
     * while there is such a sound, the notification is a media one.
     */
    fun build(context: Context, status: PlayingStatus, session: MediaSession.Token? = null): Notification {
        val content = NotificationContent.of(status)
        return if (content.media && session != null) media(context, content, session) else plain(context, content)
    }

    /**
     * Shows, or takes down, the notification for what the bridges carry on by themselves. [carried] is null
     * or empty when nothing is, or when the notification of the playing shows already lists it.
     */
    @SuppressLint("MissingPermission") // Asked just before: it is only posted while the app may notify.
    fun showCarried(context: Context, carried: PlayingStatus?) {
        val manager = NotificationManagerCompat.from(context)
        if (carried == null || carried.places.isEmpty() || !canShow(context)) {
            manager.cancel(CARRIED_ID)
            return
        }
        manager.notify(CARRIED_ID, plain(context, NotificationContent.of(carried)))
    }

    /**
     * Says once, while the app is not on the screen, that the show of a place gave way to one another device
     * started there. It goes when it is tapped, which opens the app, or swiped away.
     */
    @SuppressLint("MissingPermission") // Asked just before.
    fun showGaveWay(context: Context, placeKey: String, line: String) {
        if (!canShow(context)) return
        val open = PendingIntent.getActivity(
            context,
            OPEN_REQUEST,
            Intent(context, MainActivity::class.java).setAction(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER),
            PendingIntent.FLAG_IMMUTABLE,
        )
        val notification = NotificationCompat.Builder(context, CHANNEL_ID)
            .setSmallIcon(R.drawable.ic_notification)
            .setContentText(line)
            .setStyle(NotificationCompat.BigTextStyle().bigText(line))
            .setColor(ContextCompat.getColor(context, R.color.accent))
            .setAutoCancel(true)
            .setContentIntent(open)
            .build()
        NotificationManagerCompat.from(context).notify(placeKey, GAVE_WAY_ID, notification)
    }

    /**
     * The notification for the moment between Start on a widget and the show itself, while the bridge is
     * being asked about its lights: the system wants one at once from a service that starts without a screen.
     */
    fun starting(context: Context, showName: String): Notification =
        NotificationCompat.Builder(context, CHANNEL_ID)
            .setSmallIcon(R.drawable.ic_notification)
            .setContentTitle(showName)
            .setColor(ContextCompat.getColor(context, R.color.accent))
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setShowWhen(false)
            .build()

    private fun plain(context: Context, content: NotificationContent): Notification {
        val builder = NotificationCompat.Builder(context, CHANNEL_ID)
            .setSmallIcon(R.drawable.ic_notification)
            .setContentTitle(content.title)
            .setContentText(content.text)
            .setColor(ContextCompat.getColor(context, R.color.accent))
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
            // Without this the system holds a service's notification back for ten seconds.
            .setForegroundServiceBehavior(NotificationCompat.FOREGROUND_SERVICE_IMMEDIATE)
            .setContentIntent(openShow(context, content.showId))
            .setDeleteIntent(toService(context, ShowService.ACTION_DISMISSED, DISMISS_REQUEST))
            .addAction(
                R.drawable.ic_stop,
                content.stopLabel,
                toService(context, ShowService.ACTION_STOP, STOP_REQUEST),
            )
            .setRequestPromotedOngoing(true)
            .setShortCriticalText(content.chip)

        // Opened, the notification has a line for each place. A text of several lines is one of the styles a
        // Live Update may have; a list of lines is not.
        val opened = content.lines + listOfNotNull(content.note)
        if (opened.isNotEmpty()) {
            // With one place there is no list, and the line under the title stays the first when it is opened.
            val text = if (content.lines.isEmpty()) listOf(content.text) + opened else opened
            builder.setStyle(NotificationCompat.BigTextStyle().bigText(text.joinToString("\n")))
        }
        val since = content.countingFromMs
        if (since == null) {
            builder.setShowWhen(false)
        } else {
            // Counts up from the moment the show started.
            builder.setWhen(since).setShowWhen(true).setUsesChronometer(true)
        }
        return builder.build()
    }

    /**
     * The notification while a show's sound is heard. It is built with the platform's own classes, which
     * have the media style; the buttons on it are for Android 12 and earlier, later versions draw the
     * session's own.
     */
    private fun media(context: Context, content: NotificationContent, session: MediaSession.Token): Notification {
        val toggle = if (content.sounding) {
            action(context, R.drawable.ic_pause, L10n.showPause, ShowService.ACTION_PAUSE_SOUND, PAUSE_REQUEST)
        } else {
            action(context, R.drawable.ic_play, L10n.showCarryOn, ShowService.ACTION_CARRY_ON_SOUND, CARRY_ON_REQUEST)
        }
        val builder = Notification.Builder(context, CHANNEL_ID)
            .setSmallIcon(R.drawable.ic_notification)
            .setContentTitle(content.title)
            .setContentText(content.text)
            .setColor(ContextCompat.getColor(context, R.color.accent))
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setShowWhen(false)
            .setVisibility(Notification.VISIBILITY_PUBLIC)
            .setContentIntent(openShow(context, content.showId))
            .setDeleteIntent(toService(context, ShowService.ACTION_DISMISSED, DISMISS_REQUEST))
            .addAction(toggle)
            .addAction(action(context, R.drawable.ic_stop, content.stopLabel, ShowService.ACTION_STOP, STOP_REQUEST))
            .setStyle(Notification.MediaStyle().setMediaSession(session).setShowActionsInCompactView(0, 1))
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            builder.setForegroundServiceBehavior(Notification.FOREGROUND_SERVICE_IMMEDIATE)
        }
        return builder.build()
    }

    private fun action(context: Context, icon: Int, label: String, action: String, request: Int): Notification.Action =
        Notification.Action.Builder(Icon.createWithResource(context, icon), label, toService(context, action, request)).build()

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
