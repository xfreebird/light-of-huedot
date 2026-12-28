package com.lightofdot.app

import com.lightofdot.app.core.IntroMotion
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/** The intro's moments, compared with the ones every app's tests read (spec/intro.md, section 4). */
class IntroMotionTest {

    private val vectors = JSONObject(RepoFiles.introVectors.readText())
    private val tolerance = 0.00001

    @Test
    fun theSceneIsTheOneInTheSpec() {
        val scene = vectors.getJSONObject("scene")
        assertEquals(scene.getDouble("sphereRadius"), IntroMotion.SPHERE_RADIUS, tolerance)
        assertEquals(scene.getDouble("ringAcross"), IntroMotion.RING_ACROSS, tolerance)
        assertEquals(scene.getDouble("ringAlong"), IntroMotion.RING_ALONG, tolerance)
        assertEquals(scene.getDouble("ringRollDegrees"), IntroMotion.RING_ROLL_DEGREES, tolerance)
        assertEquals(scene.getDouble("depth"), IntroMotion.DEPTH, tolerance)
        val orbs = scene.getJSONArray("orbs")
        assertEquals(orbs.length(), IntroMotion.ORBS.size)
        for (index in 0 until orbs.length()) {
            val expected = orbs.getJSONObject(index)
            val mine = IntroMotion.ORBS[index]
            assertEquals("the order they set off in", expected.getString("name"), mine.name)
            assertEquals(mine.name, expected.getDouble("restAngle"), mine.restAngle, tolerance)
            assertEquals(mine.name, expected.getDouble("radius"), mine.radius, tolerance)
        }
    }

    @Test
    fun everyMomentIsWhereTheSpecHasIt() {
        val motion = IntroMotion()
        assertEquals(vectors.getDouble("length"), motion.length, tolerance)
        assertEquals(vectors.getDouble("leave"), motion.leave, tolerance)
        val moments = vectors.getJSONArray("moments")
        assertTrue(moments.length() > 0)
        for (at in 0 until moments.length()) {
            val moment = moments.getJSONObject(at)
            val t = moment.getDouble("t")
            val what = "at $t s"
            assertEquals(what, moment.getDouble("sphereScale"), motion.sphereScale(t), tolerance)
            assertEquals(what, moment.getDouble("sphereOpacity"), motion.sphereOpacity(t), tolerance)
            assertEquals(what, moment.getDouble("glow"), motion.glow(t), tolerance)
            assertEquals(what, moment.getDouble("ringOpacity"), motion.ringOpacity(t), tolerance)
            assertEquals(what, moment.getDouble("nameOpacity"), motion.nameOpacity(t), tolerance)
            assertEquals(what, moment.getDouble("nameRise"), motion.nameRise(t), tolerance)
            val placed = motion.placed(t).associateBy { it.orb.name }
            val orbs = moment.getJSONArray("orbs")
            for (index in 0 until orbs.length()) {
                val expected = orbs.getJSONObject(index)
                val name = "${expected.getString("name")} $what"
                val found = checkNotNull(placed[expected.getString("name")]) { name }
                assertEquals(name, expected.getDouble("angle"), motion.orbAngle(index, t), tolerance)
                assertEquals(name, expected.getDouble("x"), found.x, tolerance)
                assertEquals(name, expected.getDouble("y"), found.y, tolerance)
                assertEquals(name, expected.getDouble("near"), found.near, tolerance)
                assertEquals(name, expected.getDouble("radius"), found.radius, tolerance)
                assertEquals(name, expected.getDouble("opacity"), found.opacity, tolerance)
            }
        }
    }

    @Test
    fun theFarthestIsDrawnFirst() {
        val motion = IntroMotion()
        var t = 0.0
        while (t <= 2.4) {
            val nearness = motion.placed(t).map { it.near }
            assertEquals("at $t s", nearness.sorted(), nearness)
            t += 0.05
        }
    }

    @Test
    fun withAnimationsOffNothingMovesAndTheSceneFadesIn() {
        val motion = IntroMotion(calm = true)
        assertEquals(vectors.getDouble("calmLength"), motion.length, tolerance)
        assertEquals(vectors.getDouble("calmLeave"), motion.leave, tolerance)
        val calm = vectors.getJSONArray("calm")
        for (at in 0 until calm.length()) {
            val moment = calm.getJSONObject(at)
            val t = moment.getDouble("t")
            val opacity = moment.getDouble("opacity")
            assertEquals(opacity, motion.sphereOpacity(t), tolerance)
            assertEquals(opacity, motion.ringOpacity(t), tolerance)
            assertEquals(opacity, motion.nameOpacity(t), tolerance)
            assertEquals(1.0, motion.sphereScale(t), tolerance)
            assertEquals(0.0, motion.nameRise(t), tolerance)
            for (index in IntroMotion.ORBS.indices) {
                assertEquals(IntroMotion.ORBS[index].restAngle, motion.orbAngle(index, t), tolerance)
                assertEquals(opacity, motion.orbOpacity(index, t), tolerance)
            }
        }
    }
}
