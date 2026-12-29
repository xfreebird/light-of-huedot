package com.lightofdot.app.playback

import android.annotation.SuppressLint
import android.app.Notification
import android.app.NotificationManager
import android.app.Service
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import android.os.PowerManager
import android.widget.Toast
import androidx.core.app.NotificationManagerCompat
import androidx.core.app.ServiceCompat
import androidx.core.content.ContextCompat
import com.lightofdot.app.AppHost
import com.lightofdot.app.MainActivity
import com.lightofdot.app.assistant.ShowLink
import com.lightofdot.app.l10n.L10n
import com.lightofdot.app.widget.Widgets
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch

/**
 * Keeps the app running, and its notification up, while a show plays. The show itself stays with the view
 * model: this service is what lets it go on when the app is behind other apps or the screen is off, and the
 * notification is the way to stop it from there.
 *
 * It follows [ShowRemote]: while there is something to show it is a foreground service with that
 * notification; when there is nothing left to show it takes the notification down, waits for the commands
 * that put the lights back to go out, and stops.
 *
 * It is started while the app is on screen (when Play is pressed), or by Start on a widget
 * (spec/widgets.md), which are the times the system lets an app start one. From a widget there may be no
 * screen of the app at all: the service then asks [AppHost] for the view model, has it play the show, and
 * lets it go when nothing plays any more. If it cannot become a foreground service all the same, the app
 * cannot keep playing off screen: the bridge then carries the show on, or the show pauses as it did before
 * there was a service.
 *
 * When it is being ended without Stop having been pressed, the shows go on without the app
 * (spec/on-the-bridge.md, section 4): the app was swiped away from the recent apps, its last screen was
 * closed or the device shuts down, and every place is handed over to its bridge before the service lets go.
 * It is also what the Stop button of the notification reaches when no screen of the app exists and only
 * bridges play: it then stops those.
 *
 * It is a service of the "connected device" kind, for the lights, and while a show's sound is heard
 * (spec/show-sound.md) of the "media playback" kind as well, which is what lets the sound go on, and ask for
 * the device's sound again after a call, with the screen locked.
 */
class ShowService : Service() {

    // Not Main.immediate: a change the view model makes must not come back into the view model while it is
    // still in the middle of making it.
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main)
    private var inForeground = false

    /** The kinds of foreground service this one is right now: for the lights, and for a sound when there is one. */
    private var foregroundKinds = 0
    private var keepingAwake: Job? = null

    private val wakeLock: PowerManager.WakeLock by lazy {
        getSystemService(PowerManager::class.java)
            .newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, WAKE_LOCK_TAG)
            .apply { setReferenceCounted(false) }
    }

    private var following: Job? = null

    /** How many shows a widget asked for that are not playing yet, because their bridge is being asked. */
    private val starting = MutableStateFlow(0)
    private var lastStartId = 0

    /** The user switched the app's notifications, or this kind of them, off or on in the system settings. */
    private val blockStateReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            ShowRemote.live?.onKeepAliveChanged()
        }
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        ShowNotification.createChannel(this)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            val filter = IntentFilter().apply {
                addAction(NotificationManager.ACTION_APP_BLOCK_STATE_CHANGED)
                addAction(NotificationManager.ACTION_NOTIFICATION_CHANNEL_BLOCK_STATE_CHANGED)
            }
            ContextCompat.registerReceiver(this, blockStateReceiver, filter, ContextCompat.RECEIVER_NOT_EXPORTED)
        }
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        lastStartId = startId
        when (intent?.action) {
            ACTION_PLAY -> playFromWidget(ShowLink.showId(intent.dataString), ShowLink.place(intent.dataString))
            // The notification has one Stop button, so it stops the shows of every place, and what the
            // bridges carry on with them. Without a screen of the app only bridges play, and it stops those.
            ACTION_STOP -> (ShowRemote.live ?: StoredShows(this)).stop()
            ACTION_DISMISSED -> ShowRemote.live?.onNotificationDismissed()
            ACTION_PAUSE_SOUND -> ShowRemote.live?.pauseSoundingShow()
            ACTION_CARRY_ON_SOUND -> ShowRemote.live?.carryOnSoundingShow()
        }
        // If the system ends the app in the middle of a show there is no show left here to come back to. The
        // service is started once more all the same, without an intent: the widgets still say that the show
        // plays, and are told what is true. Then it ends by itself.
        if (intent == null) scope.launch { ShowRemote.whileWorking { Widgets.refresh(this@ShowService) } }
        // The service follows ShowRemote from its first start on, and only once what it was started for has
        // been done: a Stop for what a bridge carries has then said that requests are on their way, and the
        // service does not end before they are out.
        if (following == null) {
            following = scope.launch {
                combine(ShowRemote.nowPlaying, ShowRemote.sending, ShowRemote.working, starting) { playing, sending, working, starting ->
                    Triple(playing, sending || working > 0, starting > 0)
                }.collect { (playing, busy, starting) -> follow(playing, busy, starting) }
            }
        }
        return START_STICKY
    }

    /**
     * Start, on a widget. The system wants the notification at once, before the bridge has been asked
     * anything. The show then starts as with the app's own Play button; when it does not, a short line says
     * why, because nothing else appears on the screen.
     */
    private fun playFromWidget(showId: String?, placeKey: String?) {
        val show = StoredShows(this).shows.firstOrNull { it.id == showId && !it.listens }
        val setUp = AppHost.isSetUp(this)
        val app = if (show != null && setUp) AppHost.withoutScreen(application) else null
        if (!inForeground) {
            // The sound's kind is asked for right away when there will be one: later, from behind other
            // apps, the system may refuse to add it.
            val kinds = if (show != null && app?.wouldSound(show.id) == true) LIGHTS_KIND or SOUND_KIND else LIGHTS_KIND
            if (!enterForeground(ShowNotification.starting(this, show?.name ?: L10n.appName), kinds)) return
        }
        if (show == null || app == null) {
            // The widget is out of date: the show is gone, or the bridge.
            if (!setUp) say(L10n.widgetConnectFirst)
            Widgets.changed(this)
            scope.launch { followNow() }
            return
        }
        starting.value += 1
        scope.launch {
            try {
                app.playFromWidget(show.id, placeKey)?.let { say(it) }
            } finally {
                starting.value -= 1
                Widgets.changed(this@ShowService)
                followNow()
            }
        }
    }

    private fun say(line: String) = Toast.makeText(applicationContext, line, Toast.LENGTH_LONG).show()

    /**
     * Looks once more at what there is to do. A start that came to nothing may leave everything as it was
     * before it, and then nobody else says that the notification can go.
     */
    private fun followNow() = follow(
        ShowRemote.nowPlaying.value,
        ShowRemote.sending.value || ShowRemote.working.value > 0,
        starting.value > 0,
    )

    private fun follow(playing: PlayingStatus?, sending: Boolean, starting: Boolean) {
        if (playing != null) {
            show(playing)
        } else if (starting) {
            // The notification of the show that is about to start is up. The bridge is being asked meanwhile.
            keepAwake(true)
        } else {
            leaveForeground()
            // The commands that put the lights back are still going out: stay awake and alive for them.
            keepAwake(sending)
            // Only if nothing was asked of the service since: Start on a widget may be on its way to it.
            if (!sending) stopSelf(lastStartId)
        }
    }

    private fun show(playing: PlayingStatus) {
        val notification = ShowNotification.build(this, playing, ShowRemote.mediaSession)
        val kinds = if (playing.sound != null) LIGHTS_KIND or SOUND_KIND else LIGHTS_KIND
        if (inForeground && kinds == foregroundKinds) {
            update(notification)
        } else {
            when {
                enterForeground(notification, kinds) -> Unit
                // Only its kind could not be changed from behind other apps, where a sound came or went:
                // the service stays what it was and shows the new notification.
                inForeground -> update(notification)
                // The app left the screen before the service got here, and from there the system refuses.
                else -> {
                    stopSelf()
                    return
                }
            }
        }
        keepAwake(!playing.allPaused)
    }

    /** Becomes a foreground service of these [kinds] with this notification. Returns false when the system refuses. */
    private fun enterForeground(notification: Notification, kinds: Int): Boolean {
        try {
            ServiceCompat.startForeground(this, ShowNotification.ID, notification, kinds)
        } catch (e: IllegalStateException) {
            return false
        } catch (e: SecurityException) {
            return false
        }
        foregroundKinds = kinds
        if (!inForeground) {
            inForeground = true
            ShowRemote.keptAlive.value = true
            ShowRemote.live?.onKeepAliveChanged()
        }
        return true
    }

    @SuppressLint("MissingPermission") // The service runs only while the notification can be shown.
    private fun update(notification: Notification) {
        if (ShowNotification.canShow(this)) {
            NotificationManagerCompat.from(this).notify(ShowNotification.ID, notification)
        }
    }

    private fun leaveForeground() {
        if (!inForeground) return
        ServiceCompat.stopForeground(this, ServiceCompat.STOP_FOREGROUND_REMOVE)
        inForeground = false
        foregroundKinds = 0
        ShowRemote.keptAlive.value = false
        ShowRemote.live?.onKeepAliveChanged()
    }

    /**
     * Holds the processor awake while a show is sending. A foreground service keeps the app from being
     * stopped, but not the device from going to sleep once the screen is off, and a sleeping device sends
     * nothing: the show would freeze until the device next wakes. A show that is paused holds nothing.
     *
     * The lock is taken for a limited time and taken again while the show goes on, so it cannot outlive the
     * show by more than that time whatever happens to the app.
     */
    private fun keepAwake(wanted: Boolean) {
        if (wanted == (keepingAwake != null)) return
        keepingAwake?.cancel()
        keepingAwake = null
        if (wanted) {
            keepingAwake = scope.launch {
                while (isActive) {
                    wakeLock.acquire(WAKE_LOCK_MS)
                    delay(WAKE_LOCK_RENEW_MS)
                }
            }
        } else if (wakeLock.isHeld) {
            wakeLock.release()
        }
    }

    /**
     * The app was swiped away from the recent apps. Nobody pressed Stop, so the shows go on: every place is
     * handed over to its bridge, which carries the show on by itself. What cannot be handed over (a show
     * that follows sound, a show the person paused, everything when shows are not to go on without the app)
     * ends the way Stop ends it, lights put back and all, as all of them did before.
     */
    override fun onTaskRemoved(rootIntent: Intent?) {
        if (rootIntent?.component?.className == MainActivity::class.java.name) ShowRemote.live?.leave()
        super.onTaskRemoved(rootIntent)
    }

    override fun onDestroy() {
        scope.cancel()
        if (wakeLock.isHeld) wakeLock.release()
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) unregisterReceiver(blockStateReceiver)
        if (inForeground) {
            inForeground = false
            ShowRemote.keptAlive.value = false
            ShowRemote.live?.onKeepAliveChanged()
        }
        AppHost.serviceGone()
        super.onDestroy()
    }

    companion object {
        /** Start, on a widget. The intent's data is the link of `ShowLink.forPlaying`. */
        const val ACTION_PLAY = "com.lightofdot.app.action.PLAY_FROM_WIDGET"
        const val ACTION_STOP = "com.lightofdot.app.action.STOP_FROM_NOTIFICATION"
        const val ACTION_DISMISSED = "com.lightofdot.app.action.NOTIFICATION_DISMISSED"
        const val ACTION_PAUSE_SOUND = "com.lightofdot.app.action.PAUSE_FROM_NOTIFICATION"
        const val ACTION_CARRY_ON_SOUND = "com.lightofdot.app.action.CARRY_ON_FROM_NOTIFICATION"

        /** The show drives lights through a bridge on the local network. */
        private val LIGHTS_KIND =
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) ServiceInfo.FOREGROUND_SERVICE_TYPE_CONNECTED_DEVICE else 0

        /** A show's sound is heard: the service plays media as well. */
        private val SOUND_KIND =
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PLAYBACK else 0

        private const val WAKE_LOCK_TAG = "LightOfHuedot:show"
        private const val WAKE_LOCK_MS = 10 * 60 * 1_000L
        private const val WAKE_LOCK_RENEW_MS = 5 * 60 * 1_000L

        /**
         * Starts the service. Call it while the app is on screen. Returns false when the system would not
         * start it, which is what happens from behind other apps.
         */
        fun start(context: Context): Boolean = try {
            context.startService(Intent(context, ShowService::class.java))
            true
        } catch (e: IllegalStateException) {
            false
        } catch (e: SecurityException) {
            false
        }
    }
}
