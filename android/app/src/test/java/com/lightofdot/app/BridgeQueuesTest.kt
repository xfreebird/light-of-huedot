package com.lightofdot.app

import com.lightofdot.app.hue.BridgeQueues
import com.lightofdot.app.hue.FailureCount
import com.lightofdot.app.hue.HueCommand
import com.lightofdot.app.hue.HueException
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.delay
import kotlinx.coroutines.test.advanceTimeBy
import kotlinx.coroutines.test.advanceUntilIdle
import kotlinx.coroutines.test.currentTime
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Each bridge by itself (spec/bridges.md, section 3): its own queue with its own limits, and its own count
 * of the commands that failed in a row. Time is virtual, and nothing here reaches a bridge.
 */
@OptIn(ExperimentalCoroutinesApi::class)
class BridgeQueuesTest {

    private val north = "bridge-north"
    private val south = "bridge-south"

    private fun light(id: String, brightness: Double = 50.0) =
        HueCommand(HueCommand.LIGHT, id, mapOf("dimming" to mapOf("brightness" to brightness)))

    private fun group(id: String) =
        HueCommand(HueCommand.GROUPED_LIGHT, id, mapOf("on" to mapOf("on" to true)))

    // region One queue each

    @Test
    fun twoBridgesCarryTwiceTheCommands() = runTest {
        val sent = ArrayList<Triple<Long, String, String>>()
        val queues = BridgeQueues(this)
        queues.open(north) { sent += Triple(currentTime, north, it.id) }
        queues.open(south) { sent += Triple(currentTime, south, it.id) }

        for (id in listOf("a", "b", "c")) {
            queues.submit(north, light(id))
            queues.submit(south, light(id))
        }
        advanceUntilIdle()

        // Each bridge gets a command every 125 ms, and neither waits for the other.
        assertEquals(listOf(0L to "a", 125L to "b", 250L to "c"), sent.filter { it.second == north }.map { it.first to it.third })
        assertEquals(listOf(0L to "a", 125L to "b", 250L to "c"), sent.filter { it.second == south }.map { it.first to it.third })
    }

    @Test
    fun aRoomCommandASecondIsForEachBridge() = runTest {
        val sent = ArrayList<Triple<Long, String, String>>()
        val queues = BridgeQueues(this)
        queues.open(north) { sent += Triple(currentTime, north, it.id) }
        queues.open(south) { sent += Triple(currentTime, south, it.id) }

        queues.submit(north, group("g1"))
        queues.submit(north, group("g2"))
        queues.submit(south, group("g1"))
        advanceUntilIdle()

        assertEquals(
            listOf(Triple(0L, north, "g1"), Triple(0L, south, "g1"), Triple(1_000L, north, "g2")),
            sent.sortedWith(compareBy({ it.first }, { it.second })),
        )
    }

    @Test
    fun atMostThreeCommandsAreOnTheirWayToEachBridge() = runTest {
        val started = HashMap<String, Int>()
        val queues = BridgeQueues(this)
        for (bridge in listOf(north, south)) {
            queues.open(bridge) {
                started[bridge] = (started[bridge] ?: 0) + 1
                delay(10_000)
            }
        }

        for (id in listOf("a", "b", "c", "d", "e")) {
            queues.submit(north, light(id))
            queues.submit(south, light(id))
        }
        advanceTimeBy(5_000)

        assertEquals(mapOf(north to 3, south to 3), started)
        advanceUntilIdle()
        assertEquals(mapOf(north to 5, south to 5), started)
    }

    @Test
    fun theSameLightIdOnTwoBridgesIsTwoLights() = runTest {
        val sent = ArrayList<Pair<String, HueCommand>>()
        val queues = BridgeQueues(this)
        queues.open(north) { sent += north to it }
        queues.open(south) { sent += south to it }

        // The first of each goes out at once; the later ones wait, and are folded bridge by bridge.
        queues.submit(north, light("first"))
        queues.submit(south, light("first"))
        queues.submit(north, light("a", 10.0))
        queues.submit(south, light("a", 20.0))
        queues.submit(north, light("a", 30.0))
        advanceUntilIdle()

        assertEquals(listOf(light("first"), light("a", 30.0)), sent.filter { it.first == north }.map { it.second })
        assertEquals(listOf(light("first"), light("a", 20.0)), sent.filter { it.first == south }.map { it.second })
    }

    @Test
    fun droppingTakesTheWaitingCommandsOfOneBridgeOnly() = runTest {
        val sent = ArrayList<Pair<String, String>>()
        val queues = BridgeQueues(this)
        queues.open(north) { sent += north to it.id }
        queues.open(south) { sent += south to it.id }
        for (id in listOf("first", "a", "b")) {
            queues.submit(north, light(id))
            queues.submit(south, light(id))
        }

        queues.drop(north, listOf("light/a", "light/b"))
        advanceUntilIdle()

        assertEquals(listOf("first"), sent.filter { it.first == north }.map { it.second })
        assertEquals(listOf("first", "a", "b"), sent.filter { it.first == south }.map { it.second })
    }

    @Test
    fun aBridgeWithoutAQueueTakesNothing() = runTest {
        val sent = ArrayList<String>()
        val queues = BridgeQueues(this)
        queues.open(north) { sent += it.id }

        queues.submit(south, light("a"))
        queues.drop(south, listOf("light/a"))
        advanceUntilIdle()

        assertTrue(sent.isEmpty())
        assertTrue(queues.isOpen(north))
        assertFalse(queues.isOpen(south))
        assertTrue(queues.isIdle)
    }

    // endregion

    // region Eight failures in a row

    /** Two bridges; the ones named in [down] answer nothing. */
    private class Rig(scope: kotlinx.coroutines.CoroutineScope, bridges: List<String>) {
        val down = HashSet<String>()
        val sent = ArrayList<Pair<String, String>>()
        val failed = ArrayList<Pair<String, String>>()
        val outOfReach = ArrayList<String>()
        val queues = BridgeQueues(
            scope = scope,
            onSent = { bridge, command -> sent += bridge to command.id },
            onFailed = { bridge, command, _ -> failed += bridge to command.id },
            onOutOfReach = { outOfReach += it },
        )

        init {
            for (bridge in bridges) queues.open(bridge) { if (bridge in down) throw HueException.Unreachable() }
        }

        fun send(bridge: String, count: Int, from: Int = 0) {
            for (index in from until from + count) {
                queues.submit(bridge, HueCommand(HueCommand.LIGHT, "lamp-$index", mapOf("on" to mapOf("on" to true))))
            }
        }
    }

    @Test
    fun eightFailuresInARowPutABridgeOutOfReach() = runTest {
        val rig = Rig(this, listOf(north, south))
        rig.down += north

        rig.send(north, 7)
        advanceUntilIdle()
        assertTrue(rig.outOfReach.isEmpty())

        rig.send(north, 1, from = 7)
        advanceUntilIdle()
        assertEquals(listOf(north), rig.outOfReach)
        assertEquals(8, rig.failed.size)
    }

    @Test
    fun whatAnotherBridgeDoesCountsNeitherForNorAgainstIt() = runTest {
        val rig = Rig(this, listOf(north, south))
        rig.down += north

        // The other bridge answers every time in between. That does not start the count again.
        for (round in 0 until 8) {
            rig.send(north, 1, from = round)
            rig.send(south, 1, from = round)
            advanceUntilIdle()
        }

        assertEquals(listOf(north), rig.outOfReach)
        assertEquals(List(8) { south }, rig.sent.map { it.first })
    }

    @Test
    fun failuresOfTwoBridgesAreNotAddedUp() = runTest {
        val rig = Rig(this, listOf(north, south))
        rig.down += listOf(north, south)

        rig.send(north, 5)
        rig.send(south, 5)
        advanceUntilIdle()

        // Ten failures, but no bridge has eight.
        assertEquals(10, rig.failed.size)
        assertTrue(rig.outOfReach.isEmpty())

        rig.send(south, 3, from = 5)
        advanceUntilIdle()
        assertEquals(listOf(south), rig.outOfReach)
    }

    @Test
    fun aCommandThatArrivesStartsTheCountOfItsBridgeAgain() = runTest {
        val rig = Rig(this, listOf(north, south))
        rig.down += north
        rig.send(north, 7)
        advanceUntilIdle()

        rig.down -= north
        rig.send(north, 1, from = 7)
        advanceUntilIdle()
        rig.down += north
        rig.send(north, 7, from = 8)
        advanceUntilIdle()

        assertTrue(rig.outOfReach.isEmpty())
        rig.send(north, 1, from = 15)
        advanceUntilIdle()
        assertEquals(listOf(north), rig.outOfReach)
    }

    @Test
    fun afterEightTheCountStartsAgain() = runTest {
        val rig = Rig(this, listOf(north))
        rig.down += north

        rig.send(north, 16)
        advanceUntilIdle()

        // Told once for every eight, not once for every failure after the eighth.
        assertEquals(listOf(north, north), rig.outOfReach)
    }

    @Test
    fun aShowThatStartsDoesNotInheritFailuresFromBefore() = runTest {
        val rig = Rig(this, listOf(north))
        rig.down += north
        rig.send(north, 7)
        advanceUntilIdle()

        rig.queues.startAfresh(north)
        rig.send(north, 7, from = 7)
        advanceUntilIdle()

        assertTrue(rig.outOfReach.isEmpty())
    }

    @Test
    fun theCountIsTheSameAsOneBridgeAlwaysHad() {
        val count = FailureCount(limit = 8)

        assertEquals(List(7) { false } + true, List(8) { count.failed(north) })
        // And again from the start.
        assertFalse(count.failed(north))
        count.succeeded(north)
        assertEquals(List(7) { false }, List(7) { count.failed(north) })
        count.forget(north)
        assertFalse(count.failed(north))
    }

    // endregion

    // region A bridge that is opened again, or disconnected

    @Test
    fun openingABridgeAgainEmptiesItsQueueAndStartsItsCountAgain() = runTest {
        val rig = Rig(this, listOf(north, south))
        rig.down += north
        rig.send(north, 7)
        advanceUntilIdle()
        rig.send(north, 4, from = 7)

        // Connected again, at a new address for example. What was waiting for the old one is gone.
        val later = ArrayList<String>()
        rig.queues.open(north) { later += it.id }
        advanceUntilIdle()

        assertTrue(later.isEmpty())
        // The one that was already on its way failed, which no longer says anything about the bridge.
        assertEquals(8, rig.failed.size)
        assertTrue(rig.outOfReach.isEmpty())
        rig.send(north, 2, from = 20)
        advanceUntilIdle()
        assertEquals(listOf("lamp-20", "lamp-21"), later)
    }

    @Test
    fun aBridgeThatIsDisconnectedStillSendsWhatItsQueueHolds() = runTest {
        val rig = Rig(this, listOf(north, south))
        rig.send(north, 3)
        runCurrent()

        // Its lights are on their way back to how they were.
        rig.queues.close(north)
        assertFalse(rig.queues.isOpen(north))
        assertFalse(rig.queues.isIdle)
        rig.send(north, 1, from = 9)
        advanceUntilIdle()

        assertEquals(listOf("lamp-0", "lamp-1", "lamp-2"), rig.sent.map { it.second })
        assertTrue(rig.queues.isIdle)
    }

    @Test
    fun aBridgeThatIsDisconnectedIsNoLongerJudged() = runTest {
        val rig = Rig(this, listOf(north, south))
        rig.down += north
        rig.send(north, 12)
        runCurrent()

        rig.queues.close(north)
        advanceUntilIdle()

        assertEquals(12, rig.failed.size)
        assertTrue(rig.outOfReach.isEmpty())
    }

    @Test
    fun itIsIdleOnlyOnceEveryBridgeIs() = runTest {
        val queues = BridgeQueues(this)
        queues.open(north) { delay(40) }
        queues.open(south) { delay(400) }
        assertTrue(queues.isIdle)

        queues.submit(north, light("a"))
        queues.submit(south, light("a"))
        advanceTimeBy(100)
        // The one bridge has answered, the other has not.
        assertFalse(queues.isIdle)

        advanceUntilIdle()
        assertTrue(queues.isIdle)
    }

    // endregion
}
