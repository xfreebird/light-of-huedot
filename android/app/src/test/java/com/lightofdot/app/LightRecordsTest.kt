package com.lightofdot.app

import com.lightofdot.app.hue.HueCommand
import com.lightofdot.app.hue.HueLight
import com.lightofdot.app.playback.LightRecords
import com.lightofdot.app.shows.HueShowOutput
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** How a light was before any show, and how that record moves with the light from place to place. */
class LightRecordsTest {

    private fun lamp(id: String, brightness: Double) = HueLight(
        id = id, name = id, deviceId = "device-$id",
        supportsDimming = true, supportsColor = false, supportsColorTemperature = false,
        isOn = true, brightness = brightness,
    )

    private val a = lamp("a", 30.0)
    private val b = lamp("b", 60.0)

    @Test
    fun aLightIsRecordedTheFirstTimeAShowTakesIt() {
        val records = LightRecords()
        assertEquals(listOf("a", "b"), records.missing(listOf("a", "b")))

        records.take(listOf("a", "b"), listOf(a, b))

        assertTrue(records.missing(listOf("a", "b")).isEmpty())
        assertEquals(a, records.of("a"))
        assertTrue(records.isHeld("a"))
    }

    @Test
    fun aLightThatHasARecordKeepsItWhoeverTakesItNext() {
        val records = LightRecords()
        records.take(listOf("a"), listOf(a))

        // Another place takes it over, and the bridge now describes it as the show left it.
        records.take(listOf("a", "b"), listOf(a.copy(brightness = 99.0), b))

        assertEquals(a, records.of("a"))
        assertEquals(b, records.of("b"))
    }

    @Test
    fun releasingGivesTheCommandsThatPutTheLightsBack() {
        val records = LightRecords()
        records.take(listOf("a", "b"), listOf(a, b))

        val commands = records.release(listOf("b", "a", "never-touched"))

        assertEquals(listOf(HueShowOutput.restoreCommand(b), HueShowOutput.restoreCommand(a)), commands)
        assertFalse(records.isHeld("a"))
    }

    @Test
    fun aRecordStaysUntilTheCommandThatPutsTheLightBackHasGoneOut() {
        val records = LightRecords()
        records.take(listOf("a"), listOf(a))
        val back = records.release(listOf("a")).single()

        // Still known, so a show that starts now does not ask the bridge.
        assertTrue(records.missing(listOf("a")).isEmpty())
        assertEquals(a, records.of("a"))

        // Another command for the same light going out changes nothing.
        records.settled(HueCommand(HueCommand.LIGHT, "a", mapOf("on" to mapOf("on" to true))))
        assertEquals(a, records.of("a"))
        // Nor does a room command that happens to have the same id.
        records.settled(HueCommand(HueCommand.GROUPED_LIGHT, "a", back.body))
        assertEquals(a, records.of("a"))

        // The queue hands back a command of its own that says the same.
        records.settled(HueCommand(back.resource, back.id, LinkedHashMap(back.body)))
        assertNull(records.of("a"))
        assertEquals(listOf("a"), records.missing(listOf("a")))
    }

    @Test
    fun aShowThatStartsOnALightOnItsWayBackTakesTheRecordOver() {
        val records = LightRecords()
        records.take(listOf("a"), listOf(a))
        val back = records.release(listOf("a")).single()

        records.take(listOf("a"), listOf(a.copy(brightness = 99.0)))
        // The command that was putting it back was dropped from the queue; had it gone out, it is too late now.
        records.settled(back)

        assertTrue(records.isHeld("a"))
        assertEquals(a, records.of("a"))
        assertEquals(listOf(back), records.release(listOf("a")))
    }

    @Test
    fun releasingTwiceAsksForTheSameStateAgain() {
        val records = LightRecords()
        records.take(listOf("a"), listOf(a))

        val first = records.release(listOf("a"))
        val second = records.release(listOf("a"))

        assertEquals(first, second)
    }

    @Test
    fun forgettingLeavesTheLightsAsTheyAre() {
        val records = LightRecords()
        records.take(listOf("a", "b"), listOf(a, b))
        records.release(listOf("b"))

        records.forget(listOf("a", "b"))

        assertNull(records.of("a"))
        assertNull(records.of("b"))
    }

    @Test
    fun whenTheQueueIsGoneTheLightsOnTheirWayBackAreForgottenAndTheOthersKept() {
        val records = LightRecords()
        records.take(listOf("a", "b"), listOf(a, b))
        records.release(listOf("b"))

        records.forgetLeaving()

        assertEquals(a, records.of("a"))
        assertNull(records.of("b"))
    }
}
