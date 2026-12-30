package com.lightofdot.app

import com.lightofdot.app.hue.BridgeQueues
import com.lightofdot.app.hue.GroupKind
import com.lightofdot.app.hue.HueCommand
import com.lightofdot.app.hue.HueGroup
import com.lightofdot.app.hue.HueLight
import com.lightofdot.app.playback.CarriedPlace
import com.lightofdot.app.playback.CarriedPlaces
import com.lightofdot.app.playback.Handover
import com.lightofdot.app.playback.OnTheBridge
import com.lightofdot.app.playback.PlaceSession
import com.lightofdot.app.playback.PlayingPlaces
import com.lightofdot.app.shows.HueShowOutput
import com.lightofdot.app.shows.ShowCatalog
import com.lightofdot.app.shows.ShowConfig
import com.lightofdot.app.shows.ShowTuning
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.launch
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.advanceTimeBy
import kotlinx.coroutines.test.currentTime
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File

/**
 * A show goes on without the app (spec/on-the-bridge.md): the scene the app keeps in a room, handing a place
 * over, taking it over again, and Stop for what a bridge carries. The places, the queue of the bridge and
 * the hand-over are wired as the app wires them; the bridge is a [FakeHueBridge]. Time is virtual, and
 * nothing here reaches a real bridge.
 */
@OptIn(ExperimentalCoroutinesApi::class)
class HandoverTest {

    @get:Rule
    val folder = TemporaryFolder()

    private val bridgeId = "bridge-1"
    private val aurora = ShowCatalog.byId("aurora")!!
    private val lava = ShowCatalog.byId("lava")!!
    private val liveSound = ShowCatalog.byId("sound")!!

    private fun lamp(id: String, on: Boolean, brightness: Double, colour: Boolean = true) = HueLight(
        id = id, name = "Lamp $id", deviceId = "device-$id",
        supportsDimming = true, supportsColor = colour, supportsColorTemperature = false,
        isOn = on, brightness = brightness, x = if (colour) 0.4 else null, y = if (colour) 0.35 else null,
    )

    /** The lamps as they are before any show. Lamp "c" is off, and lamp "e" is in no room. */
    private val lamps = listOf(
        lamp("a", on = true, brightness = 60.0),
        lamp("b", on = true, brightness = 61.0),
        lamp("c", on = false, brightness = 30.0),
        lamp("d", on = true, brightness = 63.0),
        lamp("e", on = true, brightness = 64.0),
    )

    private fun place(id: String, vararg lightIds: String, kind: GroupKind = GroupKind.ROOM) =
        HueGroup(id = id, name = id, kind = kind, lightIds = lightIds.toList(), groupedLightId = "group-$id", bridgeId = bridgeId)

    private val kitchen = place("kitchen", "a", "b")
    private val study = place("study", "c", "d")
    private val desk = place("desk", "b", "c", kind = GroupKind.ZONE)
    private val home = place("home", "a", "b", "c", "d", "e", kind = GroupKind.HOME)

    /** The places, the queue and the hand-over, wired the way the app wires them. */
    private inner class Rig(private val test: TestScope) {
        val bridge = FakeHueBridge(lamps, rooms = listOf(kitchen, study)) { test.currentTime }
        val file = File(folder.root, CarriedPlaces.FILE)
        val store = CarriedPlaces(file)

        /** What Settings would be told: a bridge took a show, or could not. */
        val answers = ArrayList<Boolean>()

        /** The places that gave way to another device, as the person is told of them. */
        val gaveWay = ArrayList<String>()
        var goOn = true
        var tuning = ShowTuning()
        var now = 1_000L
        private var marks = 0

        val places: PlayingPlaces = PlayingPlaces(
            scope = test.backgroundScope,
            submit = { bridge, command -> queues.submit(bridge, command) },
            drop = { bridge, keys -> queues.drop(bridge, keys) },
            clock = { now },
            uptime = { test.currentTime },
        )
        val queues: BridgeQueues = BridgeQueues(
            scope = test.backgroundScope,
            onSent = { bridge, command -> places.commandSent(command, bridge) },
            onFailed = { bridge, command, _ -> places.commandFailed(command, bridge) },
            limit = 1_000,
        )
        val handover = newHandover()

        init {
            queues.open(bridgeId) { command -> bridge.send(command) }
        }

        /** A hand-over as the app has it after it was started again: with what the file holds, and no memory. */
        fun newHandover() = Handover(
            places = places,
            store = store,
            bridge = { id -> bridge.takeIf { id == bridgeId } },
            submit = { bridge, command -> queues.submit(bridge, command) },
            deliver = { bridge, command -> queues.deliver(bridge, command) },
            drop = { bridge, keys -> queues.drop(bridge, keys) },
            landed = { bridge, keys -> queues.landed(bridge, keys) },
            tuning = { tuning },
            goOn = { goOn },
            onAnswer = { _, took -> answers += took },
            onGaveWay = { gaveWay += it.id },
            newMark = { "mark%07d".format(++marks) },
            uptime = { test.currentTime },
        )

        fun lightsOf(where: HueGroup): List<HueLight> = where.lightIds.map { id -> lamps.first { it.id == id } }

        /** Starts a show the way the app does: the show first, then its scene. */
        suspend fun start(where: HueGroup, show: ShowConfig = aurora, restore: Boolean = true, with: Handover = handover): PlaceSession {
            now += 1_000
            val session = places.start(
                PlayingPlaces.Start(
                    place = where,
                    config = show,
                    tuning = tuning,
                    lights = lightsOf(where),
                    restore = restore,
                    fetch = { bridge.lights.values.toList() },
                ),
            )!!
            with.started(session, lightsOf(where), test.backgroundScope)
            return session
        }

        /** Plays a carried place again, the way the app does when it takes it over. */
        suspend fun resume(carried: CarriedPlace, show: ShowConfig = aurora): Boolean {
            val where = listOf(kitchen, study, desk, home).first { it.key == carried.key }
            return places.start(
                PlayingPlaces.Start(
                    place = where,
                    config = show,
                    tuning = tuning,
                    lights = lightsOf(where),
                    restore = true,
                    fetch = { bridge.lights.values.toList() },
                    before = carried.lights,
                    startedAtMs = carried.startedAtMs,
                    drifting = true,
                ),
            ) != null
        }

        val playing: List<String> get() = places.sessions.map { it.place.id }
        val carried: List<String> get() = handover.carriedPlaces.map { it.place.id }
        val remembered: List<CarriedPlace> get() = store.load()
    }

    /** Starts a show in a place and lets its scene be written. */
    private suspend fun TestScope.playing(rig: Rig, where: HueGroup, show: ShowConfig = aurora): PlaceSession {
        val session = rig.start(where, show)
        advanceTimeBy(4_000)
        return session
    }

    /** Starts a show in a place and hands the place over. */
    private suspend fun TestScope.handedOver(rig: Rig, where: HueGroup): PlaceSession {
        val session = playing(rig, where)
        assertTrue(rig.handover.handOver(session, rig.lightsOf(where), restore = true))
        advanceTimeBy(3_000)
        rig.bridge.heard.clear()
        return session
    }

    private fun appdata(mark: Int) = "lohd.mark%07d".format(mark)

    // region The scene the app keeps in a room

    @Test
    fun theSceneIsMadeWhenAShowFirstStartsInARoomAfterTheShowsFirstChanges() = runTest {
        val rig = Rig(this)

        rig.start(kitchen)
        runCurrent()
        // The show never waits for the scene: its first changes are what the bridge hears first.
        assertTrue(rig.bridge.heard.isNotEmpty())
        assertTrue(rig.bridge.aboutScenes.isEmpty())
        advanceTimeBy(4_000)

        val made = rig.bridge.aboutScenes.single().command
        assertEquals(HueCommand.POST, made.method)
        assertEquals(mapOf("rid" to "kitchen", "rtype" to "room"), made.body["group"])
        assertEquals(false, made.body["auto_dynamic"])
        assertEquals(mapOf("name" to "Light of Huedot", "appdata" to appdata(1)), made.body["metadata"])
        assertEquals(
            OnTheBridge.make("kitchen", GroupKind.ROOM, rig.lightsOf(kitchen), aurora.bridge!!, "mark0000001").body,
            made.body,
        )
        assertTrue(rig.bridge.heard.indexOfFirst { !it.isAboutAScene } < rig.bridge.heard.indexOfFirst { it.isAboutAScene })

        val scene = rig.bridge.scenes.values.single()
        assertEquals("kitchen", scene.group)
        assertEquals(listOf("a", "b"), scene.lightIds)
        assertEquals("inactive", scene.active)
        // Nothing was handed over, and the show plays on.
        assertTrue(rig.bridge.recalls.isEmpty())
        assertEquals(listOf("kitchen"), rig.playing)
        assertEquals(listOf(true), rig.answers)
    }

    @Test
    fun theSceneThatIsThereIsUsedAgainWithANewMark() = runTest {
        val rig = Rig(this)
        playing(rig, kitchen)
        val sceneId = rig.bridge.scenes.keys.single()
        rig.bridge.heard.clear()

        // The next show in the room, another one.
        playing(rig, kitchen, lava)

        val written = rig.bridge.aboutScenes.single().command
        assertEquals(HueCommand.PUT, written.method)
        assertEquals(sceneId, written.id)
        assertEquals(OnTheBridge.write(sceneId, rig.lightsOf(kitchen), lava.bridge!!, "mark0000002").body, written.body)
        assertNotEquals(appdata(1), rig.bridge.scenes[sceneId]!!.appdata)
        assertEquals(appdata(2), rig.bridge.scenes[sceneId]!!.appdata)
        // Made once: there is still the one scene.
        assertEquals(1, rig.bridge.scenes.size)
    }

    @Test
    fun ofSeveralScenesTheFirstIsKeptAndNoSceneOfAnotherAppIsTouched() = runTest {
        val rig = Rig(this)
        // Two devices made one each in the same moment, and the room has a scene of the Hue app.
        rig.bridge.put(FakeHueBridge.Scene("s7", "kitchen", "lohd.aaaaaaaaaaa", listOf("a", "b")))
        rig.bridge.put(FakeHueBridge.Scene("s3", "kitchen", "lohd.bbbbbbbbbbb", listOf("a", "b")))
        rig.bridge.put(FakeHueBridge.Scene("s1", "kitchen", "made by another app", listOf("a", "b")))
        rig.bridge.put(FakeHueBridge.Scene("s2", "kitchen", null, listOf("a")))
        // The app's own scene of another room is not this room's.
        rig.bridge.put(FakeHueBridge.Scene("s0", "study", "lohd.ccccccccccc", listOf("c", "d")))

        playing(rig, kitchen)

        val requests = rig.bridge.aboutScenes.map { it.command }
        assertEquals(listOf("PUT s3", "DELETE s7"), requests.map { "${it.method} ${it.id}" })
        assertEquals(setOf("s0", "s1", "s2", "s3"), rig.bridge.scenes.keys)
        assertEquals(appdata(1), rig.bridge.scenes["s3"]!!.appdata)
        assertEquals("made by another app", rig.bridge.scenes["s1"]!!.appdata)
        assertEquals("lohd.ccccccccccc", rig.bridge.scenes["s0"]!!.appdata)
    }

    @Test
    fun whenAnotherDeviceMadeOneInTheSameMomentTheFirstIsKept() = runTest {
        val rig = Rig(this)
        rig.bridge.onMade = { rig.bridge.put(FakeHueBridge.Scene("scene-0", "kitchen", "lohd.theirs00000", listOf("a", "b"))) }

        val session = playing(rig, kitchen)

        // The other one comes first in order: the show is written into it, and the one made here goes.
        val requests = rig.bridge.aboutScenes.map { it.command }
        assertEquals(listOf("POST ", "PUT scene-0", "DELETE scene-1"), requests.map { "${it.method} ${it.id}" })
        assertEquals(setOf("scene-0"), rig.bridge.scenes.keys)
        assertEquals(appdata(1), rig.bridge.scenes["scene-0"]!!.appdata)

        // And that is the scene the place is handed over with.
        assertTrue(rig.handover.handOver(session, rig.lightsOf(kitchen), restore = true))
        assertEquals("scene-0", rig.bridge.recalls.single().command.id)
    }

    @Test
    fun aRoomWithOnlyOtherScenesGetsOneOfTheAppsOwn() = runTest {
        val rig = Rig(this)
        rig.bridge.put(FakeHueBridge.Scene("s1", "kitchen", "made by another app", listOf("a", "b")))

        playing(rig, kitchen)

        assertEquals(listOf(HueCommand.POST), rig.bridge.aboutScenes.map { it.command.method })
        assertEquals(setOf("s1", "scene-1"), rig.bridge.scenes.keys)
        assertEquals("made by another app", rig.bridge.scenes["s1"]!!.appdata)
    }

    @Test
    fun disconnectingABridgeDeletesTheAppsScenesAndNoOthers() = runTest {
        val rig = Rig(this)
        rig.bridge.put(FakeHueBridge.Scene("s1", "kitchen", "lohd.aaaaaaaaaaa", listOf("a", "b")))
        rig.bridge.put(FakeHueBridge.Scene("s2", "study", "lohd.bbbbbbbbbbb", listOf("c", "d")))
        rig.bridge.put(FakeHueBridge.Scene("s3", "study", "made by another app", listOf("c", "d")))
        rig.bridge.put(FakeHueBridge.Scene("s4", "kitchen", null, listOf("a")))

        rig.handover.deleteScenes(scenes = { rig.bridge.scenes() }, send = { rig.queues.submit(bridgeId, it) })
        advanceTimeBy(5_000)

        assertEquals(setOf("s3", "s4"), rig.bridge.scenes.keys)
        assertEquals(listOf("DELETE s1", "DELETE s2"), rig.bridge.heard.map { "${it.command.method} ${it.command.id}" })

        // A bridge that does not answer keeps them, and nothing fails because of it.
        rig.bridge.down = true
        rig.handover.deleteScenes(scenes = { rig.bridge.scenes() }, send = { rig.queues.submit(bridgeId, it) })
    }

    // endregion

    // region Handing over

    @Test
    fun handingOverIsOneRecallAndThePlaceIsTheBridgesFromThenOn() = runTest {
        val rig = Rig(this)
        val session = playing(rig, study)
        val sceneId = rig.bridge.scenes.keys.single()
        rig.bridge.heard.clear()

        assertTrue(rig.handover.handOver(session, rig.lightsOf(study), restore = true))
        advanceTimeBy(5_000)

        // One request, with the recall and nothing else in it, and nothing at all after it.
        val recall = rig.bridge.heard.single().command
        assertEquals(HueCommand.SCENE, recall.resource)
        assertEquals(sceneId, recall.id)
        assertEquals(HueCommand.PUT, recall.method)
        assertEquals(mapOf("recall" to mapOf("action" to "dynamic_palette", "duration" to 2000)), recall.body)

        // The show is no longer the app's, and its lights were not put back.
        assertTrue(rig.playing.isEmpty())
        assertEquals(listOf("study"), rig.carried)
        assertEquals("dynamic_palette", rig.bridge.scenes[sceneId]!!.active)
        assertTrue(rig.bridge.lights.values.filter { it.id in study.lightIds }.all { it.isOn && it.drifts })

        // What was handed over is remembered on the device: the place, the show, the mark, when it started,
        // and how the lights were before the show.
        val record = rig.remembered.single()
        assertEquals(study, record.place)
        assertEquals("aurora", record.showId)
        assertEquals("mark0000001", record.mark)
        assertEquals(sceneId, record.sceneId)
        assertEquals(session.startedAtMs, record.startedAtMs)
        assertEquals(lamps.filter { it.id in study.lightIds }, record.lights)
        assertFalse(record.demo)
        assertEquals(listOf(true, true), rig.answers)
    }

    @Test
    fun requestsAboutScenesKeepToOneASecondWithTheRoomsCommands() = runTest {
        val rig = Rig(this)
        val session = rig.start(home)
        advanceTimeBy(6_000)
        assertTrue(rig.handover.handOver(session, rig.lightsOf(home), restore = true))
        advanceTimeBy(6_000)

        // Two rooms were written into and two were recalled, and the show said things to the whole home.
        val group = rig.bridge.heard.filter { it.command.isGroup }
        assertEquals(4, group.count { it.isAboutAScene })
        assertTrue(group.any { it.command.resource == HueCommand.GROUPED_LIGHT })
        for ((earlier, later) in group.zipWithNext()) {
            assertTrue(
                "${later.command.key} came ${later.atMs - earlier.atMs} ms after ${earlier.command.key}",
                later.atMs - earlier.atMs >= 1_000,
            )
        }
        val recalls = rig.bridge.recalls
        assertEquals(2, recalls.size)
        assertTrue(recalls[1].atMs - recalls[0].atMs >= 1_000)
    }

    @Test
    fun aPlaceThatIsAllTheLightsOfABridgeIsHandedOverAsItsRooms() = runTest {
        val rig = Rig(this)
        val session = rig.start(home)
        advanceTimeBy(6_000)
        // One scene for each room, all with the same mark; the home has none of its own.
        assertEquals(setOf("kitchen", "study"), rig.bridge.scenes.values.map { it.group }.toSet())
        assertEquals(setOf(appdata(1)), rig.bridge.scenes.values.map { it.appdata }.toSet())
        rig.bridge.heard.clear()

        assertTrue(rig.handover.handOver(session, rig.lightsOf(home), restore = true))
        advanceTimeBy(6_000)

        // One recall for each room, and from then on the place is its rooms.
        assertEquals(rig.bridge.scenes.keys.toList(), rig.bridge.recalls.map { it.command.id })
        assertTrue(rig.playing.isEmpty())
        assertEquals(listOf("kitchen", "study"), rig.carried)
        val records = rig.remembered
        assertEquals(listOf(GroupKind.ROOM, GroupKind.ROOM), records.map { it.place.kind })
        assertEquals(listOf(listOf("a", "b"), listOf("c", "d")), records.map { record -> record.lights.map { it.id } })
        assertEquals(listOf("mark0000001", "mark0000001"), records.map { it.mark })
        assertEquals(listOf(session.startedAtMs, session.startedAtMs), records.map { it.startedAtMs })
        // Each room has the records of its own lights, as they were before the show.
        assertEquals(lamps.filter { it.id in listOf("a", "b", "c", "d") }, records.flatMap { it.lights })

        // The light that is in no room is put back, since nothing would carry it. No other light is told
        // anything: that would end its drift.
        assertEquals(listOf(HueShowOutput.restoreCommand(lamps.first { it.id == "e" })), rig.bridge.toLight("e"))
        for (id in listOf("a", "b", "c", "d")) {
            assertTrue(rig.bridge.toLight(id).isEmpty())
            assertTrue(rig.bridge.lights[id]!!.drifts)
        }
        assertFalse(rig.bridge.lights["e"]!!.drifts)

        // Each room is then stopped by itself.
        assertEquals(1, rig.handover.stop(kitchen.key, restore = true, scope = backgroundScope))
        advanceTimeBy(3_000)
        assertEquals(listOf("study"), rig.carried)
        assertEquals(listOf("study"), rig.remembered.map { it.place.id })
    }

    @Test
    fun aShowThatWasNotPutIntoTheSceneYetIsPutInFirst() = runTest {
        val rig = Rig(this)

        // The app is sent away within the first moments.
        val session = rig.start(kitchen)
        assertTrue(rig.handover.handOver(session, rig.lightsOf(kitchen), restore = true))

        val requests = rig.bridge.aboutScenes
        assertEquals(listOf(HueCommand.POST, HueCommand.PUT), requests.map { it.command.method })
        assertTrue(requests[1].isRecall)
        assertEquals(1, rig.bridge.scenes.size)
        assertEquals("dynamic_palette", rig.bridge.scenes.values.single().active)
        assertEquals(listOf("kitchen"), rig.carried)
    }

    @Test
    fun aShowWhoseSettingsChangedIsWrittenAgainBeforeItIsHandedOver() = runTest {
        val rig = Rig(this)
        val session = playing(rig, kitchen)
        val sceneId = rig.bridge.scenes.keys.single()
        rig.bridge.heard.clear()

        // The person turned the show down and slowed it while it played.
        rig.tuning = ShowTuning(speed = 0.5, brightness = 0.5)
        assertTrue(rig.handover.handOver(session, rig.lightsOf(kitchen), restore = true))

        val requests = rig.bridge.aboutScenes.map { it.command }
        assertEquals(2, requests.size)
        val tuned = aurora.bridge!!.tunedBy(rig.tuning)
        // The mark is the one of this start: the same show, as it is now.
        assertEquals(OnTheBridge.write(sceneId, rig.lightsOf(kitchen), tuned, "mark0000001").body, requests[0].body)
        assertEquals(tuned.sceneSpeed, rig.bridge.scenes[sceneId]!!.speed)
        assertEquals(OnTheBridge.handOver(sceneId).body, requests[1].body)
    }

    @Test
    fun nothingMoreIsSaidToTheLightsOnceThePlaceIsOnItsWay() = runTest {
        val rig = Rig(this)
        val session = playing(rig, kitchen)
        // A room was just told something, so the recall has to wait its second.
        rig.queues.submit(bridgeId, HueCommand(HueCommand.GROUPED_LIGHT, "group-other", mapOf("on" to mapOf("on" to true))))

        val handingOver = launch { rig.handover.handOver(session, rig.lightsOf(kitchen), restore = true) }
        runCurrent()
        // The show waits from the first moment on, and the place counts as on its way.
        assertTrue(rig.handover.isLeaving(kitchen.key))
        assertTrue(session.engine.isPaused)
        handingOver.join()
        advanceTimeBy(5_000)

        // After the recall the bridge hears nothing: a command to a light would end its drift.
        assertTrue(rig.bridge.heard.last().isRecall)
        assertFalse(rig.handover.isLeaving(kitchen.key))
        assertTrue(rig.bridge.lights.values.filter { it.id in kitchen.lightIds }.all { it.drifts })
    }

    @Test
    fun aShowThatFollowsSoundAndAShowThePersonPausedAreNotHandedOver() = runTest {
        val rig = Rig(this)

        // Live Sound needs the microphone: nothing of it goes to the bridge, not even a scene.
        val listening = rig.start(study, liveSound)
        advanceTimeBy(4_000)
        assertTrue(rig.bridge.aboutScenes.isEmpty())
        assertFalse(rig.handover.canHandOver(listening))
        assertFalse(rig.handover.handOver(listening, rig.lightsOf(study), restore = true))

        // A show the person paused stays paused.
        playing(rig, kitchen)
        rig.places.pauseByUser(kitchen.key, paused = true)
        val paused = rig.places.sessionIn(kitchen.key)!!
        assertFalse(rig.handover.canHandOver(paused))
        assertFalse(rig.handover.handOver(paused, rig.lightsOf(kitchen), restore = true))

        assertTrue(rig.bridge.recalls.isEmpty())
        assertEquals(listOf("study", "kitchen"), rig.playing)
        assertTrue(rig.carried.isEmpty())
        assertTrue(rig.remembered.isEmpty())
    }

    @Test
    fun withTheSwitchOffNoSceneIsMadeOrWrittenAndNothingIsHandedOver() = runTest {
        val rig = Rig(this)
        rig.goOn = false

        val session = playing(rig, kitchen)

        // The scenes are read all the same: another device may start a show here (section 9).
        assertTrue(rig.bridge.aboutScenes.isEmpty())
        assertFalse(rig.handover.canHandOver(session))
        assertFalse(rig.handover.handOver(session, rig.lightsOf(kitchen), restore = true))
        advanceTimeBy(4_000)

        // The show is left as it was, for the app to pause or stop as it did before.
        assertTrue(rig.bridge.aboutScenes.isEmpty())
        assertTrue(rig.bridge.scenes.isEmpty())
        assertEquals(listOf("kitchen"), rig.playing)
        assertFalse(session.engine.isPaused)
        assertTrue(rig.remembered.isEmpty())
        assertFalse(rig.file.exists())
        assertTrue(rig.answers.isEmpty())

        // Switched on while the show plays: the show is put into the scene when it is handed over.
        rig.goOn = true
        assertTrue(rig.handover.handOver(session, rig.lightsOf(kitchen), restore = true))
        assertEquals(listOf(HueCommand.POST, HueCommand.PUT), rig.bridge.aboutScenes.map { it.command.method })
        assertEquals(listOf("kitchen"), rig.carried)
    }

    @Test
    fun whatABridgeCarriesAlreadyIsStillStoppedWithTheSwitchOff() = runTest {
        val rig = Rig(this)
        handedOver(rig, kitchen)

        // Scenes already made stay, and so does what plays.
        rig.goOn = false
        assertEquals(listOf("kitchen"), rig.carried)
        assertEquals(1, rig.handover.stop(kitchen.key, restore = true, scope = backgroundScope))
        advanceTimeBy(3_000)

        assertTrue(rig.remembered.isEmpty())
        assertEquals(1, rig.bridge.scenes.size)
        assertTrue(rig.bridge.lights.values.none { it.drifts })
    }

    @Test
    fun stopWhileAPlaceIsOnItsWayKeepsItWithTheApp() = runTest {
        val rig = Rig(this)
        val session = playing(rig, kitchen)
        rig.bridge.heard.clear()
        // The room was just told something, so the recall has to wait its second.
        rig.queues.submit(bridgeId, HueCommand(HueCommand.GROUPED_LIGHT, "group-other", mapOf("on" to mapOf("on" to true))))

        val handingOver = launch { rig.handover.handOver(session, rig.lightsOf(kitchen), restore = true) }
        runCurrent()
        assertTrue(rig.handover.isLeaving(kitchen.key))
        assertEquals(listOf("kitchen"), rig.remembered.map { it.place.id })

        // Stop is pressed: the recall that still waits is taken out, and nothing is remembered.
        assertTrue(rig.handover.giveUp(kitchen.key, still = false))
        assertTrue(rig.places.stop(kitchen.key, restore = true))
        advanceTimeBy(5_000)

        assertTrue(handingOver.isCancelled)
        assertTrue(rig.bridge.recalls.isEmpty())
        assertTrue(rig.remembered.isEmpty())
        assertTrue(rig.carried.isEmpty())
        assertTrue(rig.playing.isEmpty())
        assertFalse(rig.handover.giveUp(kitchen.key, still = false))
        // The lights are back as they were.
        assertEquals(60.0, rig.bridge.lights["a"]!!.brightness, 0.0)
    }

    // endregion

    // region A bridge that cannot take the show

    @Test
    fun aBridgeThatRefusesTheSceneKeepsThePlaceWithTheApp() = runTest {
        val rig = Rig(this)
        rig.bridge.refuses = { it.resource == HueCommand.SCENE && it.method == HueCommand.POST }

        val session = playing(rig, kitchen)
        // Settings is told as soon as the bridge has refused.
        assertEquals(listOf(false), rig.answers)

        assertFalse(rig.handover.handOver(session, rig.lightsOf(kitchen), restore = true))
        advanceTimeBy(3_000)

        assertEquals(listOf(false, false), rig.answers)
        assertTrue(rig.bridge.scenes.isEmpty())
        assertTrue(rig.bridge.recalls.isEmpty())
        assertTrue(rig.remembered.isEmpty())
        assertTrue(rig.carried.isEmpty())
        // The show is still the app's, waiting, to pause or stop there as it did before this.
        assertEquals(listOf("kitchen"), rig.playing)
        assertTrue(session.engine.isPaused)
        assertFalse(rig.handover.isLeaving(kitchen.key))
        assertTrue(rig.places.stop(kitchen.key, restore = true))
    }

    @Test
    fun aBridgeThatRefusesToHaveItsSceneWrittenIsNotGivenAnotherOne() = runTest {
        val rig = Rig(this)
        rig.bridge.put(FakeHueBridge.Scene("s1", "kitchen", "lohd.aaaaaaaaaaa", listOf("a", "b")))
        // Writing the name and the mark into a scene that is there was not tried on a real bridge.
        rig.bridge.refuses = { it.resource == HueCommand.SCENE && it.method == HueCommand.PUT && "recall" !in it.body }

        val session = playing(rig, kitchen)
        assertFalse(rig.handover.handOver(session, rig.lightsOf(kitchen), restore = true))

        // Nothing is deleted and made anew, and nothing is recalled with another show's colours in it.
        assertTrue(rig.bridge.heard.none { it.isAboutAScene })
        assertEquals("lohd.aaaaaaaaaaa", rig.bridge.scenes["s1"]!!.appdata)
        assertEquals(setOf("s1"), rig.bridge.scenes.keys)
        assertEquals(listOf(false, false), rig.answers)
        assertEquals(listOf("kitchen"), rig.playing)
        assertTrue(rig.remembered.isEmpty())
    }

    @Test
    fun aBridgeThatRefusesTheRecallKeepsThePlaceWithTheApp() = runTest {
        val rig = Rig(this)
        rig.bridge.refuses = { "recall" in it.body }
        val session = playing(rig, kitchen)
        assertEquals(listOf(true), rig.answers)

        assertFalse(rig.handover.handOver(session, rig.lightsOf(kitchen), restore = true))

        assertEquals(listOf(true, false), rig.answers)
        assertTrue(rig.remembered.isEmpty())
        assertTrue(rig.carried.isEmpty())
        assertEquals(listOf("kitchen"), rig.playing)
        assertTrue(rig.bridge.lights.values.none { it.drifts })

        // The next time the bridge takes it, Settings no longer says that it could not.
        rig.bridge.refuses = { false }
        assertTrue(rig.handover.handOver(session, rig.lightsOf(kitchen), restore = true))
        assertEquals(listOf(true, false, true), rig.answers)
    }

    @Test
    fun aBridgeThatCannotBeReachedIsNotHandedOverTo() = runTest {
        val rig = Rig(this)
        val session = playing(rig, kitchen)

        rig.bridge.down = true
        assertFalse(rig.handover.handOver(session, rig.lightsOf(kitchen), restore = true))

        assertEquals(false, rig.answers.last())
        assertTrue(rig.remembered.isEmpty())
        assertTrue(rig.carried.isEmpty())
        assertEquals(listOf("kitchen"), rig.playing)
    }

    @Test
    fun ofTheRoomsOfAHomeTheOnesTheBridgeTookAreCarriedAndTheOthersPutBack() = runTest {
        val rig = Rig(this)
        val session = rig.start(home)
        advanceTimeBy(6_000)
        val ofStudy = rig.bridge.scenes.values.first { it.group == "study" }.id
        rig.bridge.refuses = { "recall" in it.body && it.id == ofStudy }
        rig.bridge.heard.clear()

        assertTrue(rig.handover.handOver(session, rig.lightsOf(home), restore = true))
        advanceTimeBy(6_000)

        assertEquals(listOf("kitchen"), rig.carried)
        assertEquals(listOf("kitchen"), rig.remembered.map { it.place.id })
        assertEquals(false, rig.answers.last())
        // The study, which the bridge did not take, is put back like the light that is in no room.
        assertTrue(rig.bridge.lights["a"]!!.drifts && rig.bridge.lights["b"]!!.drifts)
        assertFalse(rig.bridge.lights["c"]!!.isOn)
        assertEquals(63.0, rig.bridge.lights["d"]!!.brightness, 0.0)
        assertEquals(64.0, rig.bridge.lights["e"]!!.brightness, 0.0)
    }

    // endregion

    // region Taking over

    @Test
    fun aShowTheBridgeStillPlaysIsPlayedAgainFromItsBeginning() = runTest {
        val rig = Rig(this)
        val session = handedOver(rig, study)
        // The app was closed, and runs again: nothing is left but what is in the file.
        val handover = rig.newHandover()
        handover.load(demo = false, bridgeIds = listOf(bridgeId))
        assertEquals(listOf("study"), handover.carriedPlaces.map { it.place.id })
        val resumed = ArrayList<CarriedPlace>()
        val askedBefore = rig.bridge.askedForScenes

        assertTrue(handover.takeOver(bridgeId) { carried -> resumed += carried; rig.resume(carried) })
        advanceTimeBy(3_000)

        // Two requests for the bridge, and the show is the app's again.
        assertEquals(1, rig.bridge.askedForScenes - askedBefore)
        assertEquals(1, rig.bridge.askedForLights)
        assertEquals(listOf("study"), resumed.map { it.place.id })
        assertEquals(listOf("study"), rig.playing)
        assertTrue(handover.carriedPlaces.isEmpty())
        assertTrue(rig.remembered.isEmpty())
        // It counts as having played all along.
        assertEquals(session.startedAtMs, rig.places.sessionIn(study.key)!!.startedAtMs)
        // Every light was told by itself, which is what ends its drift; a command to the room would not.
        assertTrue(rig.bridge.toLight("c").isNotEmpty() && rig.bridge.toLight("d").isNotEmpty())
        assertTrue(rig.bridge.lights.values.none { it.drifts })
        val first = rig.bridge.heard.first().command
        assertEquals(HueCommand.LIGHT, first.resource)

        // The lights are remembered as they were before the show, not as the bridge left them: the lamp
        // that was off is off again when the show stops, and the other has its old brightness.
        assertTrue(rig.places.stop(study.key, restore = true))
        advanceTimeBy(3_000)
        assertFalse(rig.bridge.lights["c"]!!.isOn)
        assertEquals(30.0, rig.bridge.lights["c"]!!.brightness, 0.0)
        assertTrue(rig.bridge.lights["d"]!!.isOn)
        assertEquals(63.0, rig.bridge.lights["d"]!!.brightness, 0.0)
    }

    @Test
    fun aSceneWithAnotherMarkMeansTheShowIsOverAndNothingIsTouched() = runTest {
        val rig = Rig(this)
        handedOver(rig, study)
        // Another device put its own show into the scene and plays it.
        rig.bridge.scenes.values.single().appdata = "lohd.another0000"
        var resumed = 0

        assertTrue(rig.handover.takeOver(bridgeId) { resumed += 1; true })
        advanceTimeBy(3_000)

        assertEquals(0, resumed)
        assertTrue(rig.bridge.heard.isEmpty())
        assertTrue(rig.carried.isEmpty())
        assertTrue(rig.remembered.isEmpty())
        // Its lights drift on, for the other device.
        assertTrue(rig.bridge.lights["d"]!!.drifts)
        assertEquals(1, rig.bridge.scenes.size)
    }

    @Test
    fun anotherSceneThatDriftsOnTheseLightsMeansTheShowIsOver() = runTest {
        val rig = Rig(this)
        handedOver(rig, study)
        rig.bridge.scenes.values.single().active = "inactive"
        rig.bridge.put(FakeHueBridge.Scene("hue-1", "study", null, listOf("d"), active = "dynamic_palette"))
        var resumed = 0

        assertTrue(rig.handover.takeOver(bridgeId) { resumed += 1; true })
        advanceTimeBy(3_000)

        assertEquals(0, resumed)
        assertTrue(rig.bridge.heard.isEmpty())
        assertTrue(rig.remembered.isEmpty())
    }

    @Test
    fun aRoomThatWasSwitchedOffAndOnAgainIsStillPlaying() = runTest {
        val rig = Rig(this)
        handedOver(rig, study)
        // Switched off through the room and on again: the scene is inactive, the lights drift as before.
        rig.bridge.scenes.values.single().active = "inactive"
        val resumed = ArrayList<String>()

        assertTrue(rig.handover.takeOver(bridgeId) { resumed += it.place.id; rig.resume(it) })

        assertEquals(listOf("study"), resumed)
        assertEquals(listOf("study"), rig.playing)
        assertTrue(rig.remembered.isEmpty())
    }

    @Test
    fun whenTheShowIsOverTheLightsThatStillDriftAreStilledAlsoOneThatIsOff() = runTest {
        val rig = Rig(this)
        handedOver(rig, study)
        // Someone switched lamp "c" off, which drifts on inside, and gave lamp "d" a colour of their own.
        rig.bridge.scenes.values.single().active = "inactive"
        rig.bridge.lights["c"] = rig.bridge.lights["c"]!!.copy(isOn = false, drifts = true)
        rig.bridge.lights["d"] = rig.bridge.lights["d"]!!.copy(drifts = false, brightness = 12.0, x = 0.2, y = 0.2)
        var resumed = 0

        assertTrue(rig.handover.takeOver(bridgeId) { resumed += 1; true })
        advanceTimeBy(3_000)

        assertEquals(0, resumed)
        // The one light that still drifts is given the colour and brightness it had before the show,
        // without being switched on or off.
        val still = rig.bridge.heard.single().command
        assertEquals(HueCommand.LIGHT, still.resource)
        assertEquals("c", still.id)
        assertFalse(still.body.containsKey("on"))
        assertEquals(mapOf("brightness" to 30.0), still.body["dimming"])
        assertEquals(mapOf("xy" to mapOf("x" to 0.4, "y" to 0.35)), still.body["color"])
        assertFalse(rig.bridge.lights["c"]!!.isOn)
        assertFalse(rig.bridge.lights["c"]!!.drifts)
        // The other light is what someone chose, and is left as it is.
        assertEquals(12.0, rig.bridge.lights["d"]!!.brightness, 0.0)
        // The record is forgotten. The scene stays.
        assertTrue(rig.carried.isEmpty())
        assertTrue(rig.remembered.isEmpty())
        assertEquals(1, rig.bridge.scenes.size)
    }

    @Test
    fun aSceneThatIsGoneMeansTheShowIsOver() = runTest {
        val rig = Rig(this)
        handedOver(rig, kitchen)
        // Deleting a scene does not stop its lights: they drift on, and one was used since.
        rig.bridge.scenes.clear()
        rig.bridge.lights["b"] = rig.bridge.lights["b"]!!.copy(drifts = false)

        assertTrue(rig.handover.takeOver(bridgeId) { true })
        advanceTimeBy(3_000)

        assertEquals(listOf("a"), rig.bridge.heard.map { it.command.id })
        assertTrue(rig.bridge.lights.values.none { it.drifts })
        assertTrue(rig.remembered.isEmpty())
    }

    @Test
    fun aBridgeThatCannotBeReachedIsAskedAgainLater() = runTest {
        val rig = Rig(this)
        handedOver(rig, study)
        rig.bridge.down = true
        var resumed = 0

        // No answer: the place stays as it is, shown as playing on the bridge.
        assertFalse(rig.handover.takeOver(bridgeId) { resumed += 1; true })
        assertEquals(listOf("study"), rig.carried)
        assertEquals(listOf("study"), rig.remembered.map { it.place.id })
        assertEquals(0, resumed)

        // Later it answers, and the show plays again.
        rig.bridge.down = false
        assertTrue(rig.handover.takeOver(bridgeId) { resumed += 1; rig.resume(it) })
        assertEquals(1, resumed)
        assertEquals(listOf("study"), rig.playing)
        assertTrue(rig.carried.isEmpty())
    }

    @Test
    fun aBridgeIsAskedTwiceHoweverManyPlacesItCarries() = runTest {
        val rig = Rig(this)
        val session = rig.start(home)
        advanceTimeBy(6_000)
        assertTrue(rig.handover.handOver(session, rig.lightsOf(home), restore = true))
        advanceTimeBy(6_000)
        val scenesBefore = rig.bridge.askedForScenes
        // The study was used since; the kitchen plays on.
        rig.bridge.scenes.values.first { it.group == "study" }.active = "inactive"
        rig.bridge.lights["c"] = rig.bridge.lights["c"]!!.copy(isOn = false)
        rig.bridge.lights["d"] = rig.bridge.lights["d"]!!.copy(drifts = false)
        val resumed = ArrayList<String>()

        assertTrue(rig.handover.takeOver(bridgeId) { resumed += it.place.id; rig.resume(it) })

        assertEquals(1, rig.bridge.askedForScenes - scenesBefore)
        assertEquals(1, rig.bridge.askedForLights)
        // Each room is taken over, or found over, by itself.
        assertEquals(listOf("kitchen"), resumed)
        assertEquals(listOf("kitchen"), rig.playing)
        assertTrue(rig.carried.isEmpty())
        assertTrue(rig.remembered.isEmpty())
    }

    @Test
    fun aPlaceOfABridgeThatIsNoLongerPairedIsForgotten() = runTest {
        val rig = Rig(this)
        handedOver(rig, kitchen)

        val handover = rig.newHandover()
        handover.load(demo = false, bridgeIds = listOf("another-bridge"))

        assertTrue(handover.carriedPlaces.isEmpty())
        assertTrue(rig.remembered.isEmpty())
    }

    // endregion

    // region Stop

    @Test
    fun stopPutsTheLightsOfACarriedPlaceBackAlsoTheOneThatWasOff() = runTest {
        val rig = Rig(this)
        handedOver(rig, study)
        val sceneId = rig.bridge.scenes.keys.single()

        assertEquals(1, rig.handover.stop(study.key, restore = true, scope = backgroundScope))
        // It is no longer listed at once.
        assertTrue(rig.carried.isEmpty())
        advanceTimeBy(3_000)

        // Lamp "c" was off: its colour and brightness are written first, without switching it, which is
        // what ends its drift, and only then is it switched off.
        val toC = rig.bridge.toLight("c")
        assertEquals(2, toC.size)
        assertEquals(setOf("dimming", "color", "dynamics"), toC[0].body.keys)
        assertEquals(mapOf("brightness" to 30.0), toC[0].body["dimming"])
        assertEquals(mapOf("on" to mapOf("on" to false)), toC[1].body)
        // Lamp "d" was on: one command, with everything.
        val toD = rig.bridge.toLight("d").single()
        assertEquals(setOf("on", "dimming", "color", "dynamics"), toD.body.keys)
        assertEquals(mapOf("on" to true), toD.body["on"])
        assertEquals(mapOf("brightness" to 63.0), toD.body["dimming"])

        // Nothing was said to the scene: writing the lights' state is what stops them.
        assertTrue(rig.bridge.aboutScenes.isEmpty())
        assertFalse(rig.bridge.lights["c"]!!.isOn)
        assertTrue(rig.bridge.lights.values.none { it.drifts })
        assertEquals("inactive", rig.bridge.scenes[sceneId]!!.active)
        assertTrue(rig.remembered.isEmpty())
        // There is nothing left to stop.
        assertEquals(0, rig.handover.stop(study.key, restore = true, scope = backgroundScope))
    }

    @Test
    fun stopWithoutPuttingBackRecallsTheSceneAsItStands() = runTest {
        val rig = Rig(this)
        handedOver(rig, study)
        val sceneId = rig.bridge.scenes.keys.single()

        assertEquals(1, rig.handover.stop(study.key, restore = false, scope = backgroundScope))
        advanceTimeBy(3_000)

        // One request: the drift ends, and the lights keep the show's colours.
        val still = rig.bridge.heard.single().command
        assertEquals(HueCommand.SCENE, still.resource)
        assertEquals(sceneId, still.id)
        assertEquals(mapOf("recall" to mapOf("action" to "static")), still.body)
        assertEquals("static", rig.bridge.scenes[sceneId]!!.active)
        assertTrue(rig.bridge.lights.values.none { it.drifts })
        assertTrue(rig.remembered.isEmpty())
        assertTrue(rig.carried.isEmpty())
    }

    @Test
    fun stopAllEndsEveryPlaceABridgeCarries() = runTest {
        val rig = Rig(this)
        val session = rig.start(home)
        advanceTimeBy(6_000)
        assertTrue(rig.handover.handOver(session, rig.lightsOf(home), restore = true))
        advanceTimeBy(6_000)

        assertEquals(2, rig.handover.stop(null, restore = true, scope = backgroundScope))
        advanceTimeBy(5_000)

        assertTrue(rig.carried.isEmpty())
        assertTrue(rig.remembered.isEmpty())
        assertTrue(rig.bridge.lights.values.none { it.drifts })
        // Every lamp is as it was before the show.
        assertEquals(lamps.map { it.isOn }, rig.bridge.lights.values.map { it.isOn })
        assertEquals(lamps.map { it.brightness }, rig.bridge.lights.values.map { it.brightness })
    }

    @Test
    fun aStopThatDoesNotReachTheBridgeLeavesThePlaceListed() = runTest {
        val rig = Rig(this)
        handedOver(rig, study)
        rig.bridge.down = true

        assertEquals(1, rig.handover.stop(study.key, restore = true, scope = backgroundScope))
        advanceTimeBy(3_000)

        // The bridge is still carrying the show, so the place is listed again and stays remembered.
        assertEquals(listOf("study"), rig.carried)
        assertEquals(listOf("study"), rig.remembered.map { it.place.id })

        rig.bridge.down = false
        assertEquals(1, rig.handover.stop(study.key, restore = true, scope = backgroundScope))
        advanceTimeBy(3_000)
        assertTrue(rig.carried.isEmpty())
        assertTrue(rig.remembered.isEmpty())
        assertTrue(rig.bridge.lights.values.none { it.drifts })
    }

    @Test
    fun aLightTheBridgeNoLongerHasDoesNotKeepAPlaceFromStopping() = runTest {
        val rig = Rig(this)
        handedOver(rig, study)
        rig.bridge.lights.remove("d")

        assertEquals(1, rig.handover.stop(study.key, restore = true, scope = backgroundScope))
        advanceTimeBy(3_000)

        assertTrue(rig.carried.isEmpty())
        assertTrue(rig.remembered.isEmpty())
        assertFalse(rig.bridge.lights["c"]!!.drifts)
    }

    @Test
    fun aShowThatStartsWhereABridgeCarriesOneStopsThatFirst() = runTest {
        val rig = Rig(this)
        handedOver(rig, study)

        // The zone shares lamp "c" with the study, which the bridge carries: it counts as playing.
        assertTrue(rig.handover.makeWay(desk, restore = true))
        assertTrue(rig.carried.isEmpty())
        assertTrue(rig.remembered.isEmpty())
        rig.start(desk, lava)
        advanceTimeBy(4_000)

        // The lamp the new show did not take is put back as it was before the first show.
        assertEquals(HueShowOutput.restoreCommand(lamps.first { it.id == "d" }), rig.bridge.toLight("d").single())
        assertEquals(63.0, rig.bridge.lights["d"]!!.brightness, 0.0)
        // The lamp it took keeps that record: when the new show stops, it is off again, as before any show.
        assertTrue(rig.places.stop(desk.key, restore = true))
        advanceTimeBy(4_000)
        assertFalse(rig.bridge.lights["c"]!!.isOn)
        assertEquals(30.0, rig.bridge.lights["c"]!!.brightness, 0.0)
        assertTrue(rig.bridge.lights.values.none { it.drifts })
        // A place that shares no light with it is not in the way.
        assertFalse(rig.handover.makeWay(kitchen, restore = true))
    }

    @Test
    fun makingWayWithoutPuttingBackStillsTheSceneBeforeTheNewShowSpeaks() = runTest {
        val rig = Rig(this)
        handedOver(rig, study)
        val sceneId = rig.bridge.scenes.keys.single()

        assertTrue(rig.handover.makeWay(desk, restore = false))

        // By the time this has returned the recall is out, so it cannot undo what the new show says.
        assertEquals(OnTheBridge.still(sceneId).body, rig.bridge.heard.single().command.body)
        assertTrue(rig.bridge.lights.values.none { it.drifts })
        assertTrue(rig.remembered.isEmpty())
    }

    @Test
    fun disconnectingABridgeEndsWhatItCarries() = runTest {
        val rig = Rig(this)
        handedOver(rig, study)

        assertEquals(1, rig.handover.stopBridge(bridgeId, restore = true))
        advanceTimeBy(3_000)

        assertTrue(rig.carried.isEmpty())
        assertTrue(rig.remembered.isEmpty())
        assertTrue(rig.bridge.lights.values.none { it.drifts })
        assertFalse(rig.bridge.lights["c"]!!.isOn)
        assertEquals(0, rig.handover.stopBridge(bridgeId, restore = true))
    }

    // endregion

    // region Demo mode

    @Test
    fun inDemoModeAShowThatWasPlayingIsPlayingWhenTheAppIsBack() = runTest {
        val rig = Rig(this)
        val dots = HueGroup("demo-room", "Demo room", GroupKind.ROOM, List(6) { "dot-$it" }, groupedLightId = "all", bridgeId = "demo")
        rig.now = 5_000
        val session = rig.places.start(PlayingPlaces.Start(dots, aurora, ShowTuning(), lights = null, restore = false))!!

        // The app is left. There is no bridge to carry anything: the place is only remembered.
        assertTrue(rig.handover.handOver(session, lights = null, restore = false))
        assertTrue(rig.bridge.heard.isEmpty())
        assertTrue(rig.playing.isEmpty())
        val record = rig.remembered.single()
        assertTrue(record.demo)
        assertNull(record.sceneId)
        assertEquals(dots, record.place)
        assertEquals("aurora", record.showId)

        // The app is back, and so is the show, from its beginning.
        val handover = rig.newHandover()
        handover.load(demo = true, bridgeIds = emptyList())
        val resumed = ArrayList<CarriedPlace>()
        handover.takeOverDemo { resumed += it; true }

        assertEquals(listOf(record), resumed)
        assertTrue(handover.carriedPlaces.isEmpty())
        assertTrue(rig.remembered.isEmpty())
        assertTrue(rig.bridge.heard.isEmpty())
        assertEquals(0, rig.bridge.askedForScenes)
    }

    @Test
    fun whatDemoModeRememberedEndsWithDemoMode() = runTest {
        val rig = Rig(this)
        val dots = HueGroup("demo-room", "Demo room", GroupKind.ROOM, List(6) { "dot-$it" }, groupedLightId = "all", bridgeId = "demo")
        val session = rig.places.start(PlayingPlaces.Start(dots, aurora, ShowTuning(), lights = null, restore = false))!!
        assertTrue(rig.handover.handOver(session, lights = null, restore = false))

        // A bridge was paired since: nothing of demo mode plays there.
        val handover = rig.newHandover()
        handover.load(demo = false, bridgeIds = listOf(bridgeId))

        assertTrue(handover.carriedPlaces.isEmpty())
        assertTrue(rig.remembered.isEmpty())
    }

    // endregion

    // region Two devices, one room (section 9)

    /** Another device starts a show in a scene of the app: it writes its own mark there. */
    private fun Rig.anotherDeviceStarts(sceneId: String) {
        bridge.scenes.getValue(sceneId).appdata = "lohd.another0000"
    }

    private fun Rig.sceneIn(where: HueGroup): String = bridge.scenes.values.single { it.group == where.id }.id

    @Test
    fun aPlaceGivesWayWhenAnotherDeviceStartsAShowThere() = runTest {
        val rig = Rig(this)
        playing(rig, kitchen)
        playing(rig, study, lava)
        rig.anotherDeviceStarts(rig.sceneIn(kitchen))

        advanceTimeBy(3_100)

        // The show there has ended, and it is said once. The other place plays on.
        assertEquals(listOf("study"), rig.playing)
        assertEquals(listOf("kitchen"), rig.gaveWay)
        rig.bridge.heard.clear()
        advanceTimeBy(20_000)
        assertEquals(listOf("kitchen"), rig.gaveWay)
        // Nothing more is said to its lights, and no scene is touched: they are the other show's.
        assertTrue(rig.bridge.toLight("a").isEmpty() && rig.bridge.toLight("b").isEmpty())
        assertTrue(rig.bridge.heard.none { it.command.id == "group-kitchen" })
        assertTrue(rig.bridge.aboutScenes.isEmpty())
        assertEquals("lohd.another0000", rig.bridge.scenes.getValue(rig.sceneIn(kitchen)).appdata)
        // Nothing is left to be carried on either.
        assertTrue(rig.carried.isEmpty() && rig.remembered.isEmpty())
    }

    /**
     * The room has the app's scene from an earlier evening, and the bridge says "done" to the new mark but goes
     * on showing the old one, for a while or for good. Nobody else is there: the show plays on, is handed over
     * and is taken over again.
     */
    private fun anOldMarkIsNotAnotherDevice(ignores: Boolean, stale: Int) = runTest {
        val rig = Rig(this)
        rig.bridge.put(FakeHueBridge.Scene("old", "kitchen", "lohd.earlierrun0", listOf("a", "b")))
        rig.bridge.ignoresMarks = ignores
        rig.bridge.staleReadings = stale
        val session = playing(rig, kitchen)
        advanceTimeBy(20_000)
        assertEquals(listOf("kitchen"), rig.playing)
        assertTrue(rig.gaveWay.isEmpty())

        assertTrue(rig.handover.handOver(session, rig.lightsOf(kitchen), restore = true))
        advanceTimeBy(3_000)
        assertEquals(listOf("kitchen"), rig.carried)
        assertEquals(1, rig.bridge.recalls.size)
        assertTrue(rig.handover.takeOver(bridgeId) { rig.resume(it) })
        assertEquals(listOf("kitchen"), rig.playing)

        // The next show there is no other device's either, and another device is still seen.
        playing(rig, kitchen, lava)
        advanceTimeBy(20_000)
        assertEquals(listOf("kitchen"), rig.playing)
        assertTrue(rig.gaveWay.isEmpty())
        rig.anotherDeviceStarts("old")
        advanceTimeBy(3_100)
        assertTrue(rig.playing.isEmpty())
        assertEquals(listOf("kitchen"), rig.gaveWay)
    }

    @Test
    fun aMarkTheBridgeShowsLateIsNotAnotherDevice() = anOldMarkIsNotAnotherDevice(ignores = false, stale = 4)

    @Test
    fun aMarkTheBridgeNeverTakesIsNotAnotherDevice() = anOldMarkIsNotAnotherDevice(ignores = true, stale = 0)

    @Test
    fun theNextRunKnowsAnOldMarkTheBridgeStillShows() = runTest {
        val rig = Rig(this)
        rig.bridge.put(FakeHueBridge.Scene("old", "kitchen", "lohd.earlierrun0", listOf("a", "b")))
        rig.bridge.ignoresMarks = true
        handedOver(rig, kitchen)
        val handover = rig.newHandover()
        handover.load(demo = false, bridgeIds = listOf(bridgeId))

        assertTrue(handover.takeOver(bridgeId) { rig.resume(it) })
        assertEquals(listOf("kitchen"), rig.playing)
    }

    @Test
    fun givingWayDropsWhatWaitsAndForgetsHowTheLightsWere() = runTest {
        val rig = Rig(this)
        val session = playing(rig, kitchen)
        // Commands of the show wait in the queue, and a new mark for its scene with them.
        for (id in listOf("a", "b")) rig.queues.submit(bridgeId, HueShowOutput.stillCommand(lamps.first { it.id == id }))
        rig.anotherDeviceStarts(rig.sceneIn(kitchen))
        val before = rig.bridge.heard.size

        rig.handover.look(bridgeId)
        // They were submitted in this very moment, so at most the one on its way is still heard.
        advanceTimeBy(10_000)

        assertTrue(rig.playing.isEmpty())
        assertTrue("${rig.bridge.heard.drop(before)}", rig.bridge.heard.size - before <= 1)
        assertEquals(null, rig.places.records(bridgeId).of("a"))
        assertFalse(rig.handover.handOver(session, rig.lightsOf(kitchen), restore = true))
    }

    @Test
    fun aPlaceGivesWayToAShowInAZoneThatSharesOneOfItsLights() = runTest {
        val rig = Rig(this)
        rig.bridge.put(FakeHueBridge.Scene("s-desk", "desk", "lohd.old00000000", listOf("b", "c")))
        playing(rig, kitchen)
        advanceTimeBy(9_000)
        // A mark from before is nobody's new show.
        assertEquals(listOf("kitchen"), rig.playing)

        rig.anotherDeviceStarts("s-desk")
        advanceTimeBy(3_100)

        assertEquals(listOf("kitchen"), rig.gaveWay)
    }

    @Test
    fun ourOwnShowInASecondPlaceMakesNoPlaceGiveWay() = runTest {
        val rig = Rig(this)
        playing(rig, kitchen)
        playing(rig, study, lava)
        playing(rig, study, aurora)
        advanceTimeBy(20_000)

        assertEquals(listOf("kitchen", "study"), rig.playing)
        assertTrue(rig.gaveWay.isEmpty())
    }

    @Test
    fun aBridgeIsAskedOnceEveryThreeSecondsHoweverManyPlacesPlayThere() = runTest {
        val rig = Rig(this)
        playing(rig, kitchen)
        playing(rig, study, lava)
        advanceTimeBy(5_000)
        val before = rig.bridge.askedForScenes

        advanceTimeBy(30_000)
        assertEquals(10, rig.bridge.askedForScenes - before)

        // A bridge that does not answer changes nothing, and is asked again.
        rig.bridge.down = true
        advanceTimeBy(9_000)
        rig.bridge.down = false
        assertEquals(listOf("kitchen", "study"), rig.playing)
        rig.anotherDeviceStarts(rig.sceneIn(study))
        advanceTimeBy(3_100)
        assertEquals(listOf("study"), rig.gaveWay)

        // With nothing left to play nobody asks any more.
        rig.places.stop(kitchen.key, restore = true)
        rig.handover.playingChanged()
        advanceTimeBy(4_000)
        val after = rig.bridge.askedForScenes
        advanceTimeBy(30_000)
        assertEquals(after, rig.bridge.askedForScenes)
    }

    @Test
    fun aBridgeThatTakesLongToAnswerIsAskedLessOften() = runTest {
        assertEquals(3_000L, Handover.pauseAfter(750))
        assertEquals(3_004L, Handover.pauseAfter(751))
        val rig = Rig(this)
        playing(rig, kitchen)
        rig.bridge.scenesTakeMs = 2_000
        advanceTimeBy(12_000)
        val before = rig.bridge.askedForScenes

        // Two seconds for the answer and eight of rest.
        advanceTimeBy(50_000)

        assertEquals(5, rig.bridge.askedForScenes - before)
    }

    @Test
    fun aPausedPlaceGivesWayAsWell() = runTest {
        val rig = Rig(this)
        val session = playing(rig, kitchen)
        session.engine.pause()
        rig.anotherDeviceStarts(rig.sceneIn(kitchen))

        advanceTimeBy(3_100)

        assertEquals(listOf("kitchen"), rig.gaveWay)
    }

    @Test
    fun aPlaceIsNotHandedOverWhenAnotherDeviceStartedAShowThereMeanwhile() = runTest {
        val rig = Rig(this)
        val session = playing(rig, kitchen)
        val sceneId = rig.sceneIn(kitchen)
        // Between two looks.
        rig.anotherDeviceStarts(sceneId)
        rig.bridge.heard.clear()

        assertFalse(rig.handover.handOver(session, rig.lightsOf(kitchen), restore = true))
        advanceTimeBy(5_000)

        assertTrue(rig.bridge.recalls.isEmpty() && rig.bridge.aboutScenes.isEmpty())
        assertEquals(listOf("kitchen"), rig.gaveWay)
        assertTrue(rig.playing.isEmpty() && rig.carried.isEmpty() && rig.remembered.isEmpty())
        assertEquals("lohd.another0000", rig.bridge.scenes.getValue(sceneId).appdata)
    }

    @Test
    fun theLightsAreToldOnceMoreEightSecondsAfterTheStart() = runTest {
        val rig = Rig(this)
        val session = rig.start(kitchen, lava)
        advanceTimeBy(7_900)
        // The show itself says nothing from here on, so that what comes is the repeat.
        session.engine.stop()
        advanceTimeBy(50)
        rig.bridge.heard.clear()
        advanceTimeBy(1_500)

        for (id in listOf("a", "b")) {
            val again = rig.bridge.toLight(id).single().body
            assertTrue("$again", again.keys.containsAll(listOf("on", "dimming", "color", "dynamics")))
            assertTrue((((again["dynamics"] as Map<*, *>)["duration"]) as Number).toInt() >= 400)
        }
        rig.bridge.heard.clear()
        advanceTimeBy(30_000)
        assertTrue(rig.bridge.toLight("a").isEmpty())
    }

    @Test
    fun aShowThatIsHeldOrCarriedOrTakenOverIsNotToldAgain() = runTest {
        val held = Rig(this)
        val session = held.start(kitchen, lava)
        advanceTimeBy(7_000)
        session.engine.pause()
        advanceTimeBy(500)
        held.bridge.heard.clear()
        advanceTimeBy(5_000)
        assertTrue(held.bridge.toLight("a").isEmpty() && held.bridge.toLight("b").isEmpty())
        held.places.stopAll(restore = false)

        val carried = Rig(this)
        handedOver(carried, study)
        advanceTimeBy(10_000)
        assertTrue(carried.bridge.toLight("c").isEmpty() && carried.bridge.toLight("d").isEmpty())

        // Taken over: the show plays again, but nobody gave way to it just now.
        assertTrue(carried.handover.takeOver(bridgeId) { carried.resume(it) })
        advanceTimeBy(7_900)
        carried.places.sessions.single().engine.stop()
        advanceTimeBy(50)
        carried.bridge.heard.clear()
        advanceTimeBy(5_000)
        assertTrue(carried.bridge.heard.none { !it.isAboutAScene })
    }

    @Test
    fun liveSoundSaysThatItStartedAndWritesNothingElse() = runTest {
        val rig = Rig(this)
        rig.bridge.put(FakeHueBridge.Scene("s1", "kitchen", "lohd.old00000000", listOf("a", "b"), speed = 0.3))

        playing(rig, kitchen, liveSound)

        val said = rig.bridge.aboutScenes.single().command
        assertEquals(HueCommand.PUT, said.method)
        assertEquals("s1", said.id)
        assertEquals(mapOf("metadata" to mapOf("name" to "Light of Huedot", "appdata" to appdata(1))), said.body)
        assertEquals(0.3, rig.bridge.scenes.getValue("s1").speed!!, 0.0)
        // It gives way like any other.
        rig.anotherDeviceStarts("s1")
        advanceTimeBy(3_100)
        assertEquals(listOf("kitchen"), rig.gaveWay)

        // Where the app has no scene none is made for it, and it still looks.
        playing(rig, study, liveSound)
        assertEquals(setOf("s1"), rig.bridge.scenes.keys)
        rig.bridge.put(FakeHueBridge.Scene("s2", "study", "lohd.another0000", listOf("c", "d")))
        advanceTimeBy(3_100)
        assertEquals(listOf("kitchen", "study"), rig.gaveWay)
    }

    @Test
    fun withTheSwitchOffNothingIsWrittenAndThePlaceStillGivesWay() = runTest {
        val rig = Rig(this)
        rig.goOn = false
        playing(rig, kitchen)
        assertTrue(rig.bridge.aboutScenes.isEmpty() && rig.bridge.scenes.isEmpty())

        rig.bridge.put(FakeHueBridge.Scene("s1", "kitchen", "lohd.another0000", listOf("a", "b")))
        advanceTimeBy(3_100)

        assertEquals(listOf("kitchen"), rig.gaveWay)
    }

    // endregion
}
