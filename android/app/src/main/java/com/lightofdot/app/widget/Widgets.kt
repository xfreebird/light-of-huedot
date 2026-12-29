package com.lightofdot.app.widget

import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.BroadcastReceiver
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.os.Bundle
import com.lightofdot.app.assistant.ShowLink
import com.lightofdot.app.playback.ShowNotification
import com.lightofdot.app.playback.ShowRemote
import com.lightofdot.app.playback.StoredShows
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withTimeoutOrNull

/** The widget with one show. */
class ShowWidget : WidgetProvider(WidgetKind.SHOW)

/** The widget with four shows and what plays. */
class ShowsWidget : WidgetProvider(WidgetKind.SHOWS)

/** What the home screen asks of a widget: to be drawn, to be drawn in another size, to be forgotten. */
abstract class WidgetProvider(private val kind: WidgetKind) : AppWidgetProvider() {

    override fun onUpdate(context: Context, manager: AppWidgetManager, widgetIds: IntArray) {
        finishing { Widgets.draw(context, kind, widgetIds) }
    }

    override fun onAppWidgetOptionsChanged(context: Context, manager: AppWidgetManager, widgetId: Int, options: Bundle) {
        finishing { Widgets.draw(context, kind, intArrayOf(widgetId)) }
    }

    override fun onDeleted(context: Context, widgetIds: IntArray) = WidgetMemory(context).forget(widgetIds)
}

/**
 * Stop, on a widget. It is a broadcast and not the service, because the app may not be running at all while a
 * bridge carries a show on, and the system does not let a widget start a service in the background then. It
 * takes the way every Stop takes, and the app is kept alive until the bridge has heard of it.
 */
class WidgetStopReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != ACTION_STOP) return
        // Without a place it is the Stop over the four shows, which stops every show.
        val place = ShowLink.place(intent.dataString)
        (ShowRemote.live ?: StoredShows(context)).stop(place)
        finishing {
            withTimeoutOrNull(MAX_WAIT_MS) {
                combine(ShowRemote.sending, ShowRemote.working) { sending, working -> !sending && working == 0 }.first { it }
            }
            Widgets.refresh(context)
        }
    }

    companion object {
        const val ACTION_STOP = "com.lightofdot.app.action.STOP_FROM_WIDGET"

        /** The system allows a broadcast ten seconds. */
        private const val MAX_WAIT_MS = 8_000L
    }
}

/** Lets a broadcast finish [work], which takes longer than the call. */
private fun BroadcastReceiver.finishing(work: suspend () -> Unit) {
    val waited = goAsync()
    Widgets.scope.launch {
        try {
            work()
        } finally {
            // Null when it was not the system that called, as in a test.
            waited?.finish()
        }
    }
}

/**
 * Keeps the widgets on the home screen true (spec/widgets.md, section 4). The app says [changed] whenever
 * something they show may be different; they ask nobody by themselves and have no timetable.
 *
 * What they show is asked for at the moment they are drawn: of the view model while there is one, and
 * otherwise of what is stored, where nothing plays but what a bridge carries on. So a widget that is drawn
 * after the app was ended in the middle of a show says that the show does not play.
 */
object Widgets {
    /** Outlives whoever said that something changed. */
    internal val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main)

    private var soon: Job? = null
    private val oneAtATime = Mutex()

    /**
     * What each widget shows now, and whether the app may notify, which decides what its Start does. One that
     * would be the same is not sent again.
     */
    private val shown = HashMap<Int, Pair<WidgetContent, Boolean>>()

    /** Something the widgets show may have changed. Several changes at one time are one drawing. */
    fun changed(context: Context) {
        if (soon != null) return
        val app = context.applicationContext
        soon = scope.launch {
            delay(SOON_MS)
            // What changes from here on is a change of its own.
            soon = null
            refresh(app)
        }
    }

    /** Draws every widget that no longer shows what is true. */
    suspend fun refresh(context: Context) {
        val manager = AppWidgetManager.getInstance(context) ?: return
        oneAtATime.withLock {
            val facts = facts(context)
            for (kind in WidgetKind.entries) {
                for (id in manager.getAppWidgetIds(ComponentName(context, kind.provider))) {
                    val content = WidgetContent.of(kind, WidgetMemory(context).choice(id), facts)
                    if (shown[id] != content to ShowNotification.canShow(context)) send(context, manager, kind, id, content)
                }
            }
        }
    }

    /** Draws these widgets, whatever they show: they are new, or have another size, or their choice changed. */
    suspend fun draw(context: Context, kind: WidgetKind, widgetIds: IntArray) {
        val manager = AppWidgetManager.getInstance(context) ?: return
        oneAtATime.withLock {
            val facts = facts(context)
            for (id in widgetIds) {
                send(context, manager, kind, id, WidgetContent.of(kind, WidgetMemory(context).choice(id), facts))
            }
        }
    }

    private suspend fun send(context: Context, manager: AppWidgetManager, kind: WidgetKind, id: Int, content: WidgetContent) {
        manager.updateAppWidget(id, WidgetViews.build(context, kind, content, manager.getAppWidgetOptions(id)))
        shown[id] = content to ShowNotification.canShow(context)
    }

    /** What is true now. The places are written down while the app knows them, for when it does not run. */
    fun facts(context: Context): WidgetFacts {
        val live = ShowRemote.live ?: return StoredShows(context).forWidgets()
        return live.forWidgets().also { WidgetMemory(context).keepPlaces(it.places, it.currentPlace) }
    }

    /** The kind of a widget on the home screen, or null when [widgetId] is not one of this app's. */
    fun kindOf(context: Context, widgetId: Int): WidgetKind? {
        val provider = AppWidgetManager.getInstance(context)?.getAppWidgetInfo(widgetId)?.provider ?: return null
        return WidgetKind.entries.firstOrNull { ComponentName(context, it.provider) == provider }
    }

    private val WidgetKind.provider: Class<out WidgetProvider>
        get() = when (this) {
            WidgetKind.SHOW -> ShowWidget::class.java
            WidgetKind.SHOWS -> ShowsWidget::class.java
        }

    private const val SOON_MS = 100L
}
