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
import androidx.core.app.NotificationManagerCompat
import androidx.core.app.ServiceCompat
import androidx.core.content.ContextCompat
import com.lightofdot.app.MainActivity
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.delay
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
 * It is started while the app is on screen (when Play is pressed), which is the only time the system lets an
 * app start one. If it cannot become a foreground service all the same, the show simply pauses off screen as
 * it did before there was a service.
 */
class ShowService : Service() {

    // Not Main.immediate: a change the view model makes must not come back into the view model while it is
    // still in the middle of making it.
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main)
    private var inForeground = false
    private var keepingAwake: Job? = null

    private val wakeLock: PowerManager.WakeLock by lazy {
        getSystemService(PowerManager::class.java)
            .newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, WAKE_LOCK_TAG)
            .apply { setReferenceCounted(false) }
    }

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
        scope.launch {
            combine(ShowRemote.nowPlaying, ShowRemote.sending) { playing, sending -> playing to sending }
                .collect { (playing, sending) -> follow(playing, sending) }
        }
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action) {
            ACTION_STOP -> ShowRemote.live?.stop()
            ACTION_DISMISSED -> ShowRemote.live?.onNotificationDismissed()
        }
        // A plain start needs nothing here: the service follows ShowRemote from onCreate on. If the system
        // ends the app there is no show left to come back to, so it is not to be started again.
        return START_NOT_STICKY
    }

    private fun follow(playing: NowPlaying?, sending: Boolean) {
        if (playing != null) {
            show(playing)
        } else {
            leaveForeground()
            // The commands that put the lights back are still going out: stay awake and alive for them.
            keepAwake(sending)
            if (!sending) stopSelf()
        }
    }

    private fun show(playing: NowPlaying) {
        val notification = ShowNotification.build(this, playing)
        if (inForeground) {
            update(notification)
        } else {
            try {
                ServiceCompat.startForeground(this, ShowNotification.ID, notification, FOREGROUND_TYPE)
            } catch (e: IllegalStateException) {
                // The app left the screen before the service got here, and from there the system refuses.
                stopSelf()
                return
            } catch (e: SecurityException) {
                stopSelf()
                return
            }
            inForeground = true
            ShowRemote.keptAlive.value = true
            ShowRemote.live?.onKeepAliveChanged()
        }
        keepAwake(!playing.paused)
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
     * The app was swiped away from the recent apps. Nobody is looking at the show any more, so it ends the
     * way Stop ends it, lights put back and all.
     */
    override fun onTaskRemoved(rootIntent: Intent?) {
        if (rootIntent?.component?.className == MainActivity::class.java.name) ShowRemote.live?.stop()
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
        super.onDestroy()
    }

    companion object {
        const val ACTION_STOP = "com.lightofdot.app.action.STOP_FROM_NOTIFICATION"
        const val ACTION_DISMISSED = "com.lightofdot.app.action.NOTIFICATION_DISMISSED"

        /** The show drives lights through a bridge on the local network. */
        private val FOREGROUND_TYPE =
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) ServiceInfo.FOREGROUND_SERVICE_TYPE_CONNECTED_DEVICE else 0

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
