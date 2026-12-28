package com.lightofdot.app

import com.lightofdot.app.hue.BridgeQueues
import com.lightofdot.app.hue.GroupKind
import com.lightofdot.app.hue.HueCommand
import com.lightofdot.app.hue.HueException
import com.lightofdot.app.hue.HueGroup
import com.lightofdot.app.hue.HueLight
import com.lightofdot.app.playback.DemoPlaces
import com.lightofdot.app.playback.PlaceSession
import com.lightofdot.app.playback.PlayingPlaces
import com.lightofdot.app.shows.HueShowOutput
import com.lightofdot.app.shows.ShowCatalog
import com.lightofdot.app.shows.ShowConfig
import com.lightofdot.app.shows.ShowLoad
import com.lightofdot.app.shows.ShowTuning
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.advanceTimeBy
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Shows playing in the places of two bridges at once (spec/bridges.md, sections 3 and 4). Each bridge has
 * its own queue, as in the app, and both call their lamps and rooms by the same ids, which is what two
 * bridges of one home may well do. Time is virtual, and nothing here reaches a bridge.
 */
@OptIn(ExperimentalCoroutinesApi::class)
class PlayingBridgesTest {

    private val north = "bridge-north"
    private val south = "bridge-south"

    private val aurora = ShowCatalog.byId("aurora")!!
    private val lava = ShowCatalog.byId("lava")!!
    private val zen = ShowCatalog.byId("zen")!!

    /** The lamps of a bridge as they are before any show. Those of the south are dimmer, to tell them apart. */
    private fun lampsOf(bridge: String) = listOf("a", "b", "c", "d").mapIndexed { index, id ->
        HueLight(
            id = id, name = "Lamp $id", deviceId = "device-$id",
            supportsDimming = true, supportsColor = true, supportsColorTemperature = true,
            isOn = true, brightness = (if (bridge == north) 60.0 else 20.0) + index, x = 0.4, y = 0.4,
        )
    }

    private fun place(bridge: String, id: String, vararg lightIds: String, kind: GroupKind = GroupKind.ROOM) =
        HueGroup(id = id, name = id, kind = kind, lightIds = lightIds.toList(), groupedLightId = "group-$id", bridgeId = bridge)

    // Both bridges have a room "kitchen" with the lamps "a" and "b".
    private val northKitchen = place(north, "kitchen", "a", "b")
    private val northStudy = place(north, "study", "c", "d")
    private val northHome = place(north, "home", "a", "b", "c", "d", kind = GroupKind.HOME)
    private val southKitchen = place(south, "kitchen", "a", "b")
    private val southDen = place(south, "den", "c")

    /** The places, wired to a queue for each bridge the way the app wires them. */
    private inner class Rig(scope: CoroutineScope) {
        /** What reached each bridge, in order. */
        val arrived = HashMap<String, ArrayList<HueCommand>>()

        /** The bridges that answer nothing at the moment. */
        val down = HashSet<String>()
        val outOfReach = ArrayList<String>()
        var now = 1_000L

        val places: PlayingPlaces = PlayingPlaces(
            scope = scope,
            submit = { bridge, command -> queues.submit(bridge, command) },
            drop = { bridge, keys -> queues.drop(bridge, keys) },
            clock = { now },
        )
        val queues: BridgeQueues = BridgeQueues(
            scope = scope,
            onSent = { bridge, command -> places.commandSent(command, bridge) },
            onFailed = { bridge, command, _ -> places.commandFailed(command, bridge) },
            // Eight failures in a row: the shows of that bridge's places stop, and the lights are left alone.
            onOutOfReach = { bridge ->
                outOfReach += bridge
                places.stopBridge(bridge, restore = false)
            },
        )

        init {
            for (bridge in listOf(north, south)) {
                queues.open(bridge) { command ->
                    if (bridge in down) throw HueException.Unreachable()
                    arrived.getOrPut(bridge) { ArrayList() } += command
                }
            }
        }

        suspend fun start(where: HueGroup, show: ShowConfig = aurora, restore: Boolean = true): PlaceSession? {
            now += 1_000
            val lamps = lampsOf(where.bridgeId)
            return places.start(
                PlayingPlaces.Start(
                    place = where,
                    config = show,
                    tuning = ShowTuning(),
                    lights = where.lightIds.map { id -> lamps.first { it.id == id } },
                    restore = restore,
                    fetch = { lamps },
                ),
            )
        }

        val playing: List<String> get() = places.sessions.map { it.place.key }

        fun at(bridge: String): List<HueCommand> = arrived[bridge].orEmpty()

        fun forget() = arrived.clear()
    }

    private fun TestScope.rig() = Rig(backgroundScope)

    private fun restoreOf(bridge: String, lightId: String): HueCommand =
        HueShowOutput.restoreCommand(lampsOf(bridge).first { it.id == lightId })

    // region Several places at once, whichever bridge they are on

    @Test
    fun placesOfTwoBridgesPlayAtTheSameTime() = runTest {
        val rig = rig()

        rig.start(northKitchen, aurora)
        rig.start(southKitchen, lava)
        rig.start(southDen, zen)

        assertEquals(listOf("$north/kitchen", "$south/kitchen", "$south/den"), rig.playing)
        assertEquals(listOf("aurora", "lava", "zen"), rig.places.sessions.map { it.config.id })
        assertTrue(rig.places.sessions.all { it.engine.isRunning })
    }

    @Test
    fun aShowOnOneBridgeNeverStopsAShowOnAnother() = runTest {
        val rig = rig()
        val there = rig.start(southKitchen, lava)!!

        // The same room id and the same lamp ids, on the other bridge: another place altogether.
        rig.start(northKitchen, aurora)
        // And all the lights of that other bridge.
        rig.start(northHome, zen)

        assertEquals(listOf("$south/kitchen", "$north/home"), rig.playing)
        assertTrue(there.engine.isRunning)
        assertEquals("lava", rig.places.sessionIn("$south/kitchen")?.config?.id)
    }

    @Test
    fun onItsOwnBridgeAPlaceStillStopsTheOnesItSharesLightsWith() = runTest {
        val rig = rig()
        rig.start(northKitchen, aurora)
        rig.start(northStudy, lava)
        rig.start(southKitchen, zen)

        rig.start(northHome, zen)

        assertEquals(listOf("$south/kitchen", "$north/home"), rig.playing)
    }

    @Test
    fun atMostOneShowPlaysInAPlace() = runTest {
        val rig = rig()
        rig.start(southKitchen, aurora)
        rig.start(northKitchen, aurora)

        rig.start(southKitchen, lava)

        assertEquals(listOf("$north/kitchen", "$south/kitchen"), rig.playing)
        assertEquals("lava", rig.places.sessionIn("$south/kitchen")?.config?.id)
        assertEquals("aurora", rig.places.sessionIn("$north/kitchen")?.config?.id)
    }

    // endregion

    // region One queue each

    @Test
    fun aShowSendsToTheBridgeOfItsPlaceAndToNoOther() = runTest {
        val rig = rig()

        rig.start(northKitchen, aurora)
        advanceTimeBy(20_000)

        assertTrue(rig.at(north).isNotEmpty())
        assertTrue(rig.at(south).isEmpty())
        assertTrue(rig.at(north).all { it.key in northKitchen.commandKeys })

        rig.forget()
        rig.start(southDen, lava)
        advanceTimeBy(20_000)

        assertTrue(rig.at(south).isNotEmpty())
        assertTrue(rig.at(south).all { it.key in southDen.commandKeys })
        assertTrue(rig.at(north).all { it.key in northKitchen.commandKeys })
    }

    @Test
    fun aShowPacesItselfByTheLightsDrivenOnItsOwnBridge() = runTest {
        val rig = rig()
        val first = rig.start(northKitchen, aurora)!!
        assertEquals(ShowLoad(lights = 2, groups = 1), first.engine.load)

        // A show on the other bridge takes nothing from this one's budget.
        val other = rig.start(southKitchen, lava)!!
        val den = rig.start(southDen, zen)!!
        assertEquals(ShowLoad(lights = 2, groups = 1), first.engine.load)
        // The den has one lamp, which a room command would not help.
        assertEquals(ShowLoad(lights = 3, groups = 1), other.engine.load)
        assertEquals(ShowLoad(lights = 3, groups = 1), den.engine.load)

        val second = rig.start(northStudy, zen)!!
        assertEquals(ShowLoad(lights = 4, groups = 2), first.engine.load)
        assertEquals(ShowLoad(lights = 4, groups = 2), second.engine.load)
        assertEquals(ShowLoad(lights = 3, groups = 1), other.engine.load)

        rig.places.stop("$south/den", restore = true)
        assertEquals(ShowLoad(lights = 2, groups = 1), other.engine.load)
        assertEquals(ShowLoad(lights = 4, groups = 2), first.engine.load)
    }

    @Test
    fun aShowThatWaitsLeavesItsOwnBridgeToTheOthersThere() = runTest {
        val rig = rig()
        val kitchen = rig.start(northKitchen, aurora)!!
        val study = rig.start(northStudy, lava)!!
        val there = rig.start(southKitchen, zen)!!

        study.engine.pause()
        rig.places.shareTheBudget()

        assertEquals(ShowLoad(lights = 2, groups = 1), kitchen.engine.load)
        assertEquals(ShowLoad(lights = 2, groups = 1), there.engine.load)
    }

    @Test
    fun demoModeWithTwoBridgesPacesEachByItsOwnDots() = runTest {
        val rig = rig()
        val bridges = DemoPlaces.bridges(2)

        for (place in bridges.flatMap { it.places }) {
            rig.now += 1_000
            rig.places.start(PlayingPlaces.Start(place, aurora, ShowTuning(), lights = null, restore = false))
        }

        val loads = rig.places.sessions.associate { it.place.id to it.engine.load }
        // Six and four dots on the first, three on the second.
        assertEquals(ShowLoad(lights = 10, groups = 2), loads[DemoPlaces.ROOM_ID])
        assertEquals(ShowLoad(lights = 10, groups = 2), loads[DemoPlaces.KITCHEN_ID])
        assertEquals(ShowLoad(lights = 3, groups = 1), loads[DemoPlaces.BEDROOM_ID])
    }

    // endregion

    // region Lights put back place by place

    @Test
    fun theLightsOfEachBridgeAreRememberedForThatBridge() = runTest {
        val rig = rig()
        rig.start(northKitchen, aurora)
        rig.start(southKitchen, lava)

        // Lamp "a" of the north and lamp "a" of the south were not the same before their shows.
        assertEquals(lampsOf(north)[0], rig.places.records(north).of("a"))
        assertEquals(lampsOf(south)[0], rig.places.records(south).of("a"))
        assertNull(rig.places.records(south).of("c"))
    }

    @Test
    fun stoppingAPlacePutsItsLightsBackThroughItsOwnBridge() = runTest {
        val rig = rig()
        rig.start(northKitchen, aurora)
        rig.start(southKitchen, lava)
        advanceTimeBy(5_000)
        rig.forget()

        assertTrue(rig.places.stop("$south/kitchen", restore = true))
        advanceTimeBy(1_000)

        assertEquals(listOf("$north/kitchen"), rig.playing)
        assertEquals(listOf(restoreOf(south, "a"), restoreOf(south, "b")), rig.at(south))
        // The north got nothing but its own show.
        assertTrue(rig.at(north).none { it == restoreOf(north, "a") || it == restoreOf(south, "a") })
        // Once they are back, their records are done with; the north's are still held.
        assertNull(rig.places.records(south).of("a"))
        assertEquals(lampsOf(north)[0], rig.places.records(north).of("a"))
    }

    @Test
    fun stopAllStopsTheShowsOfEveryBridge() = runTest {
        val rig = rig()
        rig.start(northKitchen, aurora)
        rig.start(southKitchen, lava)
        rig.start(southDen, zen)
        advanceTimeBy(5_000)
        rig.forget()

        assertEquals(3, rig.places.stopAll(restore = true))
        advanceTimeBy(2_000)

        assertTrue(rig.playing.isEmpty())
        assertEquals(listOf(restoreOf(north, "a"), restoreOf(north, "b")), rig.at(north))
        assertEquals(listOf(restoreOf(south, "a"), restoreOf(south, "b"), restoreOf(south, "c")), rig.at(south))
    }

    // endregion

    // region A bridge that is disconnected

    @Test
    fun disconnectingOneOfTwoBridgesWhileBothPlayStopsOnlyItsShows() = runTest {
        val rig = rig()
        val stays = rig.start(northKitchen, aurora)!!
        val goes = listOf(rig.start(southKitchen, lava)!!, rig.start(southDen, zen)!!)
        advanceTimeBy(5_000)
        rig.forget()

        // What the app does when a bridge is disconnected.
        assertEquals(2, rig.places.stopBridge(south, restore = true))
        rig.queues.close(south)
        advanceTimeBy(2_000)

        assertEquals(listOf("$north/kitchen"), rig.playing)
        assertTrue(stays.engine.isRunning)
        assertTrue(goes.none { it.engine.isRunning })
        // Its lights are put back, through its own queue, although the bridge is no longer one of ours.
        assertEquals(listOf(restoreOf(south, "a"), restoreOf(south, "b"), restoreOf(south, "c")), rig.at(south))
        // The show that is left now has the north to itself, as before.
        assertEquals(ShowLoad(lights = 2, groups = 1), stays.engine.load)

        // And it plays on.
        rig.forget()
        advanceTimeBy(20_000)
        assertTrue(rig.at(north).isNotEmpty())
        assertTrue(rig.at(south).isEmpty())
        assertEquals(0, rig.places.stopBridge(south, restore = true))
    }

    @Test
    fun whoeverListensHearsOnceThatTheShowsOfABridgeStopped() = runTest {
        var changes = 0
        val places = PlayingPlaces(scope = backgroundScope, onChange = { changes += 1 })
        for (place in listOf(northKitchen, southKitchen, southDen)) {
            places.start(PlayingPlaces.Start(place, aurora, ShowTuning(), lights = null, restore = false))
        }
        changes = 0

        assertEquals(2, places.stopBridge(south, restore = false))
        assertEquals(1, changes)
        // A bridge nothing plays on changes nothing.
        assertEquals(0, places.stopBridge(south, restore = false))
        assertEquals(1, changes)
        assertEquals(listOf("$north/kitchen"), places.sessions.map { it.place.key })
    }

    // endregion

    // region A bridge that cannot be reached

    @Test
    fun eightFailuresInARowOnABridgeStopTheShowsOfItsPlacesOnly() = runTest {
        val rig = rig()
        val stays = rig.start(northKitchen, aurora)!!
        rig.start(southKitchen, lava)
        rig.start(southDen, zen)
        advanceTimeBy(5_000)

        rig.down += south
        rig.forget()
        advanceTimeBy(60_000)

        assertEquals(listOf(south), rig.outOfReach)
        assertEquals(listOf("$north/kitchen"), rig.playing)
        assertTrue(stays.engine.isRunning)
        // The north went on getting its show all the while, and the south got nothing.
        assertTrue(rig.at(north).isNotEmpty())
        assertTrue(rig.at(south).isEmpty())
    }

    @Test
    fun aBridgeThatFailsNowAndThenKeepsItsShows() = runTest {
        val rig = rig()
        rig.start(northKitchen, aurora)
        rig.start(southKitchen, lava)
        advanceTimeBy(5_000)

        // Out for a moment, long enough for a few commands to fail, and back.
        rig.down += south
        advanceTimeBy(500)
        rig.down -= south
        advanceTimeBy(60_000)

        assertTrue(rig.outOfReach.isEmpty())
        assertEquals(listOf("$north/kitchen", "$south/kitchen"), rig.playing)
    }

    @Test
    fun whenBothBridgesAreOutOfReachEachLosesItsOwnShows() = runTest {
        val rig = rig()
        rig.start(northKitchen, aurora)
        rig.start(southKitchen, lava)
        advanceTimeBy(5_000)

        rig.down += listOf(north, south)
        advanceTimeBy(120_000)

        assertEquals(setOf(north, south), rig.outOfReach.toSet())
        assertEquals(2, rig.outOfReach.size)
        assertTrue(rig.playing.isEmpty())
    }

    // endregion

    // region Pausing

    @Test
    fun aPauseBelongsToOnePlaceOfOneBridge() = runTest {
        val rig = rig()
        rig.start(northKitchen, aurora)
        rig.start(southKitchen, lava)

        assertTrue(rig.places.pauseByUser("$south/kitchen", paused = true))

        assertTrue(rig.places.sessionIn("$south/kitchen")!!.pausedByUser)
        assertFalse(rig.places.sessionIn("$north/kitchen")!!.pausedByUser)
        // A room id alone names no place any more.
        assertFalse(rig.places.pauseByUser("kitchen", paused = true))
        assertFalse(rig.places.stop("kitchen", restore = true))
        runCurrent()
        assertEquals(2, rig.playing.size)
    }

    // endregion
}
