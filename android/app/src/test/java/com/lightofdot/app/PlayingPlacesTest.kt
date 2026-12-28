package com.lightofdot.app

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
import com.lightofdot.app.shows.ShowLoad
import com.lightofdot.app.shows.ShowTuning
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.async
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.advanceTimeBy
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Several places playing at once (spec/rooms.md): which shows stop when one starts, what happens to the
 * lights, and how the shows share the bridge. Time is virtual, and nothing here reaches a bridge.
 */
@OptIn(ExperimentalCoroutinesApi::class)
class PlayingPlacesTest {

    private val aurora = ShowCatalog.byId("aurora")!!
    private val lava = ShowCatalog.byId("lava")!!
    private val zen = ShowCatalog.byId("zen")!!

    /** A home of five lamps, as they are before any show: on, each with a brightness of its own. */
    private val home = listOf("a", "b", "c", "d", "e").mapIndexed { index, id ->
        HueLight(
            id = id, name = "Lamp $id", deviceId = "device-$id",
            supportsDimming = true, supportsColor = true, supportsColorTemperature = true,
            isOn = true, brightness = 20.0 + index * 10, x = 0.4, y = 0.4,
        )
    }

    private fun place(id: String, vararg lightIds: String, kind: GroupKind = GroupKind.ROOM) =
        HueGroup(id = id, name = id, kind = kind, lightIds = lightIds.toList(), groupedLightId = "group-$id")

    private val kitchen = place("kitchen", "a", "b")
    private val bedroom = place("bedroom", "c", "d")
    private val hall = place("hall", "e")

    /** A zone inside the kitchen. */
    private val counter = place("counter", "b", kind = GroupKind.ZONE)
    private val wholeHome = place("home", "a", "b", "c", "d", "e", kind = GroupKind.HOME)

    /** The places with what they handed to the bridge's queue and what they took out of it. */
    private inner class Rig(scope: CoroutineScope) {
        val sent = ArrayList<HueCommand>()
        val dropped = ArrayList<String>()
        var changes = 0
        var asked = 0
        var now = 1_000L

        /** What the bridge says about the lights when it is asked. */
        var bridge: List<HueLight> = home

        val places = PlayingPlaces(
            scope = scope,
            submit = { _, command -> sent += command },
            drop = { _, keys -> dropped += keys },
            clock = { now },
            onChange = { changes += 1 },
        )

        suspend fun start(where: HueGroup, show: com.lightofdot.app.shows.ShowConfig = aurora, restore: Boolean = true): PlaceSession? {
            now += 1_000
            return places.start(request(where, show, restore))
        }

        fun request(where: HueGroup, show: com.lightofdot.app.shows.ShowConfig = aurora, restore: Boolean = true) =
            PlayingPlaces.Start(
                place = where,
                config = show,
                tuning = ShowTuning(),
                lights = where.lightIds.map { id -> home.first { it.id == id } },
                restore = restore,
                fetch = {
                    asked += 1
                    bridge
                },
            )

        val playing: List<String> get() = places.sessions.map { it.place.id }

        /** The lights that were told to go back to how they were, in the order they were told. */
        val putBack: List<String> get() = sent.filter { it in restores }.map { it.id }

        fun clear() {
            sent.clear()
            dropped.clear()
        }
    }

    /** The command that puts each lamp of the home back the way it was before any show. */
    private val restores = home.map { HueShowOutput.restoreCommand(it) }

    private fun TestScope.rig() = Rig(backgroundScope)

    // region Places and their shows

    @Test
    fun placesThatShareNoLightPlayAtTheSameTimeEachWithItsOwnShow() = runTest {
        val rig = rig()

        val first = rig.start(kitchen, aurora)
        val second = rig.start(bedroom, lava)
        val third = rig.start(hall, zen)

        assertEquals(listOf("kitchen", "bedroom", "hall"), rig.playing)
        assertEquals(listOf("aurora", "lava", "zen"), rig.places.sessions.map { it.config.id })
        // Each has its own start time, and a later show the higher number.
        assertEquals(listOf(2_000L, 3_000L, 4_000L), rig.places.sessions.map { it.startedAtMs })
        assertTrue(first!!.order < second!!.order && second.order < third!!.order)
        assertTrue(rig.places.sessions.all { it.engine.isRunning })
        assertEquals(listOf(2, 2, 1), rig.places.sessions.map { it.engine.count })
        assertTrue(rig.putBack.isEmpty())
    }

    @Test
    fun aShowStartedWhereOnePlaysReplacesItWithoutPuttingTheLightsBack() = runTest {
        val rig = rig()
        val before = rig.start(kitchen, aurora)!!
        rig.start(bedroom, zen)
        val asked = rig.asked

        val after = rig.start(kitchen, lava)!!

        assertEquals(listOf("bedroom", "kitchen"), rig.playing)
        assertEquals("lava", rig.places.sessionIn("kitchen")!!.config.id)
        assertFalse(before.engine.isRunning)
        assertTrue(after.engine.isRunning)
        assertTrue("the lights were put back in between", rig.putBack.isEmpty())
        // The record of how the lights were is kept, so the bridge is not asked again.
        assertEquals(asked, rig.asked)
        assertEquals(home[0], rig.places.records().of("a"))
    }

    @Test
    fun aPlaceThatSharesALightStopsTheOtherAndTakesTheRecordOfThatLight() = runTest {
        val rig = rig()
        rig.start(kitchen, aurora)
        rig.start(bedroom, zen)
        rig.clear()
        val asked = rig.asked
        // From now on the bridge would describe the lights as the show has left them.
        rig.bridge = home.map { it.copy(brightness = 99.0, x = 0.1, y = 0.1) }

        rig.start(counter, lava)

        // The kitchen's show stopped, the bedroom's plays on.
        assertEquals(listOf("bedroom", "counter"), rig.playing)
        // Only the kitchen light the zone did not take was put back.
        assertEquals(listOf("a"), rig.putBack)
        // The one it took kept its record, without asking the bridge about it.
        assertEquals(asked, rig.asked)
        assertTrue(rig.places.records().isHeld("b"))
        assertEquals(home[1], rig.places.records().of("b"))

        rig.clear()
        assertTrue(rig.places.stop("counter", restore = true))

        // Stopping there puts it back to what it was before any show.
        assertEquals(listOf(restores[1]), rig.sent)
        assertEquals(listOf("bedroom"), rig.playing)
    }

    @Test
    fun theWholeHomeStopsEveryRoomAndARoomStopsTheWholeHome() = runTest {
        val rig = rig()
        rig.start(kitchen, aurora)
        rig.start(bedroom, zen)

        rig.start(wholeHome, lava)

        assertEquals(listOf("home"), rig.playing)
        // Every light of the rooms is in the home, so none was put back.
        assertTrue(rig.putBack.isEmpty())
        // Only the hall light had no record yet.
        assertEquals(3, rig.asked)

        rig.clear()
        rig.start(bedroom, zen)

        assertEquals(listOf("bedroom"), rig.playing)
        assertEquals(listOf("a", "b", "e"), rig.putBack)
        assertTrue(rig.places.records().isHeld("c") && rig.places.records().isHeld("d"))
    }

    @Test
    fun stopEndsTheShowOfOnePlaceAndPutsItsLightsBack() = runTest {
        val rig = rig()
        rig.start(kitchen, aurora)
        val other = rig.start(bedroom, zen)!!
        rig.clear()

        assertTrue(rig.places.stop("kitchen", restore = true))

        assertEquals(listOf("bedroom"), rig.playing)
        assertTrue(other.engine.isRunning)
        assertEquals(listOf(restores[0], restores[1]), rig.sent)
        // Nothing plays there any more.
        assertFalse(rig.places.stop("kitchen", restore = true))
        assertFalse(rig.places.stop("garage", restore = true))
    }

    @Test
    fun stopAllEndsEveryShow() = runTest {
        val rig = rig()
        val sessions = listOf(rig.start(kitchen, aurora)!!, rig.start(bedroom, zen)!!, rig.start(hall, lava)!!)
        rig.clear()

        assertEquals(3, rig.places.stopAll(restore = true))

        assertTrue(rig.playing.isEmpty())
        assertTrue(sessions.none { it.engine.isRunning })
        assertEquals(listOf("a", "b", "c", "d", "e"), rig.putBack)
        assertEquals(0, rig.places.stopAll(restore = true))
    }

    @Test
    fun withoutPuttingBackTheLightsStayAndTheirRecordsAreForgotten() = runTest {
        val rig = rig()
        rig.start(kitchen, aurora)
        rig.clear()

        rig.places.stop("kitchen", restore = false)

        assertTrue(rig.sent.isEmpty())
        assertNull(rig.places.records().of("a"))
        // The next show there asks the bridge again.
        rig.start(kitchen, lava)
        assertEquals(2, rig.asked)
    }

    @Test
    fun whoeverListensHearsOfEveryChangeBeforeTheShowSendsAFrame() = runTest {
        val rig = rig()

        rig.start(kitchen, aurora)
        assertEquals(1, rig.changes)
        assertTrue("the show sent a frame before anyone heard of it", rig.sent.isEmpty())

        rig.start(bedroom, zen)
        rig.places.stop("kitchen", restore = true)
        rig.places.stopAll(restore = true)
        assertEquals(4, rig.changes)
    }

    @Test
    fun theOneToldOfANewShowMayPauseItBeforeItsFirstFrame() = runTest {
        var places: PlayingPlaces? = null
        val sent = ArrayList<HueCommand>()
        places = PlayingPlaces(
            scope = backgroundScope,
            submit = { _, command -> sent += command },
            // As the app does for a show that may not run yet: off screen and without a notification.
            onChange = { places!!.sessions.forEach { it.engine.pause() } },
        )

        val session = places.start(Rig(backgroundScope).request(kitchen))!!
        advanceTimeBy(5_000)

        assertTrue(session.engine.isPaused)
        assertTrue(sent.isEmpty())

        session.engine.resume()
        advanceTimeBy(5_000)
        assertTrue(sent.isNotEmpty())
    }

    @Test
    fun aPauseByThePersonBelongsToOnePlace() = runTest {
        val rig = rig()
        rig.start(kitchen, aurora)
        rig.start(bedroom, zen)
        val heard = rig.changes

        assertTrue(rig.places.pauseByUser("kitchen", paused = true))

        assertTrue(rig.places.sessionIn("kitchen")!!.pausedByUser)
        assertFalse(rig.places.sessionIn("bedroom")!!.pausedByUser)
        assertEquals(heard + 1, rig.changes)
        // Saying it again changes nothing, and neither does a place where nothing plays.
        assertFalse(rig.places.pauseByUser("kitchen", paused = true))
        assertFalse(rig.places.pauseByUser("hall", paused = true))
        assertEquals(heard + 1, rig.changes)

        assertTrue(rig.places.pauseByUser("kitchen", paused = false))
        assertFalse(rig.places.sessionIn("kitchen")!!.pausedByUser)
    }

    // endregion

    // region One bridge, one budget

    @Test
    fun startingAndStoppingDropOnlyTheWaitingCommandsOfThatPlace() = runTest {
        val rig = rig()
        rig.start(kitchen, aurora)
        assertEquals(kitchen.commandKeys, rig.dropped)

        rig.clear()
        rig.start(bedroom, zen)
        assertEquals(bedroom.commandKeys, rig.dropped)

        rig.clear()
        rig.places.stop("bedroom", restore = true)
        assertEquals(listOf("light/c", "light/d", "grouped_light/group-bedroom"), rig.dropped)

        // A place that takes lights from another drops that place's commands too, and nobody else's.
        rig.clear()
        rig.start(hall, lava)
        rig.clear()
        rig.start(counter, zen)
        assertEquals((kitchen.commandKeys + counter.commandKeys).toSet(), rig.dropped.toSet())
        assertTrue(rig.dropped.none { it in hall.commandKeys })
    }

    @Test
    fun everyShowPacesItselfByAllTheLightsThatAreDriven() = runTest {
        val rig = rig()
        val first = rig.start(kitchen, aurora)!!
        assertEquals(ShowLoad(lights = 2, groups = 1), first.engine.load)

        val second = rig.start(bedroom, zen)!!
        val third = rig.start(hall, lava)!!
        // Five lights in all. The hall has one lamp, which a room command would not help.
        for (session in listOf(first, second, third)) assertEquals(ShowLoad(lights = 5, groups = 2), session.engine.load)

        rig.places.stop("bedroom", restore = true)
        assertEquals(ShowLoad(lights = 3, groups = 1), first.engine.load)
        assertEquals(ShowLoad(lights = 3, groups = 1), third.engine.load)
    }

    @Test
    fun aShowThatWaitsLeavesTheBridgeToTheOthers() = runTest {
        val rig = rig()
        val first = rig.start(kitchen, aurora)!!
        val second = rig.start(bedroom, zen)!!

        second.engine.pause()
        rig.places.shareTheBudget()
        assertEquals(ShowLoad(lights = 2, groups = 1), first.engine.load)

        second.engine.resume()
        rig.places.shareTheBudget()
        assertEquals(ShowLoad(lights = 4, groups = 2), first.engine.load)
    }

    @Test
    fun aCommandThatFailedMakesItsShowSendThatLightInFullAgain() = runTest {
        val rig = rig()
        rig.start(kitchen, aurora)
        rig.start(bedroom, zen)
        advanceTimeBy(30_000)
        val seen = rig.sent.lastOrNull { !it.isGroup && it.id in kitchen.lightIds }
        assertNotNull("the kitchen's show sent nothing to a light", seen)
        // A show sends a light only what changed, so not every command says that the light is on.
        assertTrue(rig.sent.any { it.key == seen!!.key && !it.body.containsKey("on") })
        rig.clear()

        // Lost on the way: the show no longer knows how that light is, so the next command says everything.
        rig.places.commandFailed(seen!!)
        advanceTimeBy(30_000)

        val next = rig.sent.first { it.key == seen.key }
        assertTrue(next.body.containsKey("on"))
        assertTrue(next.body.containsKey("dimming"))
        // The bedroom's show was not touched by it.
        assertTrue(rig.sent.filter { it.id in bedroom.lightIds }.none { it.body.containsKey("on") })
    }

    // endregion

    // region Putting the lights back

    @Test
    fun aLightOnItsWayBackKeepsItsRecordForAShowThatStartsRightAway() = runTest {
        val rig = rig()
        rig.start(kitchen, aurora)
        rig.places.stop("kitchen", restore = true)
        // The commands that put the lights back are still waiting, and the lights still show the old show.
        rig.bridge = home.map { it.copy(brightness = 99.0, x = 0.1, y = 0.1) }

        rig.start(kitchen, lava)

        assertEquals("the bridge was asked about lights that still show a show", 1, rig.asked)
        rig.clear()
        rig.places.stop("kitchen", restore = true)
        assertEquals(listOf(restores[0], restores[1]), rig.sent)
    }

    @Test
    fun onceALightIsBackItsRecordIsDoneWith() = runTest {
        val rig = rig()
        rig.start(kitchen, aurora)
        rig.places.stop("kitchen", restore = true)
        assertEquals(home[0], rig.places.records().of("a"))

        // The queue reports each command it sent, as an object of its own.
        rig.places.commandSent(HueShowOutput.restoreCommand(home[0]))
        rig.places.commandFailed(HueShowOutput.restoreCommand(home[1]))

        assertNull(rig.places.records().of("a"))
        assertNull(rig.places.records().of("b"))
        // The person may have changed the lights since: the next show asks the bridge.
        rig.start(kitchen, lava)
        assertEquals(2, rig.asked)
    }

    @Test
    fun aShowStoppedWhileTheBridgeIsBeingAskedNeverStarts() = runTest {
        val rig = rig()
        val answer = CompletableDeferred<List<HueLight>>()
        val request = PlayingPlaces.Start(kitchen, aurora, ShowTuning(), home.take(2), restore = true, fetch = { answer.await() })

        val starting = async { rig.places.start(request) }
        runCurrent()
        assertTrue(rig.playing.isEmpty())

        assertTrue(rig.places.stop("kitchen", restore = true))
        answer.complete(home)

        assertNull(starting.await())
        assertTrue(rig.playing.isEmpty())
        assertNull(rig.places.records().of("a"))
    }

    @Test
    fun aShowThatStartsWhileAnotherWaitsForTheBridgeTakesItsTurn() = runTest {
        val rig = rig()
        val answer = CompletableDeferred<List<HueLight>>()
        val slow = PlayingPlaces.Start(kitchen, aurora, ShowTuning(), home.take(2), restore = true, fetch = { answer.await() })

        val first = async { rig.places.start(slow) }
        runCurrent()
        val second = rig.start(bedroom, zen)
        answer.complete(home)

        assertNull(first.await())
        assertSame(second, rig.places.sessions.single())
    }

    @Test
    fun whenTheBridgeCannotBeAskedNothingStartsAndTheShowsThatMadeWayHaveStopped() = runTest {
        val rig = rig()
        rig.start(counter, aurora)
        rig.clear()
        val failing = PlayingPlaces.Start(
            kitchen, lava, ShowTuning(), home.take(2), restore = true,
            fetch = { throw HueException.Unreachable() },
        )

        val error = runCatching { rig.places.start(failing) }.exceptionOrNull()

        assertTrue(error is HueException.Unreachable)
        assertTrue(rig.playing.isEmpty())
        // The light the kitchen took from the zone went back to how it was.
        assertEquals(listOf("b"), rig.putBack)
    }

    // endregion

    // region Demo mode

    @Test
    fun theDemoPlacesPlayOnTheScreenOnly() = runTest {
        val rig = rig()
        val shows = listOf(aurora, lava, zen)

        for ((index, where) in DemoPlaces.all.withIndex()) {
            val demo = PlayingPlaces.Start(where, shows[index], ShowTuning(), lights = null, restore = false)
            assertNotNull(rig.places.start(demo))
        }
        advanceTimeBy(10_000)

        assertEquals(listOf("demo-room", "demo-kitchen", "demo-bedroom"), rig.playing)
        assertEquals(listOf(6, 4, 3), rig.places.sessions.map { it.engine.count })
        assertEquals(ShowLoad(lights = 13, groups = 3), rig.places.sessions.first().engine.load)
        assertTrue(rig.places.sessions.all { it.engine.frame.value > 0 })
        assertTrue(rig.sent.isEmpty())
        assertEquals(0, rig.asked)
    }

    // endregion
}
