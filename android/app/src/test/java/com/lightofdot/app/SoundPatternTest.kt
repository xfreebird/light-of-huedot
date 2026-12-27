package com.lightofdot.app

import com.lightofdot.app.core.DotColor
import com.lightofdot.app.core.Rgb
import com.lightofdot.app.shows.PatternContext
import com.lightofdot.app.shows.PatternKind
import com.lightofdot.app.shows.ShowCatalog
import com.lightofdot.app.shows.ShowEngine
import com.lightofdot.app.shows.ShowFrame
import com.lightofdot.app.shows.SoundPattern
import com.lightofdot.app.sound.SoundReading
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import kotlin.math.pow
import kotlin.random.Random

class SoundPatternTest {

    private val config = ShowCatalog.byId("sound")!!

    /** Plays the pattern the way the engine does, hearing [readings] one after the other from step 1 on. */
    private fun play(count: Int, readings: List<SoundReading>): List<ShowFrame> {
        val pattern = SoundPattern()
        val context = PatternContext(count = count, config = config, random = Random(1))
        val frames = ArrayList<ShowFrame>()
        for (step in 0..readings.size) {
            if (step > 0) context.sound = readings[step - 1]
            val frame = pattern.next(context)
            frames += frame
            context.step += 1
            context.elapsedMs += frame.holdMs
        }
        return frames
    }

    private fun assertColor(expected: Rgb, actual: Rgb) {
        assertEquals("red of $actual", expected.r, actual.r, 1e-9)
        assertEquals("green of $actual", expected.g, actual.g, 1e-9)
        assertEquals("blue of $actual", expected.b, actual.b, 1e-9)
    }

    @Test
    fun theShowIsTheAgreedOne() {
        assertEquals("Live Sound", config.name)
        assertEquals("Colours follow your voice", config.tagline)
        assertEquals(
            "Sing, talk, whistle or play music near this device. The note sets the colour and the loudness " +
                "sets the brightness. Sound is analysed on this device; nothing is recorded or sent anywhere.",
            config.description,
        )
        assertEquals(PatternKind.SOUND, config.pattern)
        assertEquals(
            listOf("#FF2D55", "#FFB300", "#00E676", "#00B8FF", "#7C4DFF", "#FF4FD8").map { Rgb.hex(it) },
            config.palette,
        )
        assertEquals(0.08, config.baseBrightness, 0.0)
        assertEquals(0.25, config.minBrightness, 0.0)
        assertEquals(1.0, config.maxBrightness, 0.0)
        assertEquals(125.0, config.stepMs, 0.0)
        assertEquals("sound", ShowCatalog.all.last().id)
    }

    @Test
    fun oneOrTwoLightsAreNotRetargetedFasterThanThreeTimesASecond() {
        val loud = SoundReading(level = 1.0, pitchHz = 220.0, clarity = 1.0)
        for (count in 1..8) {
            val frame = play(count = count, readings = listOf(loud))[1]
            // Each light waits for every other light's turn, so its own pace is the wait times the count.
            val perLightMs = maxOf(frame.holdMs, frame.minHoldMs) * count
            assertTrue("$count lights: $perLightMs ms", perLightMs >= 350.0 - 1e-9)
        }
        assertEquals(350.0, play(count = 1, readings = listOf(loud))[1].minHoldMs, 0.0)
        assertTrue(play(count = 3, readings = listOf(loud))[1].minHoldMs < config.stepMs)
        assertTrue("a clap makes the lights jump, so the show carries the notice", config.intense)
    }

    @Test
    fun itOpensWithEveryLightDimInTheFirstColour() {
        val first = play(count = 4, readings = emptyList()).single()
        val all = first.all!!
        assertTrue(first.dots.isEmpty())
        assertEquals(config.palette[0], all.state.color)
        assertEquals(config.baseBrightness, all.state.brightness, 0.0)
        assertEquals(600.0, all.transitionMs, 0.0)
        assertEquals(700.0, first.holdMs, 0.0)
    }

    @Test
    fun silenceLeavesTheLightAtItsRestingBrightness() {
        val frame = play(count = 3, readings = listOf(SoundReading.SILENT))[1]
        val command = frame.dots.getValue(0)
        assertEquals(config.baseBrightness, command.state.brightness, 0.0)
        assertColor(DotColor.hsv(0.0, 0.6, 1.0), command.state.color)
        assertEquals(600.0, command.transitionMs, 0.0)
        assertEquals(config.stepMs, frame.holdMs, 0.0)
    }

    @Test
    fun aLoudClearNoteIsAPureColourAtFullBrightnessAndArrivesQuickly() {
        val frame = play(count = 3, readings = listOf(SoundReading(level = 1.0, pitchHz = 220.0, clarity = 1.0)))[1]
        val command = frame.dots.getValue(0)
        assertColor(Rgb(1.0, 0.0, 0.0), command.state.color)
        assertEquals(config.maxBrightness, command.state.brightness, 1e-9)
        assertEquals(120.0, command.transitionMs, 0.0)
        assertEquals(config.stepMs, frame.holdMs, 0.0)
    }

    @Test
    fun theLightsAreVisitedInTurn() {
        val loud = SoundReading(level = 1.0, pitchHz = 220.0, clarity = 1.0)
        val frames = play(count = 3, readings = List(7) { loud }).drop(1)
        assertEquals(listOf(0, 1, 2, 0, 1, 2, 0), frames.map { it.dots.keys.single() })
        for (frame in frames) assertNull(frame.all)
    }

    @Test
    fun aLightGetsBrighterQuicklyAndDimmerSlowly() {
        val loud = SoundReading(level = 1.0, pitchHz = 220.0, clarity = 1.0)
        val soft = SoundReading(level = 0.2, pitchHz = 220.0, clarity = 1.0)
        // One light, so every step is the same light: up, the same again, down, up.
        val frames = play(count = 1, readings = listOf(loud, loud, soft, loud)).drop(1)
        assertEquals(listOf(120.0, 350.0, 350.0, 120.0), frames.map { it.dots.getValue(0).transitionMs })
        val expected = config.minBrightness + (config.maxBrightness - config.minBrightness) * 0.2.pow(0.6)
        assertEquals(expected, frames[2].dots.getValue(0).state.brightness, 1e-9)
    }

    @Test
    fun aSoundWithoutANoteKeepsTheLastColourButPaler() {
        val note = SoundReading(level = 0.5, pitchHz = 261.63, clarity = 0.8)
        val noise = SoundReading(level = 0.5, pitchHz = null, clarity = 0.1)
        val frames = play(count = 2, readings = listOf(note, noise, SoundReading.SILENT)).drop(1)
        val hue = SoundReading.hueOf(261.63)
        assertColor(DotColor.hsv(hue, 0.55 + 0.45 * 0.8, 1.0), frames[0].dots.getValue(0).state.color)
        assertColor(DotColor.hsv(hue, 0.3, 1.0), frames[1].dots.getValue(1).state.color)
        // Silence keeps the colour of the last note as well.
        assertColor(DotColor.hsv(hue, 0.6, 1.0), frames[2].dots.getValue(0).state.color)
    }

    @Test
    fun withoutAMicrophoneTheEngineFeedsThePreviewSound() {
        val engine = ShowEngine(config, count = 3, groupAvailable = true)
        engine.advance()
        engine.commit()
        engine.advance()
        // The preview sound is never silent, so the first light has left its resting brightness.
        assertTrue(engine.dots.value[0].state.brightness >= config.minBrightness)
    }

    @Test
    fun withAMicrophoneTheEngineUsesWhatItHears() {
        val heard = ArrayList<SoundReading>()
        val engine = ShowEngine(config, count = 3, groupAvailable = true)
        engine.soundSource = { SoundReading(level = 1.0, pitchHz = 440.0, clarity = 1.0).also { heard += it } }
        engine.advance()
        engine.commit()
        engine.advance()
        assertNotNull(heard.firstOrNull())
        val dot = engine.dots.value[0]
        assertColor(Rgb(1.0, 0.0, 0.0), dot.state.color)
        assertEquals(1.0, dot.state.brightness, 1e-9)
        assertEquals(120, dot.transitionMs)
    }
}
