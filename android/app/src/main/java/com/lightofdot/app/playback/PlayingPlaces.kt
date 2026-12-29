package com.lightofdot.app.playback

import com.lightofdot.app.hue.HueCommand
import com.lightofdot.app.hue.HueGroup
import com.lightofdot.app.hue.HueLight
import com.lightofdot.app.shows.HueShowOutput
import com.lightofdot.app.shows.ShowConfig
import com.lightofdot.app.shows.ShowEngine
import com.lightofdot.app.shows.ShowLoad
import com.lightofdot.app.shows.ShowTuning
import com.lightofdot.app.sound.SoundReading
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

/** A show playing in one place: a room or a zone of a bridge, or all the lights of one. */
class PlaceSession internal constructor(
    val place: HueGroup,
    val config: ShowConfig,
    val engine: ShowEngine,
    /** What turns the show's frames into commands for the place's lights; null in demo mode. */
    internal val output: HueShowOutput?,
    /** When the show started here, on the wall clock. */
    val startedAtMs: Long,
    /** Counts the starts, so a show started later has the higher number. */
    val order: Long,
    /** The person paused this show, from the controls of its sound. It waits until they carry on. */
    val pausedByUser: Boolean = false,
) {
    internal fun paused(byUser: Boolean) =
        PlaceSession(place, config, engine, output, startedAtMs, order, pausedByUser = byUser)
}

/**
 * The shows that are playing, one for each place at most (spec/rooms.md), on however many bridges the places
 * are (spec/bridges.md). It decides which show has to stop when one starts, what happens to the lights of a
 * show that stops, and how the shows of a bridge share that bridge.
 *
 * The rules it keeps:
 * - a light is driven by one show at most, so starting a show in a place first stops the show of every other
 *   place that shares a light with it;
 * - the lights of a stopped place that the new place did not take are put back; the ones it took keep the
 *   record of how they were before any show, and are put back when the new place stops;
 * - starting or stopping in one place drops only the waiting commands of that place;
 * - every show paces itself by all the lights that are being driven on its own bridge, not only its own;
 * - eight seconds after a show was started in a place, its lights are told once more what the show last told
 *   them, because a device that gave way to it may have had the last word (spec/on-the-bridge.md, section 9);
 * - each bridge is by itself: places of different bridges share no light, no queue and no budget, and what
 *   is kept about a light is kept for its bridge.
 *
 * [submit] hands a command to the queue of the bridge it names and [drop] takes waiting commands out of that
 * queue by their keys. [onChange] is called whenever the list of playing places has changed, and before a new
 * show sends its first frame. Everything here runs on one thread, the app's main thread.
 */
class PlayingPlaces(
    private val scope: CoroutineScope,
    private val submit: (bridgeId: String, HueCommand) -> Unit = { _, _ -> },
    private val drop: (bridgeId: String, Collection<String>) -> Unit = { _, _ -> },
    private val clock: () -> Long = System::currentTimeMillis,
    /** A clock that only runs forward, for how much of a light's fade is left. */
    private val uptime: () -> Long = { System.nanoTime() / 1_000_000 },
    private val onChange: () -> Unit = {},
) {
    /** What it takes to start a show in a place. */
    class Start(
        val place: HueGroup,
        val config: ShowConfig,
        val tuning: ShowTuning,
        /** The lights of the place in dot order. Null in demo mode, which plays on the screen only. */
        val lights: List<HueLight>?,
        /** Whether the lights of a show that has to make way are put back. */
        val restore: Boolean,
        /** Asks the bridge how every light is now. Called only when a light of the place has no record yet. */
        val fetch: (suspend () -> List<HueLight>)? = null,
        /** What a show that listens hears. */
        val soundSource: (() -> SoundReading)? = null,
        /**
         * How lights of the place were before any show, kept from a show that a bridge carried on in the
         * meantime (spec/on-the-bridge.md): they are not asked for again, where the bridge would describe
         * them in the middle of their drift.
         */
        val before: List<HueLight> = emptyList(),
        /** When the show started, for one the app takes over again and that has played all along. */
        val startedAtMs: Long? = null,
        /** Lights of the place may be drifting by themselves: the show's first frame reaches each light. */
        val drifting: Boolean = false,
    )

    private class Waiting(val place: HueGroup, val turn: Int)

    private val playing = ArrayList<PlaceSession>()
    private var starts = 0L
    private var turns = 0

    /** A place whose show is waiting for the bridge to say how its lights are. */
    private var waiting: Waiting? = null

    private val recordsByBridge = HashMap<String, LightRecords>()

    /** How the lights of one bridge were before any show, for as long as a show has them. */
    fun records(bridgeId: String = ""): LightRecords = recordsByBridge.getOrPut(bridgeId) { LightRecords() }

    /** The playing places in the order their shows were started. */
    val sessions: List<PlaceSession> get() = playing.toList()

    /** The show of a place, which is named by its key ([HueGroup.key]). */
    fun sessionIn(placeKey: String?): PlaceSession? = playing.firstOrNull { it.place.key == placeKey }

    /** The places whose shows stop when one starts in [place]: every other place that shares a light with it. */
    fun inTheWayOf(place: HueGroup): List<PlaceSession> =
        playing.filter { it.place.key != place.key && it.place.sharesLightsWith(place) }

    /**
     * Starts a show in a place, in place of the show that plays there and of every show that shares a light
     * with it. Returns the new session, or null when the place was stopped again while the bridge was being
     * asked about its lights. An error from the bridge is passed on; by then the shows that made way have
     * stopped and their lights have been put back.
     */
    suspend fun start(request: Start): PlaceSession? {
        val place = request.place
        // One start at a time: a place still waiting for the bridge gives way to this one.
        waiting?.let { giveUp(it, request.restore) }
        val mine = Waiting(place, ++turns)
        waiting = mine
        if (makeWay(place, request.restore)) {
            shareTheBudget()
            onChange()
        }

        val lights = request.lights
        var drifting = request.drifting
        if (lights != null) {
            val records = records(place.bridgeId)
            val ids = lights.map { it.id }
            records.take(ids, request.before)
            var fresh = emptyList<HueLight>()
            if (records.missing(ids).isNotEmpty()) {
                try {
                    fresh = request.fetch?.invoke() ?: emptyList()
                } catch (e: Throwable) {
                    if (waiting !== mine) return null
                    giveUp(mine, request.restore)
                    throw e
                }
                // Stopped, or another show started, while the bridge was answering.
                if (waiting !== mine) return null
            }
            records.take(ids, fresh)
            // Another device may have handed a show over here: its lights drift until each is told otherwise.
            if (fresh.any { it.drifts && it.id in ids }) drifting = true
        }
        waiting = null

        val output = lights?.let { HueShowOutput(it, place.groupedLightId, uptime) { command -> submit(place.bridgeId, command) } }
        if (drifting) output?.reachEachLightNext()
        val engine = ShowEngine(
            config = request.config,
            count = lights?.size ?: place.lightIds.size,
            groupAvailable = place.groupedLightId != null,
            output = output?.let { out -> { frame -> out.apply(frame) } },
        )
        engine.speed = request.tuning.speed
        engine.brightness = request.tuning.brightness
        if (request.config.listens) engine.soundSource = request.soundSource
        val session = PlaceSession(place, request.config, engine, output, request.startedAtMs ?: clock(), ++starts)
        playing += session
        shareTheBudget()
        onChange()
        // Whoever was told may have ended the show again, or paused it before its first frame.
        if (playing.none { it.order == session.order }) return null
        engine.start(scope)
        // A show that is taken over again has been playing all along: nobody gave way to it just now.
        if (output != null && request.startedAtMs == null) tellAgainLater(session, output)
        return session
    }

    private fun tellAgainLater(session: PlaceSession, output: HueShowOutput) {
        scope.launch {
            delay(TELL_AGAIN_AFTER_MS)
            // Ended, held, or on its way to its bridge by now: then nothing more is said to its lights.
            if (sessionIn(session.place.key)?.order == session.order && !session.engine.isPaused) output.tellAgain()
        }
    }

    /** Stops the show of one place and, when [restore], puts its lights back. Returns false when none played. */
    fun stop(placeKey: String, restore: Boolean): Boolean {
        var stopped = false
        val pending = waiting
        if (pending != null && pending.place.key == placeKey) {
            giveUp(pending, restore)
            stopped = true
        }
        val session = sessionIn(placeKey)
        if (session != null) {
            end(session, restore)
            stopped = true
        }
        if (stopped) {
            shareTheBudget()
            onChange()
        }
        return stopped
    }

    /** Stops every show. Returns how many places were playing or about to. */
    fun stopAll(restore: Boolean): Int {
        var stopped = 0
        waiting?.let {
            giveUp(it, restore)
            stopped += 1
        }
        for (session in playing.toList()) {
            end(session, restore)
            stopped += 1
        }
        if (stopped > 0) onChange()
        return stopped
    }

    /**
     * Stops the shows of one bridge's places, and only those: the bridge was disconnected, or it stopped
     * answering. The shows on the other bridges play on. Returns how many places were playing or about to.
     */
    fun stopBridge(bridgeId: String, restore: Boolean): Int {
        var stopped = 0
        waiting?.takeIf { it.place.bridgeId == bridgeId }?.let {
            giveUp(it, restore)
            stopped += 1
        }
        for (session in playing.filter { it.place.bridgeId == bridgeId }) {
            end(session, restore)
            stopped += 1
        }
        if (stopped > 0) onChange()
        return stopped
    }

    /**
     * The bridge carries the show of a place on by itself (spec/on-the-bridge.md, section 4): the show ends
     * here, and its lights are neither put back nor remembered, because what they were before goes with the
     * place. [notCarried] are the lights of the place that nothing carries, such as a light of the whole home
     * that is in no room: those are put back as at any stop. Returns false when no show played there.
     */
    fun handedOver(placeKey: String, notCarried: Collection<String>, restore: Boolean): Boolean {
        val session = sessionIn(placeKey) ?: return false
        letGo(session)
        val left = notCarried.toSet()
        putBack(session.place.bridgeId, session.place.lightIds.filter { it in left }, restore)
        records(session.place.bridgeId).forget(session.place.lightIds.filter { it !in left })
        shareTheBudget()
        onChange()
        return true
    }

    /**
     * Another device started a show in a place, or in one that shares lights with it, and has the lights now
     * (spec/on-the-bridge.md, section 9): the show ends here, what still waits for its lights is dropped, no
     * light is put back, and how they were before is forgotten. Returns false when no show played there.
     */
    fun giveWay(placeKey: String): Boolean {
        val session = sessionIn(placeKey) ?: return false
        letGo(session)
        records(session.place.bridgeId).forget(session.place.lightIds)
        shareTheBudget()
        onChange()
        return true
    }

    /** The show ends here and nothing more is said to its lights. */
    private fun letGo(session: PlaceSession) {
        session.engine.stop()
        playing.remove(session)
        drop(session.place.bridgeId, session.place.commandKeys)
    }

    /**
     * A place that was about to be handed over is with the app after all: its lights may have begun to drift,
     * so the show tells every light everything again.
     */
    fun takenBack(placeKey: String) {
        sessionIn(placeKey)?.output?.startOver()
    }

    /** The person paused the show of a place, or lets it carry on. Whoever listens to [onChange] acts on it. */
    fun pauseByUser(placeKey: String, paused: Boolean): Boolean {
        val index = playing.indexOfFirst { it.place.key == placeKey }
        if (index < 0 || playing[index].pausedByUser == paused) return false
        playing[index] = playing[index].paused(paused)
        onChange()
        return true
    }

    /**
     * Tells every show how much its bridge has to do: all the lights of the places of that bridge that are
     * sending, and how many of them send room commands. The bridges do not share a budget, so what plays on
     * another bridge does not count. Call it after a show was paused or carried on.
     */
    fun shareTheBudget() {
        for ((_, onBridge) in playing.groupBy { it.place.bridgeId }) {
            val sending = onBridge.filter { !it.engine.isPaused }
            val load = ShowLoad(
                lights = sending.sumOf { it.engine.count },
                groups = sending.count { it.engine.groupAvailable && it.engine.count > 1 },
            )
            for (session in onBridge) session.engine.load = load
        }
    }

    /** A command reached the bridge [bridgeId]. */
    fun commandSent(command: HueCommand, bridgeId: String = "") {
        settled(command, bridgeId)
    }

    /**
     * A command is done with. When it gave a light that was off before the show its colour and brightness
     * back, the command that switches the light off again goes out now, and not before.
     */
    private fun settled(command: HueCommand, bridgeId: String) {
        records(bridgeId).settled(command)?.let { submit(bridgeId, it) }
    }

    /**
     * A command did not reach the bridge [bridgeId]: the show that sent it sends those lights their whole
     * state next time.
     */
    fun commandFailed(command: HueCommand, bridgeId: String = "") {
        settled(command, bridgeId)
        val owner = playing.firstOrNull { session ->
            val place = session.place
            place.bridgeId == bridgeId && when (command.resource) {
                HueCommand.GROUPED_LIGHT -> place.groupedLightId == command.id
                HueCommand.LIGHT -> command.id in place.lightIds
                // A request about a scene is nobody's frame.
                else -> false
            }
        }
        owner?.output?.forget(command)
    }

    /**
     * Stops the shows that are in the way of one in [place]: the one playing there, which is replaced without
     * its lights being put back in between, and those of the places that share a light with it. Returns
     * whether any show stopped.
     */
    private fun makeWay(place: HueGroup, restore: Boolean): Boolean {
        val taken = place.lightIds.toSet()
        var stopped = false
        for (session in playing.toList()) {
            if (session.place.key != place.key && !session.place.sharesLightsWith(place)) continue
            session.engine.stop()
            playing.remove(session)
            drop(session.place.bridgeId, session.place.commandKeys)
            // What the new place does not take goes back to how it was. What it takes keeps its record.
            putBack(session.place.bridgeId, session.place.lightIds.filter { it !in taken }, restore)
            stopped = true
        }
        // Whatever still waits for these lights is out of date, a command that was putting one back included.
        drop(place.bridgeId, place.commandKeys)
        return stopped
    }

    private fun end(session: PlaceSession, restore: Boolean) {
        letGo(session)
        putBack(session.place.bridgeId, session.place.lightIds, restore)
    }

    /** A place that was about to play does not: its lights go back, those it took from other places included. */
    private fun giveUp(pending: Waiting, restore: Boolean) {
        if (waiting === pending) waiting = null
        putBack(pending.place.bridgeId, pending.place.lightIds, restore)
    }

    /**
     * Puts lights of a bridge back as they were before any show, or forgets what they were when [restore] is
     * off. It is also how the lights of a place a bridge carried on are put back, once what they were has
     * been taken into the records.
     */
    fun putBack(bridgeId: String, lightIds: List<String>, restore: Boolean) {
        val records = records(bridgeId)
        if (restore) {
            for (command in records.release(lightIds)) submit(bridgeId, command)
        } else {
            records.forget(lightIds)
        }
    }

    companion object {
        /** How long after its start a show tells its lights once more what it last told them. */
        const val TELL_AGAIN_AFTER_MS = 8_000L
    }
}
