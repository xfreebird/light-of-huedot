package com.lightofdot.app

import com.lightofdot.app.shows.BeatPattern
import com.lightofdot.app.shows.DotCommand
import com.lightofdot.app.shows.LightningPattern
import com.lightofdot.app.shows.PatternContext
import com.lightofdot.app.shows.ShowCatalog
import com.lightofdot.app.shows.ShowConfig
import com.lightofdot.app.shows.ShowFrame
import com.lightofdot.app.shows.SparklePattern
import com.lightofdot.app.shows.patternFor
import com.lightofdot.app.shows.pickDifferent
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Test
import kotlin.random.Random

class PatternsTest {

    /** Plays a pattern the way the engine does, without the waiting. */
    private fun frames(config: ShowConfig, count: Int, steps: Int = 200, seed: Int = 42): List<ShowFrame> {
        val pattern = patternFor(config.pattern)
        val context = PatternContext(count = count, config = config, random = Random(seed))
        val frames = ArrayList<ShowFrame>()
        repeat(steps) {
            val frame = pattern.next(context)
            frames += frame
            context.step += 1
            context.elapsedMs += frame.holdMs
        }
        return frames
    }

    private fun show(id: String): ShowConfig = ShowCatalog.byId(id)!!

    private fun commands(frame: ShowFrame): List<DotCommand> = frame.dots.values + listOfNotNull(frame.all)

    @Test
    fun everyShowProducesValidFramesForAnyNumberOfLights() {
        for (config in ShowCatalog.all) {
            for (count in listOf(1, 2, 5, 12)) {
                val where = "${config.id} with $count lights"
                for (frame in frames(config, count)) {
                    assertTrue(where, frame.holdMs > 0)
                    assertTrue(where, frame.minHoldMs >= 0)
                    assertTrue(where, frame.all != null || frame.dots.isNotEmpty())
                    assertTrue(where, frame.dots.keys.all { it in 0 until count })
                    for (command in commands(frame)) {
                        assertTrue(where, command.transitionMs >= 0)
                        assertTrue(where, command.state.brightness in 0.0..1.0)
                        assertTrue(where, command.state.color.r in 0.0..1.0)
                        assertTrue(where, command.state.color.g in 0.0..1.0)
                        assertTrue(where, command.state.color.b in 0.0..1.0)
                    }
                }
            }
        }
    }

    @Test
    fun everyShowOpensByAddressingAllLightsAtOnce() {
        for (config in ShowCatalog.all) {
            val first = frames(config, count = 5, steps = 1).single()
            assertNotNull(config.id, first.all)
            assertTrue(config.id, first.dots.isEmpty())
        }
    }

    @Test
    fun waveUpdatesOneLightPerStepInTurn() {
        val config = show("aurora")
        val played = frames(config, count = 5, steps = 21)
        for (step in 1..20) {
            val frame = played[step]
            assertEquals(setOf((step - 1) % 5), frame.dots.keys)
            assertEquals(5 * config.stepMs, frame.dots.values.single().transitionMs, 1e-9)
            assertEquals(config.stepMs, frame.holdMs, 1e-9)
            val brightness = frame.dots.values.single().state.brightness
            assertTrue(brightness >= config.minBrightness - 1e-9 && brightness <= config.maxBrightness + 1e-9)
        }
    }

    @Test
    fun flickerNeverPicksTheSameLightTwiceInARow() {
        val config = show("campfire")
        val played = frames(config, count = 5).drop(1)
        for ((before, after) in played.zipWithNext()) {
            assertNotEquals(before.dots.keys.single(), after.dots.keys.single())
        }
        for (frame in played) {
            val command = frame.dots.values.single()
            assertTrue(command.state.brightness in config.minBrightness..config.maxBrightness)
            assertTrue(command.transitionMs in 120.0..400.0)
            assertTrue(frame.holdMs >= config.stepMs * 0.6 && frame.holdMs <= config.stepMs * 1.5)
        }
    }

    @Test
    fun lightningFlashesAreHeldAndAlwaysFollowedByAFade() {
        val config = show("thunder")
        val played = frames(config, count = 5, steps = 400).drop(1)
        var flashes = 0
        for ((index, frame) in played.withIndex()) {
            val flash = commands(frame).any { it.transitionMs == 0.0 }
            if (flash) {
                flashes += 1
                assertEquals(LightningPattern.FLASH_MIN_HOLD_MS, frame.minHoldMs, 0.0)
                assertEquals(90.0, LightningPattern.FLASH_MIN_HOLD_MS, 0.0)
                assertTrue(frame.holdMs == 110.0 || frame.holdMs == 90.0)
                if (index + 1 < played.size) {
                    val fade = played[index + 1]
                    assertEquals(320.0, fade.minHoldMs, 0.0)
                    assertTrue(commands(fade).all { it.state.brightness == config.baseBrightness })
                    // The same lights that flashed are the ones that fade.
                    assertEquals(frame.dots.keys, fade.dots.keys)
                    assertEquals(frame.all != null, fade.all != null)
                }
            } else if (frame.minHoldMs == 0.0) {
                // A drift: one light, slowly.
                assertEquals(1, frame.dots.size)
                assertEquals(1_800.0, frame.dots.values.single().transitionMs, 0.0)
                assertTrue(frame.holdMs in 1_200.0..3_400.0)
            }
        }
        assertTrue("expected at least one strike in 400 steps", flashes > 0)
    }

    @Test
    fun chaseBouncesBetweenTheEnds() {
        val config = show("running-dot")
        val played = frames(config, count = 4, steps = 9).drop(1)
        val heads = played.map { frame ->
            frame.dots.entries.single { it.value.state.brightness == config.maxBrightness }.key
        }
        assertEquals(listOf(0, 1, 2, 3, 2, 1, 0, 1), heads)

        assertEquals(1, played[0].dots.size)
        val second = played[1]
        assertEquals(setOf(0, 1), second.dots.keys)
        assertEquals(config.stepMs * 0.35, second.dots.getValue(1).transitionMs, 1e-9)
        assertEquals(config.stepMs * 2.5, second.dots.getValue(0).transitionMs, 1e-9)
        assertEquals(config.baseBrightness, second.dots.getValue(0).state.brightness, 0.0)
        assertEquals(config.base, second.dots.getValue(0).state.color)
    }

    @Test
    fun chaseOnASingleLightBlinksIt() {
        val config = show("running-dot")
        val played = frames(config, count = 1, steps = 5).drop(1)
        assertEquals(
            listOf(config.maxBrightness, config.baseBrightness, config.maxBrightness, config.baseBrightness),
            played.map { it.dots.getValue(0).state.brightness },
        )
    }

    @Test
    fun beatMovesAtMostFourLightsAndNeverFasterThanItsLowerBound() {
        val config = show("disco")
        val played = frames(config, count = 10, steps = 13).drop(1)
        assertEquals(350.0, BeatPattern.MIN_HOLD_MS, 0.0)
        assertEquals(setOf(0, 3, 6, 9), played[0].dots.keys)
        assertEquals(setOf(1, 4, 7), played[1].dots.keys)
        assertEquals(setOf(2, 5, 8), played[2].dots.keys)
        assertEquals(setOf(0, 3, 6, 9), played[3].dots.keys)
        for ((n, frame) in played.withIndex()) {
            assertEquals(350.0, frame.minHoldMs, 0.0)
            assertEquals(config.stepMs, frame.holdMs, 0.0)
            assertTrue(frame.dots.size <= 4)
            val expected = if (n % 4 == 0) config.maxBrightness else 0.8
            for ((index, command) in frame.dots) {
                assertEquals(60.0, command.transitionMs, 0.0)
                assertEquals(expected, command.state.brightness, 1e-9)
                assertEquals(config.palette[(n + index) % config.palette.size], command.state.color)
            }
        }
    }

    @Test
    fun beatOnAFewLightsMovesAllOfThem() {
        val played = frames(show("disco"), count = 3, steps = 4).drop(1)
        for (frame in played) assertEquals(setOf(0, 1, 2), frame.dots.keys)
    }

    @Test
    fun sparkleAlternatesBetweenLightingUpAndFading() {
        for (id in listOf("starlight", "fireworks")) {
            val config = show(id)
            val played = frames(config, count = 6).drop(1)
            for (pair in played.chunked(2)) {
                if (pair.size < 2) continue
                val (ignite, fade) = pair
                assertEquals(SparklePattern.IGNITE_MIN_HOLD_MS, ignite.minHoldMs, 0.0)
                assertEquals(SparklePattern.FADE_MIN_HOLD_MS, fade.minHoldMs, 0.0)
                assertEquals(ignite.dots.keys, fade.dots.keys)
                assertTrue(ignite.dots.size in 1..2)
                if (!config.burst) assertEquals(1, ignite.dots.size)
                for (command in ignite.dots.values) {
                    assertEquals(config.attackMs, command.transitionMs, 0.0)
                    assertTrue(command.state.color in config.palette)
                    assertTrue(command.state.brightness >= config.minBrightness)
                }
                for (command in fade.dots.values) {
                    assertEquals(config.decayMs, command.transitionMs, 0.0)
                    assertEquals(config.base, command.state.color)
                    assertEquals(config.baseBrightness, command.state.brightness, 0.0)
                }
                assertEquals(config.attackMs + 120.0, ignite.holdMs, 1e-9)
                assertTrue(fade.holdMs >= config.stepMs * 0.5 && fade.holdMs <= config.stepMs * 1.5)
            }
        }
        assertEquals(150.0, SparklePattern.IGNITE_MIN_HOLD_MS, 0.0)
        assertEquals(200.0, SparklePattern.FADE_MIN_HOLD_MS, 0.0)
    }

    @Test
    fun lavaVisitsEveryLightOncePerRound() {
        val config = show("lava")
        val played = frames(config, count = 5, steps = 21).drop(1)
        for (round in played.chunked(5)) {
            assertEquals(setOf(0, 1, 2, 3, 4), round.map { it.dots.keys.single() }.toSet())
        }
        for (frame in played) {
            assertTrue(frame.dots.values.single().transitionMs in 1_500.0..12_000.0)
            assertEquals(config.stepMs, frame.holdMs, 0.0)
        }
    }

    @Test
    fun breatheSwellsAndFadesAllLightsAndMovesThroughThePalette() {
        val config = show("zen")
        val played = frames(config, count = 3, steps = 4)
        assertTrue(played.all { it.dots.isEmpty() && it.all != null })
        val (inhale, exhale, nextInhale, nextExhale) = played
        val breatheIn = inhale.all!!
        assertEquals(config.maxBrightness, breatheIn.state.brightness, 0.0)
        assertEquals(config.stepMs, breatheIn.transitionMs, 0.0)
        assertEquals(config.stepMs + 300.0, inhale.holdMs, 0.0)
        assertEquals(config.palette[0], breatheIn.state.color)

        val breatheOut = exhale.all!!
        assertEquals(config.minBrightness, breatheOut.state.brightness, 0.0)
        assertEquals(config.stepMs * 1.5, breatheOut.transitionMs, 0.0)
        assertEquals(config.stepMs * 1.5 + 300.0, exhale.holdMs, 0.0)
        assertEquals(config.palette[0], breatheOut.state.color)

        assertEquals(config.palette[1], nextInhale.all?.state?.color)
        assertEquals(config.palette[1], nextExhale.all?.state?.color)
    }

    @Test
    fun pickDifferentAvoidsThePreviousIndex() {
        val random = Random(7)
        assertEquals(0, pickDifferent(random, 1, 0))
        var previous: Int? = null
        repeat(500) {
            val pick = pickDifferent(random, 4, previous)
            assertTrue(pick in 0 until 4)
            assertNotEquals(previous, pick)
            previous = pick
        }
    }

    @Test
    fun theSameSeedGivesTheSameShow() {
        val config = show("thunder")
        assertEquals(frames(config, 6, seed = 9), frames(config, 6, seed = 9))
    }
}
