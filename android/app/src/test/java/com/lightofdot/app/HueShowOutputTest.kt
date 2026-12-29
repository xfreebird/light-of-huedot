package com.lightofdot.app

import com.lightofdot.app.core.DotColor
import com.lightofdot.app.core.Rgb
import com.lightofdot.app.hue.HueCommand
import com.lightofdot.app.hue.HueLight
import com.lightofdot.app.shows.DotCommand
import com.lightofdot.app.shows.DotState
import com.lightofdot.app.shows.HueShowOutput
import com.lightofdot.app.shows.RenderedFrame
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class HueShowOutputTest {

    private val colourLight = HueLight(
        id = "c", name = "Colour", deviceId = "d1",
        supportsDimming = true, supportsColor = true, supportsColorTemperature = true,
    )
    private val whiteLight = HueLight(
        id = "w", name = "White", deviceId = "d2",
        supportsDimming = true, supportsColor = false, supportsColorTemperature = true,
        mirekMin = 153, mirekMax = 454,
    )
    private val dimLight = HueLight(
        id = "d", name = "Dim", deviceId = "d3",
        supportsDimming = true, supportsColor = false, supportsColorTemperature = false,
    )

    private val red = Rgb(1.0, 0.0, 0.0)
    private val redXy = DotColor.toXy(red)

    private fun dot(index: Int, color: Rgb, brightness: Double, transitionMs: Double = 400.0) =
        RenderedFrame(dots = mapOf(index to DotCommand(DotState(color, brightness), transitionMs)))

    private fun everyDot(color: Rgb, brightness: Double, transitionMs: Double = 400.0) =
        RenderedFrame(all = DotCommand(DotState(color, brightness), transitionMs))

    private fun xy(x: Double, y: Double) = mapOf("xy" to mapOf("x" to x, "y" to y))

    @Test
    fun theFirstCommandIsCompleteAndARepeatSendsNothing() {
        val sent = ArrayList<HueCommand>()
        val output = HueShowOutput(listOf(colourLight), null) { sent += it }

        assertEquals(1, output.apply(dot(0, red, 0.5)))
        val first = sent.single()
        assertEquals("light/c", first.key)
        assertEquals(
            mapOf(
                "on" to mapOf("on" to true),
                "dimming" to mapOf("brightness" to 50.0),
                "color" to xy(redXy.x, redXy.y),
                "dynamics" to mapOf("duration" to 400),
            ),
            first.body,
        )

        assertEquals(0, output.apply(dot(0, red, 0.5)))
        assertEquals(1, sent.size)
    }

    @Test
    fun onlyWhatChangedIsSent() {
        val sent = ArrayList<HueCommand>()
        val output = HueShowOutput(listOf(colourLight), null) { sent += it }
        output.apply(dot(0, red, 0.5))

        output.apply(dot(0, red, 0.8, transitionMs = 250.4))
        assertEquals(
            mapOf("dimming" to mapOf("brightness" to 80.0), "dynamics" to mapOf("duration" to 250)),
            sent[1].body,
        )

        output.apply(dot(0, Rgb(0.0, 0.0, 1.0), 0.8))
        assertEquals(setOf("color", "dynamics"), sent[2].body.keys)

        // Changes too small to see are not worth a command.
        assertEquals(0, output.apply(dot(0, Rgb(0.0, 0.0, 1.0), 0.803)))
    }

    @Test
    fun zeroBrightnessSwitchesOffAndComingBackSendsEverythingAgain() {
        val sent = ArrayList<HueCommand>()
        val output = HueShowOutput(listOf(colourLight), null) { sent += it }
        output.apply(dot(0, red, 0.5))

        output.apply(dot(0, red, 0.0))
        assertEquals(mapOf("on" to mapOf("on" to false), "dynamics" to mapOf("duration" to 400)), sent[1].body)
        assertEquals(0, output.apply(dot(0, red, 0.0)))

        output.apply(dot(0, red, 0.5))
        assertEquals(setOf("on", "dimming", "color", "dynamics"), sent[2].body.keys)
        assertEquals(mapOf("on" to true), sent[2].body["on"])
    }

    @Test
    fun whiteOnlyLampsGetAColourTemperatureAndPlainDimmersJustBrightness() {
        val sent = ArrayList<HueCommand>()
        val output = HueShowOutput(listOf(whiteLight, dimLight), null) { sent += it }

        output.apply(dot(0, red, 1.0))
        assertEquals(
            mapOf(
                "on" to mapOf("on" to true),
                "dimming" to mapOf("brightness" to 100.0),
                "color_temperature" to mapOf("mirek" to 454),
                "dynamics" to mapOf("duration" to 400),
            ),
            sent[0].body,
        )

        output.apply(dot(1, red, 1.0))
        assertEquals(setOf("on", "dimming", "dynamics"), sent[1].body.keys)
    }

    @Test
    fun aRoomWideFrameIsOneGroupCommandWhenTheRoomHasOne() {
        val sent = ArrayList<HueCommand>()
        val output = HueShowOutput(listOf(colourLight, whiteLight), "g") { sent += it }

        assertEquals(1, output.apply(everyDot(red, 0.5, transitionMs = 900.0)))
        val first = sent.single()
        assertTrue(first.isGroup)
        assertEquals("grouped_light/g", first.key)
        assertEquals(
            mapOf(
                "on" to mapOf("on" to true),
                "dimming" to mapOf("brightness" to 50.0),
                "color" to xy(redXy.x, redXy.y),
                "dynamics" to mapOf("duration" to 900),
            ),
            first.body,
        )

        // Everything is known to be on now, so the next room command does not repeat it.
        output.apply(everyDot(red, 0.9))
        assertFalse(sent[1].body.containsKey("on"))

        // The colour light already has this state; the white one still needs its colour temperature.
        assertEquals(0, output.apply(dot(0, red, 0.9)))
        output.apply(dot(1, red, 0.9))
        assertEquals(
            mapOf("color_temperature" to mapOf("mirek" to 454), "dynamics" to mapOf("duration" to 400)),
            sent[2].body,
        )
    }

    @Test
    fun withoutAGroupARoomWideFrameGoesToEachLight() {
        val sent = ArrayList<HueCommand>()
        val output = HueShowOutput(listOf(colourLight, whiteLight, dimLight), null) { sent += it }
        assertEquals(3, output.apply(everyDot(red, 0.5)))
        assertEquals(listOf("light/c", "light/w", "light/d"), sent.map { it.key })

        val single = ArrayList<HueCommand>()
        val alone = HueShowOutput(listOf(colourLight), "g") { single += it }
        assertEquals(1, alone.apply(everyDot(red, 0.5)))
        assertEquals("light/c", single.single().key)
    }

    @Test
    fun aFailedCommandMakesTheNextOneCompleteAgain() {
        val sent = ArrayList<HueCommand>()
        val output = HueShowOutput(listOf(colourLight), null) { sent += it }
        output.apply(dot(0, red, 0.5))

        output.forget(sent[0])
        assertEquals(1, output.apply(dot(0, red, 0.5)))
        assertEquals(setOf("on", "dimming", "color", "dynamics"), sent[1].body.keys)
    }

    @Test
    fun dotsWithoutALightAreIgnored() {
        val sent = ArrayList<HueCommand>()
        val output = HueShowOutput(listOf(colourLight), null) { sent += it }
        assertEquals(0, output.apply(dot(3, red, 0.5)))
        assertTrue(sent.isEmpty())
    }

    @Test
    fun brightnessBecomesAPercentageBetweenOneAndAHundred() {
        assertEquals(1.0, HueShowOutput.percent(0.004), 0.0)
        assertEquals(33.3, HueShowOutput.percent(0.3333), 0.0)
        assertEquals(100.0, HueShowOutput.percent(1.0), 0.0)
        assertEquals(100.0, HueShowOutput.percent(1.7), 0.0)
    }

    @Test
    fun restoringPutsALightBackAsItWas() {
        // A light that was off is given its colour and brightness all the same, and is not switched by that
        // command: writing its state is what ends the drift in a light a bridge carried a show on with
        // (spec/on-the-bridge.md, section 6). It is switched off afterwards, by a command of its own.
        val wasOff = colourLight.copy(isOn = false, brightness = 40.0, x = 0.4, y = 0.3, mirek = null)
        assertEquals(
            mapOf(
                "dimming" to mapOf("brightness" to 40.0),
                "color" to xy(0.4, 0.3),
                "dynamics" to mapOf("duration" to 400),
            ),
            HueShowOutput.restoreCommand(wasOff).body,
        )
        assertEquals(mapOf("on" to mapOf("on" to false)), HueShowOutput.offCommand(wasOff.id).body)
        assertEquals(wasOff.id, HueShowOutput.offCommand(wasOff.id).id)

        val wasColour = colourLight.copy(isOn = true, brightness = 40.0, x = 0.4, y = 0.3, mirek = null)
        assertEquals(
            mapOf(
                "on" to mapOf("on" to true),
                "dimming" to mapOf("brightness" to 40.0),
                "color" to xy(0.4, 0.3),
                "dynamics" to mapOf("duration" to 400),
            ),
            HueShowOutput.restoreCommand(wasColour).body,
        )

        val wasWhite = colourLight.copy(isOn = true, brightness = 75.0, x = 0.45, y = 0.41, mirek = 366)
        assertEquals(
            mapOf(
                "on" to mapOf("on" to true),
                "dimming" to mapOf("brightness" to 75.0),
                "color_temperature" to mapOf("mirek" to 366),
                "dynamics" to mapOf("duration" to 400),
            ),
            HueShowOutput.restoreCommand(wasWhite).body,
        )
    }

    @Test
    fun stillingGivesALightItsOldColourAndBrightnessWithoutSwitchingIt() {
        // For a light that still drifts when its show is over: on or off, it stays what someone made it.
        for (on in listOf(true, false)) {
            val was = colourLight.copy(isOn = on, brightness = 40.0, x = 0.4, y = 0.3, mirek = null)
            assertEquals(
                mapOf(
                    "dimming" to mapOf("brightness" to 40.0),
                    "color" to xy(0.4, 0.3),
                    "dynamics" to mapOf("duration" to 400),
                ),
                HueShowOutput.stillCommand(was).body,
            )
        }
    }

    @Test
    fun whenTheLightsMayBeDriftingTheFirstFrameReachesEachLightByItself() {
        val sent = ArrayList<HueCommand>()
        val output = HueShowOutput(listOf(colourLight, colourLight.copy(id = "second")), "group-1") { sent += it }
        val green = Rgb(0.0, 1.0, 0.0)

        // As a rule one command to the room does it.
        output.apply(everyDot(red, 0.5))
        assertEquals(listOf(HueCommand.GROUPED_LIGHT), sent.map { it.resource })

        // A command to the room was seen to leave drifting lights drifting; a command to a light ends it.
        sent.clear()
        output.reachEachLightNext()
        output.apply(everyDot(green, 0.5))
        assertEquals(listOf(HueCommand.LIGHT, HueCommand.LIGHT), sent.map { it.resource })
        assertEquals(listOf("c", "second"), sent.map { it.id })

        // Only that once.
        sent.clear()
        output.apply(everyDot(red, 0.5))
        assertEquals(listOf(HueCommand.GROUPED_LIGHT), sent.map { it.resource })

        // A place that was on its way to the bridge and stays with the app: every light is told everything
        // again, whatever it was told last.
        sent.clear()
        output.startOver()
        output.apply(everyDot(red, 0.5))
        assertEquals(listOf(HueCommand.LIGHT, HueCommand.LIGHT), sent.map { it.resource })
        assertTrue(sent.all { it.body.keys.containsAll(listOf("on", "dimming", "color")) })
    }
}
