package com.lightofdot.app

import com.lightofdot.app.core.Rgb
import com.lightofdot.app.shows.CustomShow
import com.lightofdot.app.shows.DotCommand
import com.lightofdot.app.shows.DotState
import com.lightofdot.app.shows.RenderedFrame
import com.lightofdot.app.shows.ShowCatalog
import com.lightofdot.app.shows.ShowEngine
import com.lightofdot.app.shows.ShowFrame
import com.lightofdot.app.shows.ShowLoad
import com.lightofdot.app.shows.StepColor
import com.lightofdot.app.shows.TimelineStep
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.test.advanceTimeBy
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

@OptIn(ExperimentalCoroutinesApi::class)
class ShowEngineTest {

    private val command = DotCommand(DotState(Rgb.White, 1.0), 200.0)

    private fun dots(count: Int) = (0 until count).associateWith { command }

    @Test
    fun aFrameLastsItsHoldDividedBySpeed() {
        val frame = ShowFrame(dots = dots(1), holdMs = 300.0)
        val normal = ShowEngine.timing(frame, count = 5, groupAvailable = true, speed = 1.0)
        assertEquals(300.0, normal.realHoldMs, 1e-9)
        assertEquals(1.0, normal.stretch, 1e-9)

        val fast = ShowEngine.timing(frame, count = 5, groupAvailable = true, speed = 2.0)
        assertEquals(150.0, fast.realHoldMs, 1e-9)
        assertEquals(0.5, fast.stretch, 1e-9)

        val slow = ShowEngine.timing(frame, count = 5, groupAvailable = true, speed = 0.25)
        assertEquals(1_200.0, slow.realHoldMs, 1e-9)
        assertEquals(4.0, slow.stretch, 1e-9)
    }

    @Test
    fun aFrameIsNeverShorterThanItsCommandsTakeToSend() {
        val frame = ShowFrame(dots = dots(3), holdMs = 110.0, minHoldMs = 90.0)
        val timing = ShowEngine.timing(frame, count = 5, groupAvailable = true, speed = 1.0)
        assertEquals(375.0, timing.realHoldMs, 1e-9)
        assertEquals(375.0 / 110.0, timing.stretch, 1e-9)
    }

    @Test
    fun speedCannotPushAFrameBelowItsLowerBound() {
        val frame = ShowFrame(dots = dots(1), holdMs = 500.0, minHoldMs = 350.0)
        val timing = ShowEngine.timing(frame, count = 1, groupAvailable = false, speed = 2.0)
        assertEquals(350.0, timing.realHoldMs, 1e-9)
        assertEquals(0.7, timing.stretch, 1e-9)
    }

    @Test
    fun aRoomWideFrameCostsOneGroupCommandOrOneCommandPerLight() {
        val frame = ShowFrame(all = command, holdMs = 900.0)
        assertEquals(1_000.0, ShowEngine.timing(frame, count = 5, groupAvailable = true, speed = 1.0).realHoldMs, 1e-9)
        assertEquals(1_500.0, ShowEngine.timing(frame, count = 12, groupAvailable = false, speed = 1.0).realHoldMs, 1e-9)
        // A single light is addressed directly even when its room has a group.
        assertEquals(900.0, ShowEngine.timing(frame, count = 1, groupAvailable = true, speed = 1.0).realHoldMs, 1e-9)
        assertEquals(900.0, ShowEngine.timing(frame, count = 4, groupAvailable = false, speed = 1.0).realHoldMs, 1e-9)
    }

    @Test
    fun withSeveralPlacesAFrameIsPacedByAllTheLightsThatAreDriven() {
        val frame = ShowFrame(dots = dots(3), holdMs = 110.0, minHoldMs = 90.0)
        fun hold(load: ShowLoad?) = ShowEngine.timing(frame, count = 5, groupAvailable = true, speed = 1.0, load = load).realHoldMs

        // Alone, the bridge reaches these three lights in three turns of 125 ms.
        assertEquals(375.0, hold(null), 1e-9)
        assertEquals(375.0, hold(ShowLoad(lights = 5, groups = 1)), 1e-9)
        // With as many lights again in another place each one is reached half as often.
        assertEquals(750.0, hold(ShowLoad(lights = 10, groups = 2)), 1e-9)
        assertEquals(1_125.0, hold(ShowLoad(lights = 15, groups = 3)), 1e-9)
        // And the fades are as much longer as the frame is.
        val twice = ShowEngine.timing(frame, count = 5, groupAvailable = true, speed = 1.0, load = ShowLoad(10, 2))
        assertEquals(750.0 / 110.0, twice.stretch, 1e-9)
    }

    @Test
    fun speedCannotPushAFrameBelowWhatAllThePlacesTogetherAllow() {
        val frame = ShowFrame(dots = dots(2), holdMs = 400.0)
        val timing = ShowEngine.timing(frame, count = 4, groupAvailable = true, speed = 2.0, load = ShowLoad(lights = 12, groups = 3))
        // Two lights, each a third as often: 2 x 375 ms, whatever the speed asks for.
        assertEquals(750.0, timing.realHoldMs, 1e-9)
    }

    @Test
    fun aRoomWideFrameWaitsItsTurnAmongThePlacesThatSendRoomCommands() {
        val frame = ShowFrame(all = command, holdMs = 900.0)
        fun hold(count: Int, group: Boolean, load: ShowLoad) =
            ShowEngine.timing(frame, count = count, groupAvailable = group, speed = 1.0, load = load).realHoldMs

        // One room command a second for the whole bridge, shared by three places.
        assertEquals(3_000.0, hold(count = 5, group = true, load = ShowLoad(lights = 15, groups = 3)), 1e-9)
        // A place without a room command sends to each light, and those take turns with every other light.
        assertEquals(4 * 250.0, hold(count = 4, group = false, load = ShowLoad(lights = 8, groups = 1)), 1e-9)
        // A load that knows of fewer lights than the show has is a show on its own.
        assertEquals(1_000.0, hold(count = 5, group = true, load = ShowLoad(lights = 0, groups = 0)), 1e-9)
        assertEquals(900.0, hold(count = 4, group = false, load = ShowLoad(lights = 2, groups = 0)), 1e-9)
    }

    @Test
    fun anEngineUsesTheLoadItWasToldAbout() {
        val show = ShowCatalog.all.first { !it.listens }
        fun totalHold(load: ShowLoad?): Double {
            val engine = ShowEngine(show, count = 4, groupAvailable = false, random = kotlin.random.Random(7))
            engine.load = load
            return (1..40).sumOf { engine.advance().also { _ -> engine.commit() } }
        }

        val alone = totalHold(null)
        val shared = totalHold(ShowLoad(lights = 40, groups = 0))

        assertTrue("ten times the lights did not slow the show ($alone ms, then $shared ms)", shared > alone)
    }

    @Test
    fun brightnessAndStretchAreAppliedBeforeAFrameGoesOut() {
        val sent = ArrayList<RenderedFrame>()
        val zen = ShowCatalog.byId("zen")!!
        val engine = ShowEngine(zen, count = 3, groupAvailable = true, output = { sent += it })
        engine.brightness = 0.5

        val hold = engine.advance()

        assertEquals(4_300.0, hold, 1e-9)
        val all = sent.single().all
        assertNotNull(all)
        assertEquals(zen.maxBrightness * 0.5, all!!.state.brightness, 1e-9)
        assertEquals(4_000.0, all.transitionMs, 1e-9)
        val visuals = engine.dots.value
        assertEquals(3, visuals.size)
        assertTrue(visuals.all { it.transitionMs == 4_000 && it.state.brightness == zen.maxBrightness * 0.5 })
    }

    @Test
    fun onlyTheAddressedDotChangesOnScreen() {
        val aurora = ShowCatalog.byId("aurora")!!
        val engine = ShowEngine(aurora, count = 4, groupAvailable = true)
        engine.advance()
        engine.commit()
        val before = engine.dots.value
        engine.advance()
        val after = engine.dots.value
        assertEquals(before.drop(1), after.drop(1))
        assertEquals(4 * 300, after[0].transitionMs)
    }

    @Test
    fun aChangedBrightnessReachesDotsTheTimelineWouldLeaveAlone() {
        val sent = ArrayList<RenderedFrame>()
        val show = CustomShow(
            id = "custom-test",
            name = "Test",
            steps = listOf(TimelineStep(2_000.0, 500.0, listOf(StepColor(0.09, 0.75, 0.9)))),
        )
        val engine = ShowEngine(show.toConfig(), count = 2, groupAvailable = false, output = { sent += it })

        engine.advance()
        engine.commit()
        assertEquals(0.9, sent[0].all!!.state.brightness, 1e-9)
        assertEquals(500.0, sent[0].all!!.transitionMs, 1e-9)
        assertTrue(engine.dots.value.all { it.state.brightness == sent[0].all!!.state.brightness })

        // The same colour again: nothing to send.
        engine.advance()
        engine.commit()
        assertNull(sent[1].all)
        assertTrue(sent[1].dots.isEmpty())

        engine.brightness = 0.5
        engine.advance()
        engine.commit()
        assertEquals(0.45, sent[2].all!!.state.brightness, 1e-9)
        assertTrue(engine.dots.value.all { it.state.brightness == sent[2].all!!.state.brightness })

        // The new level has been sent, so the next round is quiet again.
        engine.advance()
        engine.commit()
        assertNull(sent[3].all)
        assertTrue(sent[3].dots.isEmpty())
        assertEquals(4, sent.size)
    }

    @Test
    fun speedAndBrightnessStayWithinTheirLimits() {
        val engine = ShowEngine(ShowCatalog.all.first(), count = 2, groupAvailable = true)
        engine.speed = 10.0
        engine.brightness = 0.0
        assertEquals(2.0, engine.speed, 0.0)
        assertEquals(0.1, engine.brightness, 0.0)
        engine.speed = 0.0
        engine.brightness = 5.0
        assertEquals(0.25, engine.speed, 0.0)
        assertEquals(1.0, engine.brightness, 0.0)
    }

    @Test
    fun framesFollowEachOtherAfterTheirHoldAndPauseHoldsThemBack() = runTest {
        val sent = ArrayList<RenderedFrame>()
        val engine = ShowEngine(ShowCatalog.byId("zen")!!, count = 3, groupAvailable = true, output = { sent += it })

        engine.start(backgroundScope)
        runCurrent()
        assertEquals(1, sent.size)

        advanceTimeBy(4_299)
        runCurrent()
        assertEquals(1, sent.size)

        advanceTimeBy(2)
        runCurrent()
        assertEquals(2, sent.size)

        engine.pause()
        advanceTimeBy(20_000)
        runCurrent()
        assertEquals(2, sent.size)

        engine.resume()
        runCurrent()
        assertEquals(3, sent.size)

        engine.stop()
        advanceTimeBy(20_000)
        runCurrent()
        assertEquals(3, sent.size)
    }
}
