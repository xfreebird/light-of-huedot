package com.lightofdot.app

import com.lightofdot.app.core.Motion
import com.lightofdot.app.core.MotionPose
import com.lightofdot.app.core.framesPerSecondFor
import com.lightofdot.app.shows.ShowCatalog
import com.lightofdot.app.ui.IllustrationData
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class MotionTest {

    private fun assertPose(
        pose: MotionPose, dx: Float = 0f, dy: Float = 0f, degrees: Float = 0f, scale: Float = 1f, opacity: Float = 1f,
    ) {
        assertEquals("dx", dx, pose.dx, 1e-4f)
        assertEquals("dy", dy, pose.dy, 1e-4f)
        assertEquals("degrees", degrees, pose.degrees, 1e-4f)
        assertEquals("scale", scale, pose.scale, 1e-4f)
        assertEquals("opacity", opacity, pose.opacity, 1e-4f)
    }

    @Test
    fun aSwayStartsInTheMiddle() {
        val motion = Motion.sway(4f, dx = 6f, dy = -2f, turn = 10f, grow = 0.2f, fade = 0.5f)
        assertPose(motion.poseAt(0.0), opacity = 0.75f)
    }

    @Test
    fun aSwayReachesBothEnds() {
        val motion = Motion.sway(4f, dx = 6f, dy = -2f, turn = 10f, grow = 0.2f, fade = 0.5f)
        assertPose(motion.poseAt(1.0), dx = 6f, dy = -2f, degrees = 10f, scale = 1.2f, opacity = 1f)
        assertPose(motion.poseAt(3.0), dx = -6f, dy = 2f, degrees = -10f, scale = 0.8f, opacity = 0.5f)
    }

    @Test
    fun aSwayRepeats() {
        val motion = Motion.sway(3.6f, phase = 0.2f, dx = 5f, turn = 24f, fade = 0.4f)
        for (time in listOf(0.0, 0.7, 2.9)) {
            val now = motion.poseAt(time)
            val later = motion.poseAt(time + motion.period.toDouble() * 5)
            assertPose(later, now.dx, now.dy, now.degrees, now.scale, now.opacity)
        }
    }

    @Test
    fun thePhaseMovesTheStart() {
        assertPose(Motion.sway(4f, phase = 0.25f, dx = 6f).poseAt(0.0), dx = 6f)
    }

    @Test
    fun aLoopGoesFromOneEndToTheOther() {
        val motion = Motion.loop(10f, dx = 40f, turn = 360f, grow = 0.5f)
        assertPose(motion.poseAt(0.0), dx = -20f, degrees = -180f, scale = 0.75f)
        assertPose(motion.poseAt(5.0), dx = 0f, degrees = 0f, scale = 1f)
        assertPose(motion.poseAt(7.5), dx = 10f, degrees = 90f, scale = 1.125f)
    }

    @Test
    fun aFadingLoopIsGoneWhereItJumpsBack() {
        val motion = Motion.loop(2f, dy = -30f, fade = 1f)
        assertEquals(0f, motion.poseAt(0.0).opacity, 1e-4f)
        assertEquals(0f, motion.poseAt(2.0 - 1e-6).opacity, 1e-4f)
        assertEquals("fully there half way", 1f, motion.poseAt(1.0).opacity, 1e-4f)
    }

    @Test
    fun aMovementWithNoLengthDoesNotDivideByZero() {
        val pose = Motion.sway(0f, dx = 3f).poseAt(1.0)
        assertTrue(pose.dx.isFinite())
        assertTrue(pose.opacity.isFinite())
    }

    @Test
    fun onlyQuickMovementGetsThirtyPicturesASecond() {
        assertEquals(20, framesPerSecondFor(emptyList()))
        assertEquals(20, framesPerSecondFor(listOf(Motion.sway(4f, dx = 3f), Motion.loop(18f, turn = 360f))))
        assertEquals(20, framesPerSecondFor(listOf(Motion.sway(2f, dx = 3f))))
        assertEquals(30, framesPerSecondFor(listOf(Motion.sway(4f, dx = 3f), Motion.sway(0.7f, turn = 6f))))
    }

    @Test
    fun everyDrawingMoves() {
        for (show in ShowCatalog.all) {
            val shapes = IllustrationData.shapesFor(show.id)
            assertTrue("${show.id} stands still", shapes.any { it.motion != null })
        }
    }

    @Test
    fun noMovementMakesAnOutlineVanishOrFlipAtAnyMoment() {
        val motions = ShowCatalog.all.flatMap { IllustrationData.shapesFor(it.id) }.mapNotNull { it.motion }
        for (motion in motions) {
            assertTrue("nothing may flicker faster than three times a second", motion.period > 0.3f)
            for (step in 0 until 40) {
                val pose = motion.poseAt(step * motion.period.toDouble() / 40)
                assertTrue(pose.scale > 0f)
                assertTrue(pose.opacity >= -1e-4f && pose.opacity <= 1f + 1e-4f)
            }
        }
    }
}
