package com.lightofdot.app

import com.lightofdot.app.shows.BridgeColour
import com.lightofdot.app.shows.BridgeShow
import com.lightofdot.app.shows.CustomShow
import com.lightofdot.app.shows.ShowCatalog
import com.lightofdot.app.shows.ShowTuning
import com.lightofdot.app.shows.StepColor
import com.lightofdot.app.shows.TimelineStep
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/**
 * What a bridge is given for a show, so that it can carry the show on by itself (spec/on-the-bridge.md,
 * section 3): the cases of `spec/on-the-bridge-vectors.json`, which every app runs, and the values of
 * `spec/bridge-shows.json`, which every app's catalogue carries.
 */
class BridgeShowTest {

    private val vectors = JSONObject(File(RepoFiles.root, "spec/on-the-bridge-vectors.json").readText())
    private val builtIn = JSONObject(File(RepoFiles.root, "spec/bridge-shows.json").readText()).getJSONObject("shows")

    private fun steps(case: JSONObject): List<TimelineStep> {
        val items = case.getJSONArray("steps")
        return List(items.length()) { i ->
            val step = items.getJSONObject(i)
            val colours = step.getJSONArray("colors")
            TimelineStep(
                durationMs = step.getDouble("durationMs"),
                fadeMs = step.getDouble("fadeMs"),
                colors = List(colours.length()) { c ->
                    val colour = colours.getJSONObject(c)
                    StepColor(colour.getDouble("h"), colour.getDouble("s"), colour.getDouble("b"))
                },
            )
        }
    }

    private fun assertColours(name: String, expected: JSONArray, actual: List<BridgeColour>) {
        assertEquals("$name: how many colours", expected.length(), actual.size)
        for (i in 0 until expected.length()) {
            val colour = expected.getJSONArray(i)
            assertEquals("$name: hue of colour $i", colour.getDouble(0), actual[i].hue, TOLERANCE)
            assertEquals("$name: saturation of colour $i", colour.getDouble(1), actual[i].saturation, TOLERANCE)
            assertEquals("$name: brightness of colour $i", colour.getDouble(2), actual[i].brightness, TOLERANCE)
        }
    }

    @Test
    fun theColoursAndThePaceOfAShowsStepsAreWhatEveryAppWorksOut() {
        val cases = vectors.getJSONArray("shows")
        assertTrue("The file has cases", cases.length() >= 10)
        for (i in 0 until cases.length()) {
            val case = cases.getJSONObject(i)
            val name = case.getString("name")
            val steps = steps(case)
            val expect = case.getJSONObject("expect")

            assertColours(name, expect.getJSONArray("colours"), BridgeShow.coloursOf(steps))
            val speed = if (case.has("speedSetting")) {
                BridgeShow.speedOf(steps, case.getDouble("speedSetting"))
            } else {
                BridgeShow.speedOf(steps)
            }
            assertEquals("$name: speed", expect.getDouble("speed"), speed, TOLERANCE)
        }
    }

    @Test
    fun everyPaceIsASpeedAtWhichTheLightsVisiblyMove() {
        val paces = vectors.getJSONArray("paces")
        assertTrue("The file has paces", paces.length() >= 9)
        for (i in 0 until paces.length()) {
            val case = paces.getJSONObject(i)
            val speed = BridgeShow(emptyList(), case.getDouble("pace")).sceneSpeed
            assertEquals(case.getString("name"), case.getJSONObject("expect").getDouble("speed"), speed, TOLERANCE)
        }
        for (show in ShowCatalog.all) {
            val bridge = show.bridge ?: continue
            assertTrue(show.id, bridge.sceneSpeed in 0.65..1.0)
        }
    }

    @Test
    fun theCatalogueCarriesTheColoursAndSpeedsOfTheSharedFile() {
        val carried = ShowCatalog.all.filter { it.bridge != null }
        // Every show of the file is in the catalogue, and the catalogue has no values of its own.
        assertEquals(builtIn.keys().asSequence().toSet(), carried.map { it.id }.toSet())
        for (show in carried) {
            val expected = builtIn.getJSONObject(show.id)
            val bridge = show.bridge!!
            assertEquals("${show.id}: speed", expected.getDouble("speed"), bridge.speed, 0.0)
            val colours = expected.getJSONArray("colours")
            assertEquals("${show.id}: how many colours", colours.length(), bridge.colours.size)
            for (i in 0 until colours.length()) {
                val colour = colours.getJSONArray(i)
                assertEquals(
                    "${show.id}: colour $i",
                    BridgeColour(colour.getDouble(0), colour.getDouble(1), colour.getDouble(2)),
                    bridge.colours[i],
                )
            }
        }
    }

    @Test
    fun everyBuiltInShowButLiveSoundCanGoOnWithoutTheApp() {
        val without = ShowCatalog.all.filter { it.bridge == null }
        assertEquals(listOf("sound"), without.map { it.id })
        assertTrue(without.single().listens)
        for (show in ShowCatalog.all) {
            val bridge = show.bridge ?: continue
            assertTrue("${show.id}: one to nine colours", bridge.colours.size in 1..BridgeShow.MOST_COLOURS)
            assertTrue("${show.id}: speed", bridge.speed in BridgeShow.MIN_SPEED..BridgeShow.MAX_SPEED)
            for (colour in bridge.colours) {
                assertTrue("${show.id}: hue", colour.hue in 0.0..360.0)
                assertTrue("${show.id}: saturation", colour.saturation in 0.0..1.0)
                assertTrue("${show.id}: brightness", colour.brightness in 0.0..1.0)
            }
        }
    }

    @Test
    fun aShowMadeInTheEditorIsGivenTheColoursOfItsSteps() {
        val steps = listOf(
            TimelineStep(4_000.0, 800.0, listOf(StepColor(0.6, 0.8, 0.7))),
            TimelineStep(4_000.0, 800.0, listOf(StepColor(0.1, 0.9, 0.9), StepColor(0.6, 0.8, 0.7))),
        )
        val bridge = CustomShow("custom-two", "Two", steps).toConfig().bridge
        assertNotNull(bridge)
        assertEquals(listOf(BridgeColour(216.0, 0.8, 0.7), BridgeColour(36.0, 0.9, 0.9)), bridge!!.colours)
        assertEquals(0.6, bridge.speed, TOLERANCE)
        assertNull(ShowCatalog.byId("sound")!!.bridge)
    }

    @Test
    fun theShowsOwnSpeedAndBrightnessCount() {
        val show = BridgeShow(listOf(BridgeColour(216.0, 0.8, 0.8), BridgeColour(36.0, 0.9, 0.4)), speed = 0.6)

        val tuned = show.tunedBy(ShowTuning(speed = 1.5, brightness = 0.5))
        assertEquals(0.9, tuned.speed, TOLERANCE)
        assertEquals(listOf(0.4, 0.2), tuned.colours.map { it.brightness })
        // Hue and saturation are the show's; only the brightness is the person's to set.
        assertEquals(show.colours.map { it.hue to it.saturation }, tuned.colours.map { it.hue to it.saturation })
        assertEquals(0.3, tuned.meanBrightness, TOLERANCE)

        // The pace stays between 0.05 and 1 whatever the setting.
        assertEquals(1.0, show.tunedBy(ShowTuning(speed = 2.0, brightness = 1.0)).speed, 0.0)
        assertEquals(0.05, BridgeShow(show.colours, 0.05).tunedBy(ShowTuning(speed = 0.25, brightness = 1.0)).speed, 0.0)
        assertEquals(show, show.tunedBy(ShowTuning()))
    }

    private companion object {
        /** The numbers of the shared cases are compared this closely, as the contract says. */
        const val TOLERANCE = 0.001
    }
}
