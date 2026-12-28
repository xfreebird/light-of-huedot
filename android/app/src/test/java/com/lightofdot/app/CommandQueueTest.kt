package com.lightofdot.app

import com.lightofdot.app.hue.CommandQueue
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

/** All timing here is virtual: the queue paces itself with coroutine delays, never the wall clock. */
@OptIn(ExperimentalCoroutinesApi::class)
class CommandQueueTest {

    private fun light(id: String, brightness: Double) =
        HueCommand(HueCommand.LIGHT, id, mapOf("dimming" to mapOf("brightness" to brightness)))

    private fun group(id: String) =
        HueCommand(HueCommand.GROUPED_LIGHT, id, mapOf("on" to mapOf("on" to true)))

    @Test
    fun sendsAreAtLeast125MillisecondsApart() = runTest {
        val sent = ArrayList<Pair<Long, String>>()
        val queue = CommandQueue(this, send = { sent += currentTime to it.id })

        queue.submit(light("a", 10.0))
        queue.submit(light("b", 20.0))
        queue.submit(light("c", 30.0))
        advanceUntilIdle()

        assertEquals(listOf(0L to "a", 125L to "b", 250L to "c"), sent)
    }

    @Test
    fun itIsIdleOnlyOnceEverythingHasBeenSentAndAnswered() = runTest {
        val queue = CommandQueue(this, send = { delay(40) })
        assertTrue(queue.isIdle)

        queue.submit(light("a", 10.0))
        queue.submit(light("b", 20.0))
        runCurrent()
        // "a" is on its way, "b" is waiting its turn.
        assertFalse(queue.isIdle)

        advanceTimeBy(130)
        // Nothing is waiting any more, but "b" has not been answered yet.
        assertEquals(0, queue.pendingCount)
        assertFalse(queue.isIdle)

        advanceUntilIdle()
        assertTrue(queue.isIdle)
    }

    @Test
    fun aNewerCommandForTheSameLightIsFoldedInAndKeepsItsPlace() = runTest {
        val sent = ArrayList<HueCommand>()
        val queue = CommandQueue(this, send = { sent += it })

        queue.submit(light("first", 1.0))
        queue.submit(
            HueCommand(
                HueCommand.LIGHT,
                "a",
                mapOf(
                    "dimming" to mapOf("brightness" to 10.0),
                    "color" to mapOf("xy" to mapOf("x" to 0.1, "y" to 0.2)),
                ),
            ),
        )
        queue.submit(light("b", 20.0))
        queue.submit(light("a", 55.0))
        assertEquals(2, queue.pendingCount)
        advanceUntilIdle()

        assertEquals(listOf("first", "a", "b"), sent.map { it.id })
        val merged = sent[1]
        assertEquals(mapOf("brightness" to 55.0), merged.body["dimming"])
        assertEquals(mapOf("xy" to mapOf("x" to 0.1, "y" to 0.2)), merged.body["color"])
    }

    @Test
    fun roomCommandsAreASecondApartAndDoNotHoldUpLights() = runTest {
        val sent = ArrayList<Pair<Long, String>>()
        val queue = CommandQueue(this, send = { sent += currentTime to it.key })

        queue.submit(group("g1"))
        queue.submit(group("g2"))
        queue.submit(light("a", 1.0))
        advanceUntilIdle()

        assertEquals(
            listOf(0L to "grouped_light/g1", 125L to "light/a", 1_000L to "grouped_light/g2"),
            sent,
        )
    }

    @Test
    fun aFailureIsReportedAndTheCommandDropped() = runTest {
        val failures = ArrayList<String>()
        val successes = ArrayList<String>()
        val queue = CommandQueue(
            scope = this,
            send = { if (it.id == "a") throw HueException.Unreachable() },
            onFailure = { command, error -> failures += "${command.id}:${error::class.simpleName}" },
            onSuccess = { successes += it.id },
        )

        queue.submit(light("a", 1.0))
        queue.submit(light("b", 2.0))
        advanceUntilIdle()

        assertEquals(listOf("a:Unreachable"), failures)
        assertEquals(listOf("b"), successes)
        assertEquals(0, queue.pendingCount)
    }

    @Test
    fun tooManyRequestsPausesSendingForASecond() = runTest {
        val sent = ArrayList<Pair<Long, String>>()
        val failures = ArrayList<String>()
        val queue = CommandQueue(
            scope = this,
            send = {
                sent += currentTime to it.id
                if (it.id == "a") throw HueException.RateLimited()
            },
            onFailure = { command, _ -> failures += command.id },
        )

        queue.submit(light("a", 1.0))
        queue.submit(light("b", 2.0))
        advanceUntilIdle()

        assertEquals(listOf("a"), failures)
        assertEquals(listOf(0L to "a", 1_000L to "b"), sent)
    }

    @Test
    fun atMostThreeRequestsWaitForAnAnswer() = runTest {
        var started = 0
        val queue = CommandQueue(this, send = {
            started += 1
            delay(10_000)
        })

        repeat(5) { queue.submit(light("light$it", 1.0)) }
        advanceTimeBy(5_000)
        runCurrent()
        assertEquals(3, started)

        advanceUntilIdle()
        assertEquals(5, started)
    }

    @Test
    fun clearDropsWhatHasNotBeenSent() = runTest {
        val sent = ArrayList<String>()
        val queue = CommandQueue(this, send = { sent += it.id })

        queue.submit(light("a", 1.0))
        queue.submit(light("b", 2.0))
        queue.submit(light("c", 3.0))
        queue.clear()
        advanceUntilIdle()

        assertEquals(listOf("a"), sent)
        assertTrue(queue.pendingCount == 0)
    }

    @Test
    fun droppingTakesOnlyTheNamedCommandsOutOfTheLine() = runTest {
        val sent = ArrayList<String>()
        val queue = CommandQueue(this, send = { sent += it.key })

        // Two places wait in line, turn and turn about, each with its lights and its room.
        queue.submit(light("first", 1.0))
        queue.submit(light("kitchen-1", 1.0))
        queue.submit(light("bedroom-1", 1.0))
        queue.submit(group("kitchen"))
        queue.submit(light("kitchen-2", 1.0))
        queue.submit(group("bedroom"))
        queue.submit(light("bedroom-2", 1.0))

        // The kitchen's show stops. A key nothing waits under is no trouble.
        queue.drop(listOf("light/kitchen-1", "light/kitchen-2", "grouped_light/kitchen", "light/kitchen-3"))
        assertEquals(3, queue.pendingCount)
        advanceUntilIdle()

        // The bedroom's commands went out, in the order they were in.
        assertEquals(listOf("light/first", "light/bedroom-1", "grouped_light/bedroom", "light/bedroom-2"), sent)
    }

    @Test
    fun aLightAndARoomWithTheSameIdAreDroppedApart() = runTest {
        val sent = ArrayList<String>()
        val queue = CommandQueue(this, send = { sent += it.key })

        queue.submit(light("first", 1.0))
        queue.submit(light("same", 1.0))
        queue.submit(group("same"))
        queue.drop(listOf("grouped_light/same"))
        advanceUntilIdle()

        assertEquals(listOf("light/first", "light/same"), sent)
    }

    @Test
    fun aCommandSubmittedAfterADropWaitsAtTheEndOfTheLine() = runTest {
        val sent = ArrayList<String>()
        val queue = CommandQueue(this, send = { sent += it.id })

        queue.submit(light("first", 1.0))
        queue.submit(light("a", 1.0))
        queue.submit(light("b", 1.0))
        queue.drop(listOf("light/a"))
        // The command that puts the light back: it does not jump ahead of the other place.
        queue.submit(light("a", 30.0))
        advanceUntilIdle()

        assertEquals(listOf("first", "b", "a"), sent)
    }
}
