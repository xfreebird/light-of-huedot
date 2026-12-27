package com.lightofdot.app

import com.lightofdot.app.core.Rgb
import com.lightofdot.app.shows.CustomShow
import com.lightofdot.app.shows.PatternContext
import com.lightofdot.app.shows.PatternKind
import com.lightofdot.app.shows.ShowConfig
import com.lightofdot.app.shows.ShowFrame
import com.lightofdot.app.shows.StepColor
import com.lightofdot.app.shows.TimelinePattern
import com.lightofdot.app.shows.TimelineStep
import com.lightofdot.app.shows.patternFor
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import kotlin.random.Random

class TimelinePatternTest {

    private val amber = StepColor(0.09, 0.75, 0.9)
    private val rose = StepColor(0.95, 0.6, 0.8)
    private val blue = StepColor(0.63, 0.9, 0.5)
    private val off = StepColor(0.0, 0.0, 0.0)

    private fun show(vararg steps: TimelineStep): ShowConfig = CustomShow("custom-test", "Test", steps.toList()).toConfig()

    /** Plays a pattern the way the engine does, without the waiting. */
    private fun frames(config: ShowConfig, count: Int, steps: Int): List<ShowFrame> {
        val pattern = patternFor(config.pattern)
        val context = PatternContext(count = count, config = config, random = Random(1))
        val frames = ArrayList<ShowFrame>()
        repeat(steps) {
            val frame = pattern.next(context)
            frames += frame
            context.step += 1
            context.elapsedMs += frame.holdMs
        }
        return frames
    }

    @Test
    fun aShowFromTheEditorPlaysWithTheTimelinePattern() {
        val config = show(TimelineStep(4_000.0, 2_000.0, listOf(amber)))
        assertEquals(PatternKind.TIMELINE, config.pattern)
        assertTrue(patternFor(config.pattern) is TimelinePattern)
    }

    @Test
    fun aStepWithOneColourGoesToEveryLightAtOnceWithItsFade() {
        val config = show(
            TimelineStep(4_000.0, 2_000.0, listOf(amber)),
            TimelineStep(3_000.0, 500.0, listOf(rose)),
        )
        val (first, second) = frames(config, count = 5, steps = 2)

        val opening = first.all
        assertNotNull(opening)
        assertTrue(first.dots.isEmpty())
        assertEquals(amber.rgb, opening!!.state.color)
        assertEquals(0.9, opening.state.brightness, 0.0)
        assertEquals(2_000.0, opening.transitionMs, 0.0)
        assertEquals(4_000.0, first.holdMs, 0.0)
        assertEquals(0.0, first.minHoldMs, 0.0)

        assertEquals(rose.rgb, second.all?.state?.color)
        assertEquals(500.0, second.all?.transitionMs)
        assertEquals(3_000.0, second.holdMs, 0.0)
    }

    @Test
    fun aColourThatIsAlreadyShowingSendsNothing() {
        val config = show(TimelineStep(4_000.0, 2_000.0, listOf(amber)))
        val played = frames(config, count = 3, steps = 3)
        assertNotNull(played[0].all)
        for (again in played.drop(1)) {
            assertNull(again.all)
            assertTrue(again.dots.isEmpty())
            assertEquals(4_000.0, again.holdMs, 0.0)
        }
    }

    @Test
    fun aRefreshSendsEveryLightAgain() {
        val one = show(TimelineStep(4_000.0, 2_000.0, listOf(amber)))
        val several = show(TimelineStep(4_000.0, 2_000.0, listOf(amber, blue)))
        for (config in listOf(one, several)) {
            val pattern = patternFor(config.pattern)
            val context = PatternContext(count = 3, config = config, random = Random(1))
            val first = pattern.next(context)
            context.step += 1
            val quiet = pattern.next(context)
            context.step += 1
            context.refresh = true
            val again = pattern.next(context)
            context.step += 1
            context.refresh = false
            val quietAgain = pattern.next(context)

            assertTrue(quiet.all == null && quiet.dots.isEmpty())
            assertEquals(first.all, again.all)
            assertEquals(first.dots, again.dots)
            assertTrue(quietAgain.all == null && quietAgain.dots.isEmpty())
        }
    }

    @Test
    fun severalColoursRepeatAlongTheLightsAndOnlyChangedLightsAreSent() {
        val config = show(
            TimelineStep(2_000.0, 1_000.0, listOf(amber, blue)),
            TimelineStep(2_000.0, 400.0, listOf(amber, rose)),
        )
        val (first, second, third) = frames(config, count = 5, steps = 3)

        assertNull(first.all)
        assertEquals(setOf(0, 1, 2, 3, 4), first.dots.keys)
        assertEquals(amber.rgb, first.dots.getValue(0).state.color)
        assertEquals(blue.rgb, first.dots.getValue(1).state.color)
        assertEquals(0.5, first.dots.getValue(1).state.brightness, 0.0)
        assertEquals(amber.rgb, first.dots.getValue(4).state.color)
        assertTrue(first.dots.values.all { it.transitionMs == 1_000.0 })

        // Only the lights that were blue change; the amber ones are left alone.
        assertEquals(setOf(1, 3), second.dots.keys)
        assertEquals(rose.rgb, second.dots.getValue(1).state.color)
        assertEquals(400.0, second.dots.getValue(3).transitionMs, 0.0)

        // Back at the first step: the same two lights return to blue.
        assertEquals(setOf(1, 3), third.dots.keys)
        assertEquals(blue.rgb, third.dots.getValue(3).state.color)
    }

    @Test
    fun goingFromSeveralColoursToOneStillReachesEveryLight() {
        val config = show(
            TimelineStep(2_000.0, 1_000.0, listOf(amber, blue)),
            TimelineStep(2_000.0, 1_000.0, listOf(amber)),
        )
        val (_, second, third) = frames(config, count = 4, steps = 3)
        assertEquals(amber.rgb, second.all?.state?.color)
        assertEquals(setOf(1, 3), third.dots.keys)
    }

    @Test
    fun aStepThatJumpsIsHeldLongEnoughNotToStrobe() {
        val config = show(
            TimelineStep(300.0, 0.0, listOf(amber)),
            TimelineStep(300.0, 149.0, listOf(off)),
            TimelineStep(300.0, 150.0, listOf(rose)),
        )
        val (jump, almost, glide) = frames(config, count = 2, steps = 3)
        assertEquals(350.0, TimelinePattern.MIN_HOLD_MS, 0.0)
        assertEquals(350.0, jump.minHoldMs, 0.0)
        assertEquals(350.0, almost.minHoldMs, 0.0)
        assertEquals(0.0, glide.minHoldMs, 0.0)
        assertEquals(0.0, almost.all?.state?.brightness)
    }

    @Test
    fun theShowStartsAgainAfterItsLastStep() {
        val config = show(
            TimelineStep(1_000.0, 500.0, listOf(amber)),
            TimelineStep(2_000.0, 500.0, listOf(rose)),
            TimelineStep(3_000.0, 500.0, listOf(blue)),
        )
        val played = frames(config, count = 2, steps = 7)
        assertEquals(listOf(1_000.0, 2_000.0, 3_000.0, 1_000.0, 2_000.0, 3_000.0, 1_000.0), played.map { it.holdMs })
        assertEquals(amber.rgb, played[3].all?.state?.color)
        assertEquals(amber.rgb, played[6].all?.state?.color)
    }

    @Test
    fun framesStayWithinTheLightsThereAre() {
        val config = show(TimelineStep(1_000.0, 0.0, listOf(amber, rose, blue, off, amber, rose)))
        for (count in listOf(1, 2, 5, 12)) {
            val first = frames(config, count, steps = 1).single()
            assertEquals((0 until count).toSet(), first.dots.keys)
            for (command in first.dots.values) {
                assertTrue(command.state.brightness in 0.0..1.0)
                assertTrue(command.transitionMs >= 0.0)
            }
        }
    }

    @Test
    fun aShowWithoutStepsStillGivesTheEngineSomethingToHold() {
        val empty = ShowConfig(
            id = "custom-empty",
            name = "Empty",
            tagline = "",
            description = "",
            pattern = PatternKind.TIMELINE,
            palette = listOf(Rgb.White),
            base = Rgb.White,
        )
        val frame = frames(empty, count = 3, steps = 1).single()
        assertEquals(1_000.0, frame.holdMs, 0.0)
        assertEquals(0.5, frame.all?.state?.brightness)
        assertEquals(800.0, frame.all?.transitionMs)
    }
}
