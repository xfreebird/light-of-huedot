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

/** A show playing in one place: a room, a zone or the whole home. */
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
 * The shows that are playing, one for each place at most (spec/rooms.md). It decides which show has to stop
 * when one starts, what happens to the lights of a show that stops, and how the shows share the bridge.
 *
 * The rules it keeps:
 * - a light is driven by one show at most, so starting a show in a place first stops the show of every other
 *   place that shares a light with it;
 * - the lights of a stopped place that the new place did not take are put back; the ones it took keep the
 *   record of how they were before any show, and are put back when the new place stops;
 * - starting or stopping in one place drops only the waiting commands of that place;
 * - every show paces itself by all the lights that are being driven, not only its own.
 *
 * [submit] hands a command to the bridge's one queue and [drop] takes waiting commands out of it by their
 * keys. [onChange] is called whenever the list of playing places has changed, and before a new show sends
 * its first frame. Everything here runs on one thread, the app's main thread.
 */
class PlayingPlaces(
    private val scope: CoroutineScope,
    private val submit: (HueCommand) -> Unit = {},
    private val drop: (Collection<String>) -> Unit = {},
    private val clock: () -> Long = System::currentTimeMillis,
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
    )

    private class Waiting(val place: HueGroup, val turn: Int)

    private val playing = ArrayList<PlaceSession>()
    private var starts = 0L
    private var turns = 0

    /** A place whose show is waiting for the bridge to say how its lights are. */
    private var waiting: Waiting? = null

    val records = LightRecords()

    /** The playing places in the order their shows were started. */
    val sessions: List<PlaceSession> get() = playing.toList()

    fun sessionIn(placeId: String?): PlaceSession? = playing.firstOrNull { it.place.id == placeId }

    /** The places whose shows stop when one starts in [place]: every other place that shares a light with it. */
    fun inTheWayOf(place: HueGroup): List<PlaceSession> =
        playing.filter { it.place.id != place.id && it.place.sharesLightsWith(place) }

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
        if (lights != null) {
            val ids = lights.map { it.id }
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
        }
        waiting = null

        val output = lights?.let { HueShowOutput(it, place.groupedLightId, submit) }
        val engine = ShowEngine(
            config = request.config,
            count = lights?.size ?: place.lightIds.size,
            groupAvailable = place.groupedLightId != null,
            output = output?.let { out -> { frame -> out.apply(frame) } },
        )
        engine.speed = request.tuning.speed
        engine.brightness = request.tuning.brightness
        if (request.config.listens) engine.soundSource = request.soundSource
        val session = PlaceSession(place, request.config, engine, output, clock(), ++starts)
        playing += session
        shareTheBudget()
        onChange()
        // Whoever was told may have ended the show again, or paused it before its first frame.
        if (playing.none { it.order == session.order }) return null
        engine.start(scope)
        return session
    }

    /** Stops the show of one place and, when [restore], puts its lights back. Returns false when none played. */
    fun stop(placeId: String, restore: Boolean): Boolean {
        var stopped = false
        val pending = waiting
        if (pending != null && pending.place.id == placeId) {
            giveUp(pending, restore)
            stopped = true
        }
        val session = sessionIn(placeId)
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

    /** The person paused the show of a place, or lets it carry on. Whoever listens to [onChange] acts on it. */
    fun pauseByUser(placeId: String, paused: Boolean): Boolean {
        val index = playing.indexOfFirst { it.place.id == placeId }
        if (index < 0 || playing[index].pausedByUser == paused) return false
        playing[index] = playing[index].paused(paused)
        onChange()
        return true
    }

    /**
     * Tells every show how much the bridge has to do: all the lights of all the places that are sending, and
     * how many of them send room commands. Call it after a show was paused or carried on.
     */
    fun shareTheBudget() {
        val sending = playing.filter { !it.engine.isPaused }
        val load = ShowLoad(
            lights = sending.sumOf { it.engine.count },
            groups = sending.count { it.engine.groupAvailable && it.engine.count > 1 },
        )
        for (session in playing) session.engine.load = load
    }

    /** A command reached the bridge. */
    fun commandSent(command: HueCommand) {
        records.settled(command)
    }

    /** A command did not reach the bridge: the show that sent it sends those lights their whole state next time. */
    fun commandFailed(command: HueCommand) {
        records.settled(command)
        val owner = playing.firstOrNull { session ->
            if (command.isGroup) session.place.groupedLightId == command.id else command.id in session.place.lightIds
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
            if (session.place.id != place.id && !session.place.sharesLightsWith(place)) continue
            session.engine.stop()
            playing.remove(session)
            drop(session.place.commandKeys)
            // What the new place does not take goes back to how it was. What it takes keeps its record.
            putBack(session.place.lightIds.filter { it !in taken }, restore)
            stopped = true
        }
        // Whatever still waits for these lights is out of date, a command that was putting one back included.
        drop(place.commandKeys)
        return stopped
    }

    private fun end(session: PlaceSession, restore: Boolean) {
        session.engine.stop()
        playing.remove(session)
        drop(session.place.commandKeys)
        putBack(session.place.lightIds, restore)
    }

    /** A place that was about to play does not: its lights go back, those it took from other places included. */
    private fun giveUp(pending: Waiting, restore: Boolean) {
        if (waiting === pending) waiting = null
        putBack(pending.place.lightIds, restore)
    }

    private fun putBack(lightIds: List<String>, restore: Boolean) {
        if (restore) records.release(lightIds).forEach(submit) else records.forget(lightIds)
    }
}
