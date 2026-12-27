package com.lightofdot.app

import com.lightofdot.app.assistant.ShowAssistant
import com.lightofdot.app.assistant.UnknownShowException
import com.lightofdot.app.playback.NowPlaying
import com.lightofdot.app.playback.PlayOutcome
import com.lightofdot.app.playback.ShowPlayer
import com.lightofdot.app.shows.ShowCatalog
import com.lightofdot.app.shows.ShowConfig
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test

/** What assistants are told. Above all: never that a show is playing when it is not. */
class ShowAssistantTest {

    /** A player that does as it is told and remembers what was asked of it. */
    private class FakePlayer(var outcome: PlayOutcome = PlayOutcome.Started) : ShowPlayer {
        override val shows: List<ShowConfig> = ShowCatalog.all
        override var nowPlaying: NowPlaying? = null
        val brightness = HashMap<String, Double>()
        val played = ArrayList<String>()
        var stops = 0

        override fun brightnessOf(showId: String): Double = brightness[showId] ?: 1.0

        override fun changeBrightness(showId: String, brightness: Double) {
            this.brightness[showId] = brightness
        }

        override suspend fun play(showId: String): PlayOutcome {
            played += showId
            if (outcome == PlayOutcome.Started) nowPlaying = playing(showId)
            return outcome
        }

        override fun stop(): Boolean {
            stops += 1
            val wasPlaying = nowPlaying != null
            nowPlaying = null
            return wasPlaying
        }

        fun playing(showId: String, room: String? = "Living room", lights: Int = 4) = NowPlaying(
            showId = showId,
            showName = ShowCatalog.byId(showId)!!.name,
            roomName = room,
            lightCount = lights,
            paused = false,
            startedAtMs = 0,
        )
    }

    @Test
    fun everyShowIsListed() {
        assertEquals(ShowCatalog.all, ShowAssistant(FakePlayer()).shows())
    }

    @Test
    fun aShowIsFoundByItsIdOrFailingThatByItsName() {
        val assistant = ShowAssistant(FakePlayer())

        assertEquals("aurora", assistant.find("aurora").id)
        assertEquals("aurora", assistant.find(" Aurora ").id)
        assertEquals("running-dot", assistant.find("Running Dot").id)
        assertEquals("sound", assistant.find("live sound").id)
    }

    @Test
    fun aShowThatDoesNotExistIsRefusedWithAHint() {
        val refusal = assertThrows(UnknownShowException::class.java) { ShowAssistant(FakePlayer()).find("volcano") }

        assertTrue(refusal.message!!.contains("volcano"))
        assertTrue(refusal.message!!.contains("listShows"))
    }

    @Test
    fun aShowThatStartedIsReportedWithWhereItPlays() = runTest {
        val player = FakePlayer()

        val answer = ShowAssistant(player).play("aurora")

        assertEquals(listOf("aurora"), player.played)
        assertTrue(answer.started)
        assertFalse(answer.needsApp)
        assertEquals("Aurora is now playing in Living room on 4 lights.", answer.message)
    }

    @Test
    fun oneLightIsNotCalledLights() = runTest {
        val player = FakePlayer()
        val inOneLampRoom = object : ShowPlayer by player {
            override val nowPlaying: NowPlaying get() = player.playing("aurora", room = "Hall", lights = 1)
            override suspend fun play(showId: String): PlayOutcome = PlayOutcome.Started
        }

        val answer = ShowAssistant(inOneLampRoom).play("aurora")

        assertEquals("Aurora is now playing in Hall on 1 light.", answer.message)
    }

    @Test
    fun inDemoModeTheAnswerSaysThatNoLightsChanged() = runTest {
        val player = FakePlayer()
        val demo = object : ShowPlayer by player {
            override val nowPlaying: NowPlaying get() = player.playing("lava", room = null, lights = 6)
            override suspend fun play(showId: String): PlayOutcome = PlayOutcome.Started
        }

        val answer = ShowAssistant(demo).play("lava")

        assertTrue(answer.started)
        assertTrue(answer.message.contains("demo mode"))
        assertTrue(answer.message.contains("no lights changed"))
    }

    @Test
    fun aShowThatNeedsTheAppOnScreenIsNotReportedAsStarted() = runTest {
        val answer = ShowAssistant(FakePlayer(PlayOutcome.NeedsAppOnScreen)).play("aurora")

        assertFalse(answer.started)
        assertTrue(answer.needsApp)
        assertTrue(answer.message.startsWith("Aurora was not started."))
        assertTrue(answer.message.contains("openApp"))
    }

    @Test
    fun liveSoundSaysThatItNeedsTheAppBecauseOfTheMicrophone() = runTest {
        val offScreen = ShowAssistant(FakePlayer(PlayOutcome.NeedsAppOnScreen)).play("sound")
        assertFalse(offScreen.started)
        assertTrue(offScreen.needsApp)
        assertTrue(offScreen.message.contains("microphone"))

        val notAllowed = ShowAssistant(FakePlayer(PlayOutcome.NeedsMicrophone)).play("sound")
        assertFalse(notAllowed.started)
        assertTrue(notAllowed.needsApp)
        assertTrue(notAllowed.message.contains("not allowed to use the microphone"))
    }

    @Test
    fun withoutABridgeNothingStartsAndOpeningTheAppIsNotOfferedAsTheFix() = runTest {
        val answer = ShowAssistant(FakePlayer(PlayOutcome.NotSetUp)).play("aurora")

        assertFalse(answer.started)
        assertFalse(answer.needsApp)
        assertTrue(answer.message.contains("not connected to a Hue Bridge"))
    }

    @Test
    fun aFailureCarriesTheAppsOwnReason() = runTest {
        val reason = "There are no lights here that can play a show."
        val answer = ShowAssistant(FakePlayer(PlayOutcome.Failed(reason))).play("aurora")
        assertFalse(answer.started)
        assertEquals("Aurora was not started. $reason", answer.message)

        val unexplained = ShowAssistant(FakePlayer(PlayOutcome.Failed(null))).play("aurora")
        assertFalse(unexplained.started)
        assertEquals("Aurora was not started. The app could not start it.", unexplained.message)
    }

    @Test
    fun playingAShowThatDoesNotExistAsksThePlayerForNothing() {
        val player = FakePlayer()

        assertThrows(UnknownShowException::class.java) {
            runBlocking { ShowAssistant(player).play("volcano") }
        }
        assertTrue(player.played.isEmpty())
    }

    @Test
    fun stoppingSaysWhetherAnythingWasPlaying() {
        val player = FakePlayer()
        val assistant = ShowAssistant(player)

        val nothing = assistant.stop()
        assertFalse(nothing.stopped)
        assertEquals("No show was playing.", nothing.message)

        player.nowPlaying = player.playing("aurora")
        val stopped = assistant.stop()
        assertTrue(stopped.stopped)
        assertEquals("The show was stopped.", stopped.message)
        assertNull(player.nowPlaying)
    }

    @Test
    fun brightnessGoesToTheShowThatIsPlayingWhenNoneIsNamed() {
        val player = FakePlayer()
        player.nowPlaying = player.playing("aurora")

        val answer = ShowAssistant(player).setBrightness(percent = 40, showId = null)

        assertEquals("aurora", answer.show.id)
        assertEquals(40, answer.percent)
        assertTrue(answer.appliedNow)
        assertEquals(0.4, player.brightness.getValue("aurora"), 1e-9)
    }

    @Test
    fun brightnessOfANamedShowIsKeptForNextTime() {
        val player = FakePlayer()
        player.nowPlaying = player.playing("aurora")
        val assistant = ShowAssistant(player)

        val answer = assistant.setBrightness(percent = 100, showId = "lava")

        assertEquals("lava", answer.show.id)
        assertFalse(answer.appliedNow)
        assertEquals(1.0, player.brightness.getValue("lava"), 1e-9)
        assertEquals(100, assistant.brightnessPercent("lava"))
        // The show that is playing was left alone.
        assertFalse(player.brightness.containsKey("aurora"))
    }

    @Test
    fun brightnessOutsideTenToAHundredIsRefused() {
        val player = FakePlayer()
        player.nowPlaying = player.playing("aurora")
        val assistant = ShowAssistant(player)

        for (percent in listOf(-5, 0, 9, 101, 250)) {
            val refusal = assertThrows(IllegalArgumentException::class.java) { assistant.setBrightness(percent, null) }
            assertTrue(refusal.message!!.contains("from 10 to 100"))
        }
        assertTrue(player.brightness.isEmpty())

        assertEquals(10, assistant.setBrightness(10, null).percent)
        assertEquals(100, assistant.setBrightness(100, null).percent)
    }

    @Test
    fun brightnessWithNothingPlayingAndNoShowNamedIsRefused() {
        val player = FakePlayer()

        val refusal = assertThrows(IllegalArgumentException::class.java) {
            ShowAssistant(player).setBrightness(percent = 50, showId = "  ")
        }

        assertTrue(refusal.message!!.contains("No show is playing"))
        assertTrue(player.brightness.isEmpty())
    }

    @Test
    fun theBrightnessOfAShowIsGivenInPercent() {
        val player = FakePlayer()
        player.brightness["zen"] = 0.35

        assertEquals(35, ShowAssistant(player).brightnessPercent("zen"))
        assertEquals(100, ShowAssistant(player).brightnessPercent("aurora"))
    }
}
