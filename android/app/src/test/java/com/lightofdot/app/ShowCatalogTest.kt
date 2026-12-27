package com.lightofdot.app

import com.lightofdot.app.core.Rgb
import com.lightofdot.app.core.VectorPath
import com.lightofdot.app.shows.PatternKind
import com.lightofdot.app.shows.ShowCatalog
import com.lightofdot.app.ui.IllustrationData
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class ShowCatalogTest {

    @Test
    fun thereAreExactlySeventeenShowsInTheAgreedOrder() {
        assertEquals(
            listOf(
                "aurora", "sunset", "ocean", "rainbow", "campfire", "thunder",
                "running-dot", "disco", "starlight", "fireworks", "lava", "zen",
                "yoga", "meditation", "rock", "gratitude", "sound",
            ),
            ShowCatalog.all.map { it.id },
        )
    }

    @Test
    fun idsAndNamesAreUnique() {
        assertEquals(17, ShowCatalog.all.map { it.id }.toSet().size)
        assertEquals(17, ShowCatalog.all.map { it.name }.toSet().size)
        assertTrue(ShowCatalog.all.none { it.isCustom })
    }

    @Test
    fun everyShowIsFullyDescribed() {
        for (show in ShowCatalog.all) {
            assertTrue(show.id, show.name.isNotBlank())
            assertTrue(show.id, show.tagline.isNotBlank())
            assertTrue(show.id, show.description.isNotBlank())
            assertTrue(show.id, show.palette.isNotEmpty())
            assertTrue(show.id, show.stepMs > 0)
            assertTrue(show.id, show.minBrightness in 0.0..1.0)
            assertTrue(show.id, show.maxBrightness in 0.0..1.0)
            assertTrue(show.id, show.minBrightness <= show.maxBrightness)
            assertTrue(show.id, show.baseBrightness in 0.0..1.0)
        }
    }

    @Test
    fun patternsAreAssignedAsAgreed() {
        val expected = mapOf(
            "aurora" to PatternKind.WAVE,
            "sunset" to PatternKind.WAVE,
            "ocean" to PatternKind.WAVE,
            "rainbow" to PatternKind.WAVE,
            "campfire" to PatternKind.FLICKER,
            "thunder" to PatternKind.LIGHTNING,
            "running-dot" to PatternKind.CHASE,
            "disco" to PatternKind.BEAT,
            "starlight" to PatternKind.SPARKLE,
            "fireworks" to PatternKind.SPARKLE,
            "lava" to PatternKind.LAVA,
            "zen" to PatternKind.BREATHE,
            "yoga" to PatternKind.WAVE,
            "meditation" to PatternKind.LAVA,
            "rock" to PatternKind.BEAT,
            "gratitude" to PatternKind.SPARKLE,
            "sound" to PatternKind.SOUND,
        )
        assertEquals(expected, ShowCatalog.all.associate { it.id to it.pattern })
        // Every pattern is used by a built-in show, except the one that plays the user's own shows.
        assertEquals(PatternKind.entries.toSet() - PatternKind.TIMELINE, ShowCatalog.all.map { it.pattern }.toSet())
    }

    @Test
    fun onlyLiveSoundListens() {
        assertEquals(listOf("sound"), ShowCatalog.all.filter { it.listens }.map { it.id })
    }

    @Test
    fun onlyTheFlashingShowsAreMarkedIntense() {
        assertEquals(
            setOf("thunder", "disco", "fireworks", "rock", "sound"),
            ShowCatalog.all.filter { it.intense }.map { it.id }.toSet(),
        )
    }

    @Test
    fun aFewNumbersThatBothAppsMustShare() {
        val aurora = ShowCatalog.byId("aurora")!!
        assertEquals(300.0, aurora.stepMs, 0.0)
        assertEquals(36_000.0, aurora.cycleMs, 0.0)
        assertEquals(0.6, aurora.spread, 0.0)
        assertEquals(14_000.0, aurora.swellMs, 0.0)
        assertEquals(Rgb.hex("#00E5A0"), aurora.palette.first())

        val thunder = ShowCatalog.byId("thunder")!!
        assertEquals(Rgb.hex("#23305E"), thunder.base)
        assertEquals(0.12, thunder.baseBrightness, 0.0)

        val fireworks = ShowCatalog.byId("fireworks")!!
        assertTrue(fireworks.burst)
        assertEquals(60.0, fireworks.attackMs, 0.0)
        assertEquals(900.0, fireworks.decayMs, 0.0)

        val zen = ShowCatalog.byId("zen")!!
        assertEquals(4_000.0, zen.stepMs, 0.0)
        assertEquals(0.15, zen.minBrightness, 0.0)
        assertEquals(0.8, zen.maxBrightness, 0.0)
    }

    @Test
    fun theFourNewerShowsHaveTheAgreedNumbers() {
        val yoga = ShowCatalog.byId("yoga")!!
        assertEquals("Yoga", yoga.name)
        assertEquals("Soft colours for the mat", yoga.tagline)
        assertEquals(
            listOf("#8BC6A2", "#FFC8A2", "#C3B1E1", "#7FD1C7", "#F7B5C4").map { Rgb.hex(it) },
            yoga.palette,
        )
        assertEquals(0.4, yoga.minBrightness, 0.0)
        assertEquals(0.75, yoga.maxBrightness, 0.0)
        assertEquals(500.0, yoga.stepMs, 0.0)
        assertEquals(60_000.0, yoga.cycleMs, 0.0)
        assertEquals(0.35, yoga.spread, 0.0)
        assertEquals(20_000.0, yoga.swellMs, 0.0)

        val meditation = ShowCatalog.byId("meditation")!!
        assertEquals("Meditation", meditation.name)
        assertEquals("Still, deep and dim", meditation.tagline)
        assertEquals(
            listOf("#3D2C8D", "#5B3FA8", "#7E57C2", "#2C3E91", "#9C6ADE").map { Rgb.hex(it) },
            meditation.palette,
        )
        assertEquals(0.12, meditation.minBrightness, 0.0)
        assertEquals(0.4, meditation.maxBrightness, 0.0)
        assertEquals(2_400.0, meditation.stepMs, 0.0)

        val rock = ShowCatalog.byId("rock")!!
        assertEquals("Rock", rock.name)
        assertEquals("Loud lights, hard beat", rock.tagline)
        assertEquals(listOf("#FF1A1A", "#FFFFFF", "#2962FF", "#FF8F00").map { Rgb.hex(it) }, rock.palette)
        assertEquals(0.35, rock.minBrightness, 0.0)
        assertEquals(1.0, rock.maxBrightness, 0.0)
        assertEquals(430.0, rock.stepMs, 0.0)
        assertTrue(rock.intense)

        val gratitude = ShowCatalog.byId("gratitude")!!
        assertEquals("Gratitude", gratitude.name)
        assertEquals("A warm, golden glow", gratitude.tagline)
        assertEquals(listOf("#FFD9A0", "#FF9E80", "#FF80AB", "#FFE082").map { Rgb.hex(it) }, gratitude.palette)
        assertEquals(Rgb.hex("#FFB45A"), gratitude.base)
        assertEquals(0.35, gratitude.baseBrightness, 0.0)
        assertEquals(0.6, gratitude.minBrightness, 0.0)
        assertEquals(0.9, gratitude.maxBrightness, 0.0)
        assertEquals(2_400.0, gratitude.stepMs, 0.0)
        assertEquals(1_200.0, gratitude.attackMs, 0.0)
        assertEquals(3_200.0, gratitude.decayMs, 0.0)
        assertFalse(gratitude.burst)
        assertFalse(gratitude.intense)
    }

    @Test
    fun everyBuiltInShowHasAnIllustrationThatCanBeDrawn() {
        for (show in ShowCatalog.all) {
            val shapes = IllustrationData.shapesFor(show.id)
            assertTrue("${show.id} has no illustration", shapes.isNotEmpty())
            for (shape in shapes) {
                assertTrue("${show.id}: ${shape.path}", VectorPath.parse(shape.path).size >= 2)
                assertTrue("${show.id}: a shape is neither filled nor stroked", shape.fill != null || shape.stroke != null)
            }
        }
    }

    @Test
    fun theUsersOwnShowsGetAnIllustrationToo() {
        val shapes = IllustrationData.shapesFor("custom-1234")
        assertTrue(shapes.isNotEmpty())
        assertTrue(shapes.all { VectorPath.parse(it.path).size >= 2 })
    }

    @Test
    fun showsAreFoundById() {
        assertNotNull(ShowCatalog.byId("running-dot"))
        assertNull(ShowCatalog.byId("nope"))
    }
}
