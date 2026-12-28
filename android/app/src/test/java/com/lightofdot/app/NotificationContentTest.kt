package com.lightofdot.app

import com.lightofdot.app.playback.NotificationContent
import com.lightofdot.app.playback.NowPlaying
import com.lightofdot.app.playback.PlayingStatus
import com.lightofdot.app.playback.SoundStatus
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** What the notification is told about the playing places (spec/rooms.md, section 4). */
class NotificationContentTest {

    private fun playing(
        show: String,
        place: String,
        lights: Int = 4,
        paused: Boolean = false,
        listens: Boolean = false,
        demo: Boolean = false,
        startedAtMs: Long = 1_000,
        onBridge: Boolean = false,
    ) = NowPlaying(
        showId = show.lowercase(),
        showName = show,
        placeId = place.lowercase(),
        placeName = place,
        demo = demo,
        lightCount = lights,
        paused = paused,
        listens = listens,
        startedAtMs = startedAtMs,
        onBridge = onBridge,
    )

    private fun content(vararg places: NowPlaying, sound: SoundStatus? = null) =
        NotificationContent.of(PlayingStatus(places.toList(), sound))

    @Test
    fun onePlaceIsToldAsBefore() {
        val one = content(playing("Aurora", "Kitchen", lights = 4, startedAtMs = 7_000))

        assertEquals("Aurora", one.title)
        assertEquals("Playing in Kitchen · 4 lights", one.text)
        assertTrue(one.lines.isEmpty())
        assertEquals("Aurora", one.chip)
        assertEquals("Stop", one.stopLabel)
        assertEquals("aurora", one.showId)
        assertEquals(7_000L, one.countingFromMs)
        assertFalse(one.media)
    }

    @Test
    fun oneLightIsNotCalledLightsAndDemoModeCountsDots() {
        assertEquals("Playing in Hall · 1 light", content(playing("Aurora", "Hall", lights = 1)).text)
        assertEquals(
            "Playing in Demo room · 6 dots",
            content(playing("Aurora", "Demo room", lights = 6, demo = true)).text,
        )
    }

    @Test
    fun aShowThatWaitsSaysSoAndItsClockStops() {
        val waiting = content(playing("Aurora", "Kitchen", paused = true))
        assertEquals("Paused · Kitchen", waiting.text)
        assertEquals("Paused", waiting.chip)
        assertNull(waiting.countingFromMs)

        val listening = content(playing("Live Sound", "Kitchen", paused = true, listens = true))
        assertEquals("Paused. It listens only while the app is on screen.", listening.text)
    }

    @Test
    fun withSeveralPlacesItNamesTheOneStartedLastAndTheNumberOfTheOthers() {
        val several = content(
            playing("Aurora", "Kitchen", startedAtMs = 1_000),
            playing("Lava Lamp", "Bedroom", startedAtMs = 2_000),
            playing("Zen Breath", "Hall", startedAtMs = 3_000),
        )

        assertEquals("Zen Breath", several.title)
        assertEquals("Hall +2", several.text)
        assertEquals("Zen Breath", several.chip)
        assertEquals("zen breath", several.showId)
        assertEquals(3_000L, several.countingFromMs)
        // Every place with its show, in the order they were started.
        assertEquals(listOf("Aurora · Kitchen", "Lava Lamp · Bedroom", "Zen Breath · Hall"), several.lines)
        // One button, so it stops them all and says so.
        assertEquals("Stop all", several.stopLabel)
    }

    @Test
    fun amongSeveralAPlaceThatWaitsIsMarked() {
        val several = content(
            playing("Aurora", "Kitchen"),
            playing("Live Sound", "Bedroom", paused = true, listens = true),
        )

        assertEquals("Bedroom · Paused +1", several.text)
        assertEquals(listOf("Aurora · Kitchen", "Live Sound · Bedroom · Paused"), several.lines)
        assertEquals("Paused", several.chip)
        assertNull(several.countingFromMs)
    }

    @Test
    fun aShowTheBridgeCarriesOnSaysSoAndItsClockKeepsCounting() {
        // The app stopped sending and the bridge carries the show on (spec/on-the-bridge.md): it is playing.
        val carried = content(playing("Aurora", "Kitchen", onBridge = true, startedAtMs = 7_000))

        assertEquals("Aurora", carried.title)
        assertEquals("On the bridge · Kitchen", carried.text)
        assertEquals("Aurora", carried.chip)
        assertEquals("Stop", carried.stopLabel)
        assertEquals(7_000L, carried.countingFromMs)
        assertEquals("The Hue Bridge is carrying this show on.", carried.note)
        // A show the app plays has no such line.
        assertNull(content(playing("Aurora", "Kitchen")).note)
    }

    @Test
    fun amongSeveralAPlaceTheBridgeCarriesIsMarked() {
        val several = content(
            playing("Aurora", "Kitchen", onBridge = true, startedAtMs = 1_000),
            playing("Lava Lamp", "Bedroom", startedAtMs = 2_000),
        )
        assertEquals("Bedroom +1", several.text)
        assertEquals(listOf("Aurora · Kitchen · On the bridge", "Lava Lamp · Bedroom"), several.lines)
        assertEquals("Stop all", several.stopLabel)
        assertNull(several.note)

        val latest = content(
            playing("Lava Lamp", "Bedroom", startedAtMs = 1_000),
            playing("Aurora", "Kitchen", onBridge = true, startedAtMs = 2_000),
        )
        assertEquals("Kitchen · On the bridge +1", latest.text)
        assertEquals("Aurora", latest.chip)
        assertEquals(2_000L, latest.countingFromMs)
    }

    @Test
    fun whileASoundIsHeardItIsAMediaNotificationForThatShow() {
        val heard = content(
            playing("Aurora", "Kitchen", startedAtMs = 1_000),
            playing("Lava Lamp", "Bedroom", startedAtMs = 2_000),
            sound = SoundStatus(placeId = "kitchen", sounding = true),
        )

        assertTrue(heard.media)
        assertTrue(heard.sounding)
        // Its buttons pause and carry on the show the sound belongs to, so that is the one it names.
        assertEquals("Aurora", heard.title)
        assertEquals("Kitchen +1", heard.text)
        assertEquals("aurora", heard.showId)
        assertEquals("Stop all", heard.stopLabel)
    }

    @Test
    fun aSoundThatWaitsOffersToCarryOn() {
        val waiting = content(
            playing("Aurora", "Kitchen", paused = true),
            sound = SoundStatus(placeId = "kitchen", sounding = false),
        )

        assertTrue(waiting.media)
        assertFalse(waiting.sounding)
        assertEquals("Paused · Kitchen", waiting.text)
        assertEquals("Stop", waiting.stopLabel)
    }

    @Test
    fun whatABridgeCarriesNeedsNothingFromTheApp() {
        // Nothing is being sent, so the device need not be kept awake for it.
        assertTrue(PlayingStatus(listOf(playing("Aurora", "Kitchen", onBridge = true))).allPaused)
        assertFalse(
            PlayingStatus(listOf(playing("Aurora", "Kitchen", onBridge = true), playing("Lava Lamp", "Bedroom"))).allPaused,
        )
    }

    @Test
    fun theStatusKnowsWhenEveryPlaceWaits() {
        assertTrue(PlayingStatus(listOf(playing("Aurora", "Kitchen", paused = true))).allPaused)
        assertFalse(
            PlayingStatus(listOf(playing("Aurora", "Kitchen", paused = true), playing("Lava Lamp", "Bedroom"))).allPaused,
        )
    }
}
