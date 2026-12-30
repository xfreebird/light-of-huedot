package com.lightofdot.app.playback

import com.lightofdot.app.hue.GroupKind
import com.lightofdot.app.hue.HueCommand
import com.lightofdot.app.hue.HueException
import com.lightofdot.app.hue.HueGroup
import com.lightofdot.app.hue.HueLight
import com.lightofdot.app.hue.HueScene
import com.lightofdot.app.l10n.L10n
import com.lightofdot.app.playback.OnTheBridge.isOurs
import com.lightofdot.app.shows.BridgeShow
import com.lightofdot.app.shows.HueShowOutput
import com.lightofdot.app.shows.ShowTuning
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock

/** What the hand-over needs to know about one bridge, and to ask it. */
interface CarryingBridge {
    /** The rooms of the bridge. A place that is all its lights is handed over as these. */
    val rooms: List<HueGroup>

    suspend fun scenes(): List<HueScene>

    suspend fun lights(): List<HueLight>
}

/** A request about a scene never went out: it was taken out of the queue, or the bridge has none any more. */
class NotSentException : Exception("The request was not sent")

/**
 * A show goes on without the app (spec/on-the-bridge.md). While the app runs it plays a show as it is
 * written; when it cannot go on, the bridge carries the show on by itself: the lights drift through the
 * show's colours at its pace. This is the part of the app that sees to that:
 *
 * - it keeps one scene in each room or zone a show has started in, and puts each show into it once the show's
 *   first changes are on their way ([started]);
 * - it hands a place over with one request, and remembers on the device what it handed over ([handOver]);
 * - when the app runs again it asks the bridge what became of each place and plays the show again, or finds
 *   it over and stills the lights that still drift ([takeOver]);
 * - it stops what a bridge carries ([stop]), and makes way for a show that starts where a bridge carries one
 *   ([makeWay]);
 * - it deletes the app's scenes on a bridge that is disconnected ([deleteScenes]). Nothing else deletes them;
 * - it looks after the places the app plays: when another device has started a show there, which the marks in
 *   the scenes say, the place gives way ([look]).
 *
 * A request about a scene goes through its bridge's queue as a group command, one a second ([deliver]); the
 * commands that put lights back go the way they always went ([submit]). Everything here runs on one thread,
 * the app's main thread, like the [PlayingPlaces] it works with.
 */
class Handover(
    private val places: PlayingPlaces,
    private val store: CarriedPlaces,
    private val bridge: (bridgeId: String) -> CarryingBridge?,
    private val submit: (bridgeId: String, HueCommand) -> Unit,
    /** Through the queue of that bridge; returns once the request has gone out, false if it never did. */
    private val deliver: suspend (bridgeId: String, HueCommand) -> Boolean,
    private val drop: (bridgeId: String, Collection<String>) -> Unit,
    /** Waits until no command with one of these keys is still on its way to that bridge. */
    private val landed: suspend (bridgeId: String, keys: Collection<String>) -> Unit = { _, _ -> },
    private val tuning: (showId: String) -> ShowTuning,
    /**
     * "Shows go on without the app", the switch in Settings (section 6). Off: no scene is made or written
     * and nothing is handed over. What a bridge carries already is still taken over, and still stopped.
     */
    private val goOn: () -> Boolean = { true },
    /** What a place is called where it stands by itself. */
    private val nameOf: (HueGroup) -> String = { it.name },
    /** A bridge took a show, or could not: it refused the scene or its recall, or did not answer. */
    private val onAnswer: (bridgeId: String, took: Boolean) -> Unit = { _, _ -> },
    /** The list of places a bridge carries has changed. */
    private val onChange: () -> Unit = {},
    /** Another device started a show in this place, and the app's own has ended there. */
    private val onGaveWay: (HueGroup) -> Unit = {},
    private val newMark: () -> String = { OnTheBridge.newMark() },
    /** Every mark this run of the app has written, for whichever of its places. The app keeps it for the whole run. */
    private val marksOfThisRun: MutableSet<String> = HashSet(),
    /** A clock that only runs forward, for how long a bridge takes to answer. */
    private val uptime: () -> Long = { System.nanoTime() / 1_000_000 },
) {
    /** A room or zone with the lights of it that a show drives, and the app's scene there. */
    private class Part(val group: HueGroup, val lights: List<HueLight>, val sceneId: String)

    /** What was put into the scenes of a place: the show as it was tuned then, room by room. */
    private class Written(val show: BridgeShow, val parts: List<Part>)

    /**
     * What is known about the scene of a show that plays: its mark, the writing that is under way, and what
     * came of it; and what the app has seen in the bridge's scenes since.
     */
    private class Kept(newMark: () -> String) {
        /** Made when it is first needed: a show that is put into no scene has none. */
        val mark: String by lazy(LazyThreadSafetyMode.NONE, newMark)
        var job: Job? = null
        var written: Written? = null

        /** The scenes this start wrote its mark into. */
        val marked = HashMap<String, String>()

        /** The show has been put into its scene, or has turned out not to go into one. From then on it is looked after. */
        var settled = false

        /** The marks of the look before, by scene; null before the first. */
        var remembered: Map<String, String>? = null
    }

    /** A place that is being handed over: what was remembered for it, and which scenes were recalled. */
    private class Leaving(val bridgeId: String, val job: Job?) {
        val records = ArrayList<CarriedPlace>()
        val recalled = ArrayList<String>()
    }

    private val carried = ArrayList<CarriedPlace>()
    private val kept = HashMap<Long, Kept>()
    private val leaving = HashMap<String, Leaving>()

    /** The places whose Stop is on its way to the bridge. They are still remembered until it has arrived. */
    private val ending = HashMap<String, CarriedPlace>()
    private val asking = HashSet<String>()

    /** The marks this app wrote over, by bridge and by room or zone. */
    private val replaced = HashMap<Pair<String, String>, OnTheBridge.Replaced>()

    /** For each bridge, the looking that goes on while the app plays there, and what keeps two looks apart. */
    private val looking = HashMap<String, Job>()
    private val oneLook = HashMap<String, Mutex>()

    /** The places a bridge carries, in the order their shows were started. */
    val carriedPlaces: List<CarriedPlace> get() = carried.toList()

    fun carriedIn(placeKey: String?): CarriedPlace? = carried.firstOrNull { it.key == placeKey }

    /** Whether the place is being handed over at this moment. */
    fun isLeaving(placeKey: String): Boolean = placeKey in leaving

    /**
     * Reads what this device handed over. In demo mode only what demo mode remembered counts. Otherwise it
     * is the places of the bridges this device is paired with; what was kept for a bridge that is no longer
     * one of them is forgotten, and so is what demo mode remembered, which ends with demo mode.
     */
    fun load(demo: Boolean, bridgeIds: Collection<String>) {
        val all = store.load()
        val mine = all.filter { if (demo) it.demo else !it.demo && it.place.bridgeId in bridgeIds }
        if (!demo) store.remove(all.filter { it !in mine }.map { it.key })
        // A place whose Stop is on its way is still in what was read; it is not listed again because of that.
        ending.keys.retainAll(mine.map { it.key }.toSet())
        carried.clear()
        carried += mine.filter { it.key !in ending }
        // The bridge may still show a mark that an earlier run of the app wrote over.
        for (place in mine) {
            if (place.demo || place.replaced.isEmpty()) continue
            replaced.getOrPut(place.place.bridgeId to place.place.id) { OnTheBridge.Replaced(place.replaced.toSet(), place.mark) }
        }
        onChange()
    }

    /** The scenes of a bridge as they are now, an old mark read as the one that took its place. */
    private suspend fun scenesOf(bridgeId: String, bridge: CarryingBridge): List<HueScene> =
        OnTheBridge.asWritten(bridge.scenes()) { groupId -> replaced[bridgeId to groupId] }

    /** The bridge took [mark] into a scene that was there. */
    private fun wroteOver(bridgeId: String, scene: HueScene, mark: String) {
        val key = bridgeId to scene.groupId
        val before = OnTheBridge.markOf(scene)
        replaced[key] = (replaced[key] ?: OnTheBridge.Replaced(emptySet(), before)).then(before, mark)
    }

    // region The scene the app keeps in a room

    /**
     * A show has started in a place of a bridge, and its first changes are on their way: the show is put
     * into the scene of the place, with a new mark. The show never waits for this. [lights] are the lights
     * it drives, in the place's order.
     *
     * A show that listens is put into no scene. It only says that it has started, in the scene that is there.
     * Once that is done, or has turned out not to be possible, the place is looked after ([look]).
     */
    fun started(session: PlaceSession, lights: List<HueLight>, scope: CoroutineScope) {
        playingChanged()
        val mine = Kept(newMark)
        kept[session.order] = mine
        mine.job = scope.launch {
            if (goOn()) tellTheBridge(session, lights, mine)
            mine.settled = true
            lookAfter(session.place.bridgeId, scope)
        }
    }

    private suspend fun tellTheBridge(session: PlaceSession, lights: List<HueLight>, mine: Kept) {
        val bridgeId = session.place.bridgeId
        val show = session.config.bridge
        if (show == null) {
            // Nobody carries this one on, so nothing is to be said in Settings when it goes wrong.
            went { say(session.place, mine) }
            return
        }
        try {
            mine.written = write(session.place, lights, show.tunedBy(tuning(session.config.id)), mine)
            onAnswer(bridgeId, true)
        } catch (e: CancellationException) {
            throw e
        } catch (e: HueException.Api) {
            // The bridge refused the scene. Nothing is deleted and made again: the place stays with the app.
            onAnswer(bridgeId, false)
        } catch (e: Exception) {
            // It did not answer, or the queue was emptied under the request. Handing over tries once more.
        }
    }

    /** Writes a new mark into the app's scenes of a place, where it has any, and changes nothing else in them. */
    private suspend fun say(place: HueGroup, mine: Kept): Boolean {
        val bridgeId = place.bridgeId
        val bridge = bridge(bridgeId) ?: return false
        val scenes = scenesOf(bridgeId, bridge)
        for (groupId in ownGroups(place, bridge)) {
            val scene = OnTheBridge.sceneOf(groupId, scenes) ?: continue
            marksOfThisRun += mine.mark
            send(bridgeId, OnTheBridge.say(scene.id, mine.mark))
            wroteOver(bridgeId, scene, mine.mark)
            mine.marked[scene.id] = mine.mark
        }
        return true
    }

    /** The list of playing places has changed: what was kept for a show that no longer plays is let go. */
    fun playingChanged() {
        val playing = places.sessions.map { it.order }.toSet()
        val gone = kept.keys.filter { it !in playing }
        for (order in gone) kept.remove(order)?.job?.cancel()
    }

    private suspend fun write(place: HueGroup, lights: List<HueLight>, show: BridgeShow, mine: Kept): Written {
        val bridgeId = place.bridgeId
        val bridge = bridge(bridgeId) ?: throw NotSentException()
        val scenes = scenesOf(bridgeId, bridge)
        val parts = ArrayList<Part>()
        for ((group, itsLights) in partsOf(place, lights, bridge)) {
            marksOfThisRun += mine.mark
            val sceneId = put(bridgeId, bridge, group, itsLights, show, mine.mark, scenes)
            mine.marked[sceneId] = mine.mark
            parts += Part(group, itsLights, sceneId)
        }
        return Written(show, parts)
    }

    /**
     * The rooms or zones whose scenes carry a place. A room or a zone is its own. All the lights of a bridge
     * have no scene of their own: that place uses the scenes of the bridge's rooms, one each.
     */
    private fun partsOf(place: HueGroup, lights: List<HueLight>, bridge: CarryingBridge): List<Pair<HueGroup, List<HueLight>>> {
        if (place.kind != GroupKind.HOME) return listOf(place to lights)
        val driven = lights.associateBy { it.id }
        return bridge.rooms.mapNotNull { room ->
            val inRoom = room.lightIds.mapNotNull { driven[it] }
            if (inRoom.isEmpty()) null else room.copy(lightIds = inRoom.map { it.id }) to inRoom
        }
    }

    /** The rooms or zones whose scenes are a place's own: itself, or the rooms that have some of its lights. */
    private fun ownGroups(place: HueGroup, bridge: CarryingBridge): List<String> {
        if (place.kind != GroupKind.HOME) return listOf(place.id)
        val lights = place.lightIds.toSet()
        return bridge.rooms.filter { room -> room.lightIds.any { it in lights } }.map { it.id }
    }

    /**
     * Puts a show into the app's scene of a room or zone and returns the scene's id. The scene is the one of
     * that group whose `appdata` begins with `lohd.`; without one it is made, with the show in it. Of several,
     * which two devices can make at the same moment, the one whose id comes first is kept and the others are
     * deleted. No other scene is ever changed or deleted.
     */
    private suspend fun put(
        bridgeId: String,
        bridge: CarryingBridge,
        group: HueGroup,
        lights: List<HueLight>,
        show: BridgeShow,
        mark: String,
        scenes: List<HueScene>,
    ): String {
        val ours = OnTheBridge.oursOf(group.id, scenes)
        if (ours.isNotEmpty()) {
            send(bridgeId, OnTheBridge.write(ours.first().id, lights, show, mark))
            wroteOver(bridgeId, ours.first(), mark)
            for (extra in ours.drop(1)) submit(bridgeId, OnTheBridge.delete(extra.id))
            return ours.first().id
        }
        send(bridgeId, OnTheBridge.make(group.id, group.kind, lights, show, mark))
        // The bridge names what it made, and another device may have made one in the same moment.
        val now = OnTheBridge.oursOf(group.id, scenesOf(bridgeId, bridge))
        val first = now.firstOrNull() ?: throw HueException.Api(0, L10n.hueErrorNotUnderstood)
        if (first.appdata != OnTheBridge.appdata(mark)) {
            send(bridgeId, OnTheBridge.write(first.id, lights, show, mark))
            wroteOver(bridgeId, first, mark)
        }
        for (extra in now.drop(1)) submit(bridgeId, OnTheBridge.delete(extra.id))
        return first.id
    }

    private suspend fun send(bridgeId: String, command: HueCommand) {
        if (!deliver(bridgeId, command)) throw NotSentException()
    }

    /**
     * The bridge is being disconnected: the app's scenes on it are deleted, and no others. [scenes] reads
     * the bridge's scenes and [send] hands a request to what is left of its queue. A bridge that does not
     * answer keeps them.
     */
    suspend fun deleteScenes(scenes: suspend () -> List<HueScene>, send: (HueCommand) -> Unit) {
        val ours = try {
            scenes().filter { it.isOurs }
        } catch (e: HueException) {
            return
        }
        for (scene in ours) send(OnTheBridge.delete(scene.id))
    }

    // endregion

    // region Two devices, one room

    /**
     * Looks at the scenes of a bridge now, and again and again for as long as the app plays a show there, with
     * a pause of [pauseAfter] in between. A show that has just been put into its scene has its first look at once, and the looks of the
     * bridge's other places go on from there: it is one request for a bridge, however many of its places play.
     */
    private fun lookAfter(bridgeId: String, scope: CoroutineScope) {
        looking.remove(bridgeId)?.cancel()
        looking[bridgeId] = scope.launch {
            while (lookedAfter(bridgeId).isNotEmpty()) {
                delay(pauseAfter(look(bridgeId)))
            }
        }
    }

    private fun lookedAfter(bridgeId: String): List<Pair<PlaceSession, Kept>> =
        places.sessions.filter { it.place.bridgeId == bridgeId }.mapNotNull { session ->
            kept[session.order]?.takeIf { it.settled }?.let { session to it }
        }

    /**
     * Reads the scenes of a bridge and lets every place there give way in which another device has started a
     * show since (section 9). It is also done before a show that was paused carries on. A look that fails
     * changes nothing. Returns how many milliseconds the bridge took to answer, or 0 when it did not.
     */
    suspend fun look(bridgeId: String): Long {
        // One look at a time: an answer from before a mark was written must not come after one from after it.
        oneLook.getOrPut(bridgeId) { Mutex() }.withLock {
            val asked = lookedAfter(bridgeId)
            if (asked.isEmpty()) return 0
            val bridge = bridge(bridgeId) ?: return 0
            val askedAt = uptime()
            val scenes = try {
                scenesOf(bridgeId, bridge)
            } catch (e: HueException) {
                return 0
            }
            val took = uptime() - askedAt
            for ((session, mine) in asked) {
                // Ended while the bridge was answering, or on its way to it, which has a look of its own.
                if (kept[session.order] !== mine || isLeaving(session.place.key)) continue
                if (hasToGiveWay(session.place, mine, bridge, scenes)) giveWay(session)
            }
            return took
        }
    }

    /** The last look before a place is handed over: the recall would start the other device's show. */
    private suspend fun hasToGiveWay(session: PlaceSession, mine: Kept): Boolean {
        val bridgeId = session.place.bridgeId
        return oneLook.getOrPut(bridgeId) { Mutex() }.withLock {
            val bridge = bridge(bridgeId) ?: return false
            val scenes = try {
                scenesOf(bridgeId, bridge)
            } catch (e: HueException) {
                return false
            }
            hasToGiveWay(session.place, mine, bridge, scenes)
        }
    }

    private fun hasToGiveWay(place: HueGroup, mine: Kept, bridge: CarryingBridge, scenes: List<HueScene>): Boolean {
        val groups = ownGroups(place, bridge).toSet()
        val look = OnTheBridge.look(
            lights = place.lightIds.toSet(),
            ownScenes = scenes.filter { it.groupId in groups }.map { it.id }.toSet() + mine.marked.keys,
            written = mine.marked,
            marksOfThisRun = marksOfThisRun,
            remembered = mine.remembered,
            scenes = scenes,
        )
        mine.remembered = look.remembered
        return look.givesWay
    }

    /** The lights are the other show's now: nothing more is said to them, or about the scene. */
    private fun giveWay(session: PlaceSession) {
        val place = session.place
        if (places.sessionIn(place.key)?.order != session.order) return
        val scenes = kept[session.order]?.marked?.keys.orEmpty()
        drop(place.bridgeId, scenes.map { OnTheBridge.say(it, mark = "").key })
        places.giveWay(place.key)
        playingChanged()
        onGaveWay(place)
    }

    // endregion

    // region Handing over

    /**
     * Whether the show of a place can be handed over at all. One that follows sound cannot: it needs the
     * microphone. One the person has paused is not: it stays paused. None is while shows are not to go on
     * without the app.
     */
    fun canHandOver(session: PlaceSession): Boolean =
        goOn() && session.config.bridge != null && !session.config.listens && !session.pausedByUser

    /**
     * Hands the show of a place over to its bridge, because the app is about to stop playing there without
     * having been told to stop (section 4). The place is one request: its scene is recalled, after the show
     * has been put into it if that had not happened yet. A place that is all the lights of a bridge is handed
     * over as its rooms, one recall each, and from then on it is its rooms; a light that is in no room is put
     * back, since nothing would carry it.
     *
     * Returns whether the bridge has the place now. When it has not (it refused the scene or the recall, or
     * could not be reached) nothing has changed but that the show is paused, and it is for the caller to
     * leave it paused or to stop it, as it did before there was a hand-over.
     *
     * [lights] are the lights the show drives, in the place's order; null in demo mode, where no bridge
     * carries anything and the place is only remembered, to play again when the app is back.
     */
    suspend fun handOver(session: PlaceSession, lights: List<HueLight>?, restore: Boolean): Boolean {
        val place = session.place
        val key = place.key
        val show = session.config.bridge ?: return false
        if (!canHandOver(session) || key in leaving || places.sessionIn(key)?.order != session.order) return false

        if (lights == null) {
            val record = record(session, place, mark = "", sceneId = null, lights = emptyList(), demo = true)
            store.add(listOf(record))
            carry(listOf(record))
            places.handedOver(key, notCarried = emptyList(), restore = false)
            onChange()
            return true
        }

        val bridgeId = place.bridgeId
        val mine = Leaving(bridgeId, currentCoroutineContext()[Job])
        leaving[key] = mine
        // The app's own changes end here: one that arrived after the recall would end the drift in its light.
        session.engine.pause()
        drop(bridgeId, place.commandKeys)
        try {
            landed(bridgeId, place.commandKeys)
            val scene = kept.getOrPut(session.order) { Kept(newMark) }
            scene.job?.join()
            if (leaving[key] !== mine) return false
            val giveWay = hasToGiveWay(session, scene)
            if (leaving[key] !== mine) return false
            if (giveWay) {
                leaving.remove(key)
                giveWay(session)
                return false
            }
            // If the show has not been put into the scene yet, or its settings have changed, that is done first.
            val tuned = show.tunedBy(tuning(session.config.id))
            val written = scene.written?.takeIf { it.show == tuned }
                ?: write(place, lights, tuned, scene).also { scene.written = it }
            if (leaving[key] !== mine) return false

            // Remembered before the bridge is asked. If the app ends in between, it finds the place over
            // when it is back, which is milder than lights that drift and nobody remembers why.
            val before = places.records(bridgeId)
            val records = written.parts.map { part ->
                record(session, part.group, scene.mark, part.sceneId, part.lights.map { before.of(it.id) ?: it }, demo = false)
            }
            mine.records += records
            store.add(records)

            val taken = ArrayList<CarriedPlace>()
            for (record in records) {
                val sceneId = record.sceneId ?: continue
                mine.recalled += sceneId
                val went = went { deliver(bridgeId, OnTheBridge.handOver(sceneId)) }
                if (leaving[key] !== mine) return false
                if (went) taken += record else store.remove(listOf(record.key))
            }
            leaving.remove(key)
            onAnswer(bridgeId, taken.isNotEmpty() && taken.size == records.size)
            if (taken.isEmpty()) {
                // A recall that seemed lost may have arrived all the same: the show does not rely on what
                // it last told the lights.
                places.takenBack(key)
                return false
            }

            val carriedLights = taken.flatMap { record -> record.lights.map { it.id } }.toSet()
            carry(taken)
            places.handedOver(key, notCarried = place.lightIds.filter { it !in carriedLights }, restore = restore)
            onChange()
            return true
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            if (leaving[key] === mine) {
                leaving.remove(key)
                store.remove(mine.records.map { it.key })
                if (mine.recalled.isNotEmpty()) places.takenBack(key)
                onAnswer(bridgeId, false)
            }
            return false
        }
    }

    private fun record(
        session: PlaceSession,
        place: HueGroup,
        mark: String,
        sceneId: String?,
        lights: List<HueLight>,
        demo: Boolean,
    ) = CarriedPlace(
        place = place,
        showId = session.config.id,
        showName = session.config.name,
        placeName = nameOf(place),
        mark = mark,
        sceneId = sceneId,
        startedAtMs = session.startedAtMs,
        lights = lights,
        demo = demo,
        replaced = if (demo) emptyList() else replaced[place.bridgeId to place.id]?.old.orEmpty().sorted(),
    )

    private fun carry(records: List<CarriedPlace>) {
        val keys = records.map { it.key }.toSet()
        carried.removeAll { it.key in keys }
        carried += records
        carried.sortBy { it.startedAtMs }
    }

    /**
     * A place that is being handed over stays with the app after all: Stop was pressed there, a show starts
     * there, or the app is back on the screen. Returns false when the place was not being handed over.
     *
     * A recall that still waits is taken out. One that has gone out is answered by what the caller does
     * next: lights that are put back, or told their colours again by the show, stop drifting. [still] is for
     * the one case where nothing is sent to the lights, a Stop that leaves them as they are: then the scene
     * is recalled as it stands, which ends the drift.
     */
    fun giveUp(placeKey: String, still: Boolean): Boolean {
        val mine = leaving.remove(placeKey) ?: return false
        mine.job?.cancel()
        store.remove(mine.records.map { it.key })
        for (sceneId in mine.recalled) {
            drop(mine.bridgeId, listOf(OnTheBridge.handOver(sceneId).key))
            if (still) submit(mine.bridgeId, OnTheBridge.still(sceneId))
        }
        return true
    }

    /** The places that are being handed over at this moment, by their keys. */
    val leavingPlaces: List<String> get() = leaving.keys.toList()

    // endregion

    // region Taking over

    /**
     * The app runs again and asks a bridge about the places it carries: its scenes and its lights, two
     * requests whatever the number of places (section 5). For each place the answer is one of two.
     *
     * Playing: [resume] plays the show again as it is written, from its beginning. When it cannot, because
     * the show or the place is gone, the lights that drift are stilled instead.
     *
     * Over: the record is forgotten, and the scene stays. Each light that still drifts is given the colour
     * and the brightness it had before the show, without being switched on or off; the other lights are left
     * as they are, because they are now what someone chose.
     *
     * A bridge that cannot be reached is asked again later; until then its places stay as they are, carried.
     * Returns whether the bridge answered.
     */
    suspend fun takeOver(bridgeId: String, resume: suspend (CarriedPlace) -> Boolean): Boolean {
        val mine = carried.filter { !it.demo && it.place.bridgeId == bridgeId }
        if (mine.isEmpty()) return true
        if (!asking.add(bridgeId)) return false
        try {
            val bridge = bridge(bridgeId) ?: return false
            val scenes: List<HueScene>
            val lights: List<HueLight>
            try {
                scenes = scenesOf(bridgeId, bridge)
                lights = bridge.lights()
            } catch (e: HueException) {
                return false
            }
            val now = lights.associateBy { it.id }
            for (place in mine) {
                // Stopped, or taken by another show, while the bridge was answering.
                if (place !in carried) continue
                val decision = OnTheBridge.takeOver(place.mark, place.place.id, place.lights, scenes, lights)
                if (!decision.playing) {
                    for (index in decision.still) submit(bridgeId, HueShowOutput.stillCommand(place.lights[index]))
                    forget(place)
                    continue
                }
                // The show is the app's again from here on, so nothing lists the place twice meanwhile.
                carried.remove(place)
                val resumed = try {
                    resume(place)
                } catch (e: HueException) {
                    carry(listOf(place))
                    return false
                }
                store.remove(listOf(place.key))
                if (resumed) continue
                // The show or the place is gone: nothing plays there, so nothing is left drifting there.
                for (light in place.lights) {
                    if (now[light.id]?.drifts == true) submit(bridgeId, HueShowOutput.stillCommand(light))
                }
            }
            return true
        } finally {
            asking.remove(bridgeId)
            onChange()
        }
    }

    /**
     * Demo mode has no bridge to ask: a show that was playing when the app was left is playing when the app
     * is back, from its beginning.
     */
    suspend fun takeOverDemo(resume: suspend (CarriedPlace) -> Boolean) {
        val mine = carried.filter { it.demo }
        if (mine.isEmpty()) return
        for (place in mine) {
            if (place !in carried) continue
            forget(place)
            resume(place)
        }
        onChange()
    }

    private fun forget(place: CarriedPlace) {
        carried.remove(place)
        store.remove(listOf(place.key))
    }

    // endregion

    // region Stop

    /**
     * Stop, for what a bridge carries: the place with this key, or every place when none is named. It is no
     * longer listed at once, and remembered until the bridge has taken the requests: if they do not arrive,
     * the bridge is still carrying the show, and the place is listed again. Returns how many places it was.
     *
     * With [restore] each light is given its colour and brightness back, also one that is off, and only then
     * is a light that was off before switched off: writing its state is what ends the drift in a light.
     * Without, the scene is recalled as it stands: the drift ends and the lights keep the show's colours.
     */
    fun stop(placeKey: String?, restore: Boolean, scope: CoroutineScope): Int {
        val which = carried.filter { placeKey == null || it.key == placeKey }
        for (place in which) {
            carried.remove(place)
            if (place.demo) {
                store.remove(listOf(place.key))
                continue
            }
            ending[place.key] = place
            scope.launch {
                val arrived = endCarried(place, restore) { command -> deliver(place.place.bridgeId, command) }
                // A show that started there meanwhile has taken the place, and its record, over.
                if (ending[place.key] !== place) return@launch
                ending.remove(place.key)
                if (arrived) {
                    store.remove(listOf(place.key))
                } else {
                    carry(listOf(place))
                    onChange()
                }
            }
        }
        if (which.isNotEmpty()) onChange()
        return which.size
    }

    /**
     * The bridge is being disconnected: what it carries ends as its shows end, at once and without waiting
     * to hear whether the requests arrived, because the bridge is no longer this device's afterwards.
     * Returns how many places it carried.
     */
    fun stopBridge(bridgeId: String, restore: Boolean): Int {
        val which = (carried + ending.values).filter { it.place.bridgeId == bridgeId }
        for (place in which) {
            release(place)
            if (place.demo) continue
            putBack(place, place.lights.map { it.id }, restore)
        }
        if (which.isNotEmpty()) onChange()
        return which.size
    }

    /**
     * A show is about to start in [place]. A place that a bridge carries counts as playing: one that shares
     * a light with [place], or is [place], stops first. The lights the new show takes keep the record of how
     * they were before any show. The others are put back; when lights are not put back, the scene is
     * recalled as it stands instead, and that has gone out before this returns, so that it cannot come after
     * what the new show says to the lights the two places share.
     *
     * Returns whether lights of [place] may be drifting, which the new show has to know: its first frame
     * then reaches each light by itself.
     */
    suspend fun makeWay(place: HueGroup, restore: Boolean): Boolean {
        val taken = place.lightIds.toSet()
        val inTheWay = (carried + ending.values).filter { it.key == place.key || it.place.sharesLightsWith(place) }
        var drifting = false
        val toStill = ArrayList<Pair<String, String>>()
        for (old in inTheWay) {
            release(old)
            if (old.demo) continue
            drifting = true
            val left = old.lights.map { it.id }.filter { it !in taken }
            if (putBack(old, left, restore, stillNow = false) && !restore) {
                old.sceneId?.let { toStill += old.place.bridgeId to it }
            }
        }
        if (inTheWay.isNotEmpty()) onChange()
        for ((bridgeId, sceneId) in toStill) went { deliver(bridgeId, OnTheBridge.still(sceneId)) }
        return drifting
    }

    private fun release(place: CarriedPlace) {
        carried.remove(place)
        ending.remove(place.key)
        store.remove(listOf(place.key))
    }

    /**
     * What the lights of a carried place were before any show goes into the records of their bridge, and
     * those of [lightIds] are put back from there, as the lights of any show that stops. The rest keep their
     * records for the show that takes them. When lights are not put back the scene is recalled as it stands,
     * here if [stillNow]. Returns whether any light was left to deal with.
     */
    private fun putBack(place: CarriedPlace, lightIds: List<String>, restore: Boolean, stillNow: Boolean = true): Boolean {
        val bridgeId = place.place.bridgeId
        places.records(bridgeId).take(place.lights.map { it.id }, place.lights)
        if (lightIds.isEmpty()) return false
        places.putBack(bridgeId, lightIds, restore)
        if (!restore && stillNow) place.sceneId?.let { submit(bridgeId, OnTheBridge.still(it)) }
        return true
    }

    // endregion

    companion object {
        /** How long after a bridge's answer the app looks at its scenes again, at the least. */
        const val LOOK_EVERY_MS = 3_000L

        /** A bridge with hundreds of scenes takes its time, and is left alone for this many times as long. */
        private const val PAUSE_FOR_ANSWER = 4

        fun pauseAfter(answerMs: Long): Long = maxOf(LOOK_EVERY_MS, PAUSE_FOR_ANSWER * answerMs)
    }
}

/**
 * Ends what a bridge carries in one place (spec/on-the-bridge.md, section 6), through [deliver], which
 * returns once a request has gone out. With [restore] every light is given its colour and brightness back,
 * and one that was off before is switched off after that, never in the same request. Without, the scene is
 * recalled as it stands, and the lights keep the show's colours.
 *
 * Returns whether the bridge has heard all of it. A request the bridge refuses counts as heard: a light or a
 * scene that is no longer there has nothing left to stop. One the bridge never answered does not, and the
 * place stays remembered.
 */
internal suspend fun endCarried(place: CarriedPlace, restore: Boolean, deliver: suspend (HueCommand) -> Boolean): Boolean {
    if (!restore) {
        val sceneId = place.sceneId ?: return true
        when (heard { deliver(OnTheBridge.still(sceneId)) }) {
            Heard.YES -> return true
            Heard.NO -> return false
            // The scene is gone, and deleting a scene does not stop its lights. Writing a light's state
            // does: each is given what it had before the show, without being switched on or off.
            Heard.REFUSED -> return coroutineScope {
                place.lights.map { light ->
                    async { heard { deliver(HueShowOutput.stillCommand(light)) } != Heard.NO }
                }.awaitAll().all { it }
            }
        }
    }
    return coroutineScope {
        place.lights.map { light ->
            async {
                when (heard { deliver(HueShowOutput.restoreCommand(light)) }) {
                    Heard.YES -> light.isOn || heard { deliver(HueShowOutput.offCommand(light.id)) } != Heard.NO
                    Heard.REFUSED -> true
                    Heard.NO -> false
                }
            }
        }.awaitAll().all { it }
    }
}

/** What became of a request: the bridge took it, the bridge refused it, or it never got an answer. */
private enum class Heard { YES, REFUSED, NO }

private suspend fun heard(send: suspend () -> Boolean): Heard = try {
    if (send()) Heard.YES else Heard.NO
} catch (e: CancellationException) {
    throw e
} catch (e: HueException.Api) {
    Heard.REFUSED
} catch (e: Exception) {
    Heard.NO
}

/** Whether a request went out: false when the bridge refused it, did not answer, or never got it. */
private suspend fun went(send: suspend () -> Boolean): Boolean = heard(send) == Heard.YES
