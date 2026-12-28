package com.lightofdot.app

import com.lightofdot.app.hue.GroupKind
import com.lightofdot.app.hue.HueGroup
import com.lightofdot.app.playback.PlaceSession
import com.lightofdot.app.playback.PlayingPlaces
import com.lightofdot.app.playback.SoundRules
import com.lightofdot.app.shows.ShowCatalog
import com.lightofdot.app.shows.ShowConfig
import com.lightofdot.app.shows.ShowTuning
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import kotlin.math.abs

/** Which show's sound is heard, and how a sound fades (spec/show-sound.md). */
class SoundRulesTest {

    private fun place(id: String) = HueGroup(id, id, GroupKind.ROOM, listOf("$id-1", "$id-2"), id)

    private suspend fun PlayingPlaces.play(showId: String, where: String): PlaceSession =
        start(PlayingPlaces.Start(place(where), ShowCatalog.byId(showId)!!, ShowTuning(), lights = null, restore = false))!!

    private fun TestScope.places() = PlayingPlaces(backgroundScope)

    private fun withSound(vararg showIds: String): (PlaceSession) -> Boolean = { it.config.id in showIds }

    // region One sound at a time

    @Test
    fun theSoundIsThatOfTheShowStartedLastAmongThoseThatHaveOne() = runTest {
        val places = places()
        places.play("aurora", "kitchen")
        places.play("lava", "bedroom")
        places.play("zen", "hall")

        // Zen was started last but has no sound, so it is the lava lamp's.
        assertEquals("bedroom", SoundRules.owner(places.sessions, withSound("aurora", "lava"))?.place?.id)
        assertEquals("hall", SoundRules.owner(places.sessions, withSound("aurora", "lava", "zen"))?.place?.id)
        assertEquals("kitchen", SoundRules.owner(places.sessions, withSound("aurora"))?.place?.id)
    }

    @Test
    fun whenThatShowStopsTheSoundOfTheOneBeforeItComesBack() = runTest {
        val places = places()
        val first = places.play("aurora", "kitchen")
        places.play("lava", "bedroom")
        val both = withSound("aurora", "lava")
        assertEquals("bedroom", SoundRules.owner(places.sessions, both)?.place?.id)

        places.stop("bedroom", restore = false)

        val back = SoundRules.owner(places.sessions, both)
        assertEquals("kitchen", back?.place?.id)
        assertEquals(first.order, back?.order)
    }

    @Test
    fun aShowStartedAgainInItsPlaceIsANewPlayingOfItsSound() = runTest {
        val places = places()
        val before = places.play("aurora", "kitchen")
        val after = places.play("aurora", "kitchen")

        // The number tells the two apart, which is what makes the sound start from the beginning.
        assertTrue(after.order > before.order)
        assertEquals(after.order, SoundRules.owner(places.sessions, withSound("aurora"))?.order)
    }

    @Test
    fun theSameShowInTwoPlacesSoundsOnce() = runTest {
        val places = places()
        places.play("aurora", "kitchen")
        places.play("aurora", "bedroom")

        assertEquals("bedroom", SoundRules.owner(places.sessions, withSound("aurora"))?.place?.id)
    }

    @Test
    fun aShowThatListensNeverHasASound() = runTest {
        val places = places()
        val listening: ShowConfig = ShowCatalog.all.first { it.listens }
        places.play("aurora", "kitchen")
        places.play(listening.id, "bedroom")

        // Even if a sound were stored for it: it would hear itself.
        assertEquals("kitchen", SoundRules.owner(places.sessions, withSound("aurora", listening.id))?.place?.id)
        assertNull(SoundRules.owner(places.sessions, withSound(listening.id)))
    }

    @Test
    fun withNoSoundAnywhereThereIsNone() = runTest {
        val places = places()
        assertNull(SoundRules.owner(places.sessions, withSound("aurora")))

        places.play("aurora", "kitchen")
        assertNull(SoundRules.owner(places.sessions, withSound()))
    }

    // endregion

    // region Fading

    /** The loudness at each step of a fade, as a player that keeps up would set it. */
    private fun steps(from: Float, to: Float, full: Float): List<Float> {
        val total = SoundRules.fadeMs(from, to, full)
        return (0..total step SoundRules.FADE_STEP_MS).map { SoundRules.level(from, to, it, total) }
    }

    @Test
    fun aSoundFadesInOverHalfASecondAndEndsExactlyOnItsVolume() {
        assertEquals(500L, SoundRules.FADE_MS)
        assertEquals(500L, SoundRules.fadeMs(from = 0f, to = 0.8f, full = 0.8f))

        val steps = steps(from = 0f, to = 0.8f, full = 0.8f)
        assertEquals(0f, steps.first())
        assertEquals(0.8f, steps.last())
        assertEquals(0.4f, SoundRules.level(0f, 0.8f, elapsedMs = 250, totalMs = 500), 1e-6f)
        assertTrue(steps.zipWithNext().all { (earlier, later) -> later > earlier })
        // Even steps, so there is nothing to hear but the sound getting louder.
        val stride = steps.zipWithNext().map { (earlier, later) -> later - earlier }
        assertTrue(stride.all { abs(it - stride.first()) < 1e-4f })
    }

    @Test
    fun aSoundFadesOutOverHalfASecondAndEndsInSilence() {
        assertEquals(500L, SoundRules.fadeMs(from = 1f, to = 0f, full = 1f))

        val steps = steps(from = 1f, to = 0f, full = 1f)
        assertEquals(1f, steps.first())
        assertEquals(0f, steps.last())
        assertTrue(steps.zipWithNext().all { (earlier, later) -> later < earlier })
    }

    @Test
    fun aFadeTakesItsTimeByTheClockHoweverSeldomItIsAskedHowFarItIs() {
        // A busy device gets round to it three times in the half second, and is on the line each time.
        assertEquals(0.2f, SoundRules.level(0f, 1f, elapsedMs = 100, totalMs = 500), 1e-6f)
        assertEquals(0.76f, SoundRules.level(0f, 1f, elapsedMs = 380, totalMs = 500), 1e-6f)
        assertEquals(1f, SoundRules.level(0f, 1f, elapsedMs = 500, totalMs = 500))
        // Late is the same as on time: it ends on the volume it was going to, never beyond.
        assertEquals(1f, SoundRules.level(0f, 1f, elapsedMs = 9_000, totalMs = 500))
        assertEquals(0f, SoundRules.level(0.7f, 0f, elapsedMs = 501, totalMs = 500))
        // And a clock that jumped back does not take it past where it started.
        assertEquals(0.7f, SoundRules.level(0.7f, 0f, elapsedMs = -40, totalMs = 500))
    }

    @Test
    fun aFadeTurnedRoundPartOfTheWayTakesThatPartOfTheTime() {
        assertEquals(200L, SoundRules.fadeMs(from = 0.4f, to = 0f, full = 1f))
        assertEquals(250L, SoundRules.fadeMs(from = 0.5f, to = 1f, full = 1f))
        assertEquals(125L, SoundRules.fadeMs(from = 0.2f, to = 0.4f, full = 0.8f))
    }

    @Test
    fun whereThereIsNoWayToGoThereIsNoFade() {
        assertEquals(0L, SoundRules.fadeMs(from = 0f, to = 0f, full = 1f))
        assertEquals(0L, SoundRules.fadeMs(from = 0.6f, to = 0.6f, full = 0.6f))
        assertEquals(0.6f, SoundRules.level(0.6f, 0.6f, elapsedMs = 0, totalMs = 0))
    }

    @Test
    fun aFadeNeverTakesLongerThanHalfASecond() {
        // A sound whose volume was turned down while it played fades out from above its new volume.
        assertEquals(500L, SoundRules.fadeMs(from = 1f, to = 0f, full = 0.2f))
        // A sound set to silence has no way to go, and one that is nearly silent gets there at once.
        assertEquals(500L, SoundRules.fadeMs(from = 0.3f, to = 0f, full = 0f))
        assertEquals(1L, SoundRules.fadeMs(from = 0.001f, to = 0f, full = 1f))
    }

    // endregion
}
