package com.lightofdot.app.playback

import android.content.Context
import com.lightofdot.app.data.BridgeKeys
import com.lightofdot.app.data.SecretStore
import com.lightofdot.app.data.Storage
import com.lightofdot.app.hue.BridgeTrust
import com.lightofdot.app.hue.CommandQueue
import com.lightofdot.app.hue.HttpsTransport
import com.lightofdot.app.hue.HueApi
import com.lightofdot.app.shows.ShowCatalog
import com.lightofdot.app.shows.ShowConfig
import com.lightofdot.app.shows.ShowTuning
import com.lightofdot.app.widget.WidgetFacts
import com.lightofdot.app.widget.WidgetMemory
import com.lightofdot.app.widget.Widgets
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.launch

/**
 * Answers for the app while there is no view model, which is when an assistant reaches it without the app
 * having been opened, or when Stop is pressed on the notification of a show a bridge carries on. It knows
 * the shows and their settings from what the app has stored. The app itself plays nothing then, and nothing
 * can be started: a show is sent by the app while it runs.
 *
 * What can be going on then is what this device handed over to a bridge (spec/on-the-bridge.md): those places
 * are playing, and Stop ends them from here as it does from the app's screens.
 */
class StoredShows(context: Context) : ShowPlayer {

    private val context = context.applicationContext
    private val storage = Storage(context)
    private val carried = CarriedPlaces(context)

    override val shows: List<ShowConfig>
        get() = ShowCatalog.all + storage.loadCustomShows().map { it.toConfig() }

    /** Which rooms the bridge has is only known once the app has asked it, with a screen up. */
    override val places: List<PlaceInfo> get() = emptyList()

    /** The places a bridge carries a show on in. Demo mode has no bridge, and nothing plays without the app. */
    override val playing: List<NowPlaying>
        get() {
            val names = shows.associate { it.id to it.name }
            return carriedHere().map { it.describe(names[it.showId]) }
        }

    /**
     * What the widgets say while the app does not run. The places are the ones the app knew when it last ran.
     * Nothing is taken from then about what plays: without the app only a bridge can be playing.
     */
    fun forWidgets(): WidgetFacts {
        val memory = WidgetMemory(context)
        return WidgetFacts(
            ready = storage.demo || storage.loadBridges().isNotEmpty(),
            shows = shows,
            places = memory.places,
            currentPlace = if (storage.demo) memory.currentPlace else storage.currentPlace,
            playing = playing,
        )
    }

    override fun brightnessOf(showId: String): Double =
        storage.loadTuning(showId)?.brightness ?: ShowTuning.DEFAULT_BRIGHTNESS

    override fun changeBrightness(showId: String, brightness: Double) {
        val tuning = storage.loadTuning(showId) ?: ShowTuning()
        storage.saveTuning(
            showId,
            tuning.copy(brightness = brightness.coerceIn(ShowTuning.MIN_BRIGHTNESS, ShowTuning.MAX_BRIGHTNESS)),
        )
    }

    override suspend fun play(showId: String, place: String?): PlayOutcome =
        if (storage.demo || storage.loadBridges().isNotEmpty()) PlayOutcome.NeedsAppOnScreen else PlayOutcome.NotSetUp

    /**
     * The app plays nothing then, so what there is to stop is what a bridge carries on: the place that is
     * named, by its id, or every place when none is. The lights are put back, or left in the show's colours,
     * as Settings says. A place stays remembered until the bridge has taken the requests, so
     * one that could not be reached still shows its show as going on.
     */
    override fun stop(place: String?): Int {
        val which = carriedHere().filter { place == null || it.key == place }
        if (which.isEmpty()) return 0
        val restore = storage.restoreOnStop
        val bridges = storage.loadBridges().associateBy { it.id }
        val keys = BridgeKeys(SecretStore(context), storage.formerBridgeId)
        // The service keeps the app alive until the requests are out, where the system lets it start.
        ShowService.start(context)
        for ((bridgeId, itsPlaces) in which.groupBy { it.place.bridgeId }) {
            val bridge = bridges[bridgeId] ?: continue
            val key = keys.get(bridgeId) ?: continue
            val api = HueApi(HttpsTransport(bridge.host, BridgeTrust(bridge.fingerprint)), key)
            // One queue for the bridge, with the pace a bridge takes requests at.
            val queue = CommandQueue(scope, send = { command -> api.send(command) })
            for (carriedPlace in itsPlaces) {
                scope.launch {
                    ShowRemote.whileWorking {
                        if (endCarried(carriedPlace, restore) { command -> queue.deliver(command) }) {
                            carried.remove(listOf(carriedPlace.key))
                        }
                        showWhatIsLeft()
                    }
                }
            }
        }
        return which.size
    }

    private fun carriedHere(): List<CarriedPlace> {
        if (storage.demo) return emptyList()
        val paired = storage.loadBridges().map { it.id }.toSet()
        return carried.load().filter { !it.demo && it.place.bridgeId in paired }
    }

    /** The notification of what the bridges carry on says what is left, or goes when nothing is. */
    private fun showWhatIsLeft() {
        Widgets.changed(context)
        // Screens that opened in the meantime say it themselves.
        if (ShowRemote.live != null) return
        val left = playing
        ShowNotification.showCarried(context, if (left.isEmpty()) null else PlayingStatus(left))
    }

    private companion object {
        /** Outlives whoever asked: the requests still have to go out when the answer has been given. */
        val scope by lazy { CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate) }
    }
}

/** A place a bridge carries a show on in, as the notification and assistants describe it. */
fun CarriedPlace.describe(showName: String? = null) = NowPlaying(
    showId = showId,
    // The name the show has now, when it is known: it may have been renamed since.
    showName = showName ?: this.showName,
    placeId = key,
    placeName = placeName,
    demo = demo,
    lightCount = if (demo) place.lightIds.size else lights.size,
    paused = false,
    listens = false,
    startedAtMs = startedAtMs,
    onBridge = !demo,
)
