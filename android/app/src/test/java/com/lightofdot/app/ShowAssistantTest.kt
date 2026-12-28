package com.lightofdot.app

import com.lightofdot.app.assistant.AmbiguousPlaceException
import com.lightofdot.app.assistant.ShowAssistant
import com.lightofdot.app.assistant.UnknownPlaceException
import com.lightofdot.app.assistant.UnknownShowException
import com.lightofdot.app.hue.GroupKind
import com.lightofdot.app.playback.NowPlaying
import com.lightofdot.app.playback.PlaceFound
import com.lightofdot.app.playback.PlaceInfo
import com.lightofdot.app.playback.PlayOutcome
import com.lightofdot.app.playback.ShowPlayer
import com.lightofdot.app.playback.find
import com.lightofdot.app.playback.named
import com.lightofdot.app.shows.ShowCatalog
import com.lightofdot.app.shows.ShowConfig
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test

/** What assistants are told. Above all: never that a show is playing when it is not. */
class ShowAssistantTest {

    /**
     * A player that does as it is told and remembers what was asked of it. It has three places, the living
     * room being the one chosen in the app, and keeps to the rule that a place plays one show at most.
     */
    private class FakePlayer(var outcome: PlayOutcome = PlayOutcome.Started, val demo: Boolean = false) : ShowPlayer {
        override val shows: List<ShowConfig> = ShowCatalog.all
        override var places: List<PlaceInfo> = listOf(
            PlaceInfo("room-1", "Living room", GroupKind.ROOM, lightCount = 4, current = true),
            PlaceInfo("room-2", "Kitchen", GroupKind.ROOM, lightCount = 2, current = false),
            PlaceInfo("zone-1", "Reading corner", GroupKind.ZONE, lightCount = 1, current = false),
        )
        override val playing = ArrayList<NowPlaying>()
        val brightness = HashMap<String, Double>()
        val played = ArrayList<Pair<String, String?>>()

        override fun brightnessOf(showId: String): Double = brightness[showId] ?: 1.0

        override fun changeBrightness(showId: String, brightness: Double) {
            this.brightness[showId] = brightness
        }

        override suspend fun play(showId: String, place: String?): PlayOutcome {
            played += showId to place
            val target = if (place == null) {
                places.first { it.current }
            } else {
                when (val found = places.find(place)) {
                    is PlaceFound.One -> found.place
                    PlaceFound.OnSeveralBridges -> return PlayOutcome.PlaceOnSeveralBridges
                    PlaceFound.None -> return PlayOutcome.NoSuchPlace
                }
            }
            if (outcome == PlayOutcome.Started) start(showId, target.id)
            return outcome
        }

        override fun stop(place: String?): Int? {
            if (place == null) return playing.size.also { playing.clear() }
            // A place that is not listed can still be one a bridge carries a show on in: that one has its id.
            val id = places.named(place)?.id ?: playing.firstOrNull { it.onBridge && it.placeId == place }?.placeId ?: return null
            return if (playing.removeAll { it.placeId == id }) 1 else 0
        }

        /** A show the app handed over: the bridge of the place carries it on by itself. */
        fun carry(showId: String, placeId: String, placeName: String) {
            playing += NowPlaying(
                showId = showId,
                showName = ShowCatalog.byId(showId)!!.name,
                placeId = placeId,
                placeName = placeName,
                demo = false,
                lightCount = 3,
                paused = false,
                listens = false,
                startedAtMs = 0,
                onBridge = true,
            )
        }

        fun start(showId: String, placeId: String = "room-1") {
            val place = places.first { it.id == placeId }
            playing.removeAll { it.placeId == placeId }
            playing += NowPlaying(
                showId = showId,
                showName = ShowCatalog.byId(showId)!!.name,
                placeId = place.id,
                placeName = place.nameAlone,
                demo = demo,
                lightCount = place.lightCount,
                paused = false,
                listens = ShowCatalog.byId(showId)!!.listens,
                startedAtMs = 0,
            )
        }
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

        // No place was named, so none is passed on: the player uses the place chosen in the app.
        assertEquals(listOf<Pair<String, String?>>("aurora" to null), player.played)
        assertTrue(answer.started)
        assertFalse(answer.needsApp)
        assertEquals("Aurora is now playing in Living room on 4 lights.", answer.message)
    }

    @Test
    fun aShowStartsInThePlaceThatIsNamedByItsNameOrItsId() = runTest {
        val player = FakePlayer()
        val assistant = ShowAssistant(player)

        val byName = assistant.play("aurora", place = " kitchen ")
        assertEquals("Aurora is now playing in Kitchen on 2 lights.", byName.message)
        assertEquals("room-2", player.playing.single().placeId)

        val byId = assistant.play("lava", place = "zone-1")
        assertEquals(
            "Lava Lamp is now playing in Reading corner on 1 light. One other place is playing a show as well.",
            byId.message,
        )
        assertEquals(listOf("room-2", "zone-1"), player.playing.map { it.placeId })
    }

    @Test
    fun anEmptyPlaceMeansTheOneChosenInTheApp() = runTest {
        val player = FakePlayer()

        ShowAssistant(player).play("aurora", place = "  ")

        assertEquals(listOf<Pair<String, String?>>("aurora" to null), player.played)
        assertEquals("room-1", player.playing.single().placeId)
    }

    @Test
    fun aPlaceTheBridgeDoesNotHaveIsRefusedAndNothingPlaysAnywhereElse() {
        val player = FakePlayer()

        val refusal = assertThrows(UnknownPlaceException::class.java) {
            runBlocking { ShowAssistant(player).play("aurora", place = "Garage") }
        }

        assertTrue(refusal.message!!.contains("Garage"))
        assertTrue(refusal.message!!.contains("listPlaces"))
        assertTrue(player.playing.isEmpty())
    }

    @Test
    fun theAnswerSaysHowManyOtherPlacesArePlaying() = runTest {
        val player = FakePlayer()
        player.start("zen", "room-2")
        player.start("lava", "zone-1")

        val answer = ShowAssistant(player).play("aurora")

        assertEquals(
            "Aurora is now playing in Living room on 4 lights. 2 other places are playing shows as well.",
            answer.message,
        )
    }

    @Test
    fun oneLightIsNotCalledLights() = runTest {
        val answer = ShowAssistant(FakePlayer()).play("aurora", place = "Reading corner")

        assertEquals("Aurora is now playing in Reading corner on 1 light.", answer.message)
    }

    @Test
    fun inDemoModeTheAnswerSaysThatNoLightsChanged() = runTest {
        val answer = ShowAssistant(FakePlayer(demo = true)).play("lava")

        assertTrue(answer.started)
        assertTrue(answer.message.contains("demo mode"))
        assertTrue(answer.message.contains("no lights changed"))
    }

    @Test
    fun aShowThatNeedsTheAppKeepsThePlaceThatWasNamedForWhenItOpens() = runTest {
        val answer = ShowAssistant(FakePlayer(PlayOutcome.NeedsAppOnScreen)).play("aurora", place = "Kitchen")

        assertFalse(answer.started)
        assertTrue(answer.needsApp)
        assertEquals("Kitchen", answer.place)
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

        player.start("aurora")
        val stopped = assistant.stop()
        assertTrue(stopped.stopped)
        assertEquals("The show was stopped.", stopped.message)
        assertTrue(player.playing.isEmpty())
    }

    @Test
    fun stopWithoutAPlaceStopsEveryShow() {
        val player = FakePlayer()
        player.start("aurora", "room-1")
        player.start("lava", "room-2")
        player.start("zen", "zone-1")

        val stopped = ShowAssistant(player).stop()

        assertTrue(stopped.stopped)
        assertEquals("3 shows were stopped, in every place that was playing.", stopped.message)
        assertTrue(player.playing.isEmpty())
    }

    @Test
    fun stopWithAPlaceStopsOnlyTheShowThere() {
        val player = FakePlayer()
        player.start("aurora", "room-1")
        player.start("lava", "room-2")
        val assistant = ShowAssistant(player)

        val stopped = assistant.stop("kitchen")
        assertTrue(stopped.stopped)
        assertEquals("The show in Kitchen was stopped.", stopped.message)
        assertEquals(listOf("room-1"), player.playing.map { it.placeId })

        val again = assistant.stop("Kitchen")
        assertFalse(again.stopped)
        assertEquals("No show was playing in Kitchen.", again.message)
        assertEquals(listOf("room-1"), player.playing.map { it.placeId })
    }

    // region Several bridges

    /**
     * Two bridges, each with a kitchen, and a third that has none. The app tells of every place with its id,
     * its bridge and the name it has by itself.
     */
    private fun severalBridges(current: String): List<PlaceInfo> {
        fun place(bridge: String, bridgeName: String, id: String, name: String, lights: Int, shared: Boolean = false) = PlaceInfo(
            id = "$bridge/$id",
            name = name,
            kind = GroupKind.ROOM,
            lightCount = lights,
            current = "$bridge/$id" == current,
            bridgeId = bridge,
            bridgeName = bridgeName,
            nameAlone = if (shared) "$name ($bridgeName)" else name,
        )
        return listOf(
            place("hall", "Bridge in the hall", "r1", "Kitchen", 4, shared = true),
            place("hall", "Bridge in the hall", "r2", "Living room", 3),
            place("garden", "Garden house", "r1", "Kitchen", 2, shared = true),
            place("garden", "Garden house", "r7", "Shed", 1),
            place("attic", "Attic", "r3", "Store", 1),
        )
    }

    @Test
    fun aNameThatSeveralBridgesHaveMeansTheOneOnTheBridgeOfThePlaceChosenInTheApp() = runTest {
        val player = FakePlayer()
        player.places = severalBridges(current = "garden/r7")

        val answer = ShowAssistant(player).play("aurora", place = "Kitchen")

        assertEquals("garden/r1", player.playing.single().placeId)
        // The answer says which kitchen.
        assertEquals("Aurora is now playing in Kitchen (Garden house) on 2 lights.", answer.message)
    }

    @Test
    fun aNameThatSeveralBridgesHaveIsRefusedWhenItCannotBeToldWhichIsMeant() {
        val player = FakePlayer()
        player.places = severalBridges(current = "attic/r3")
        player.start("lava", "hall/r1")

        val refusal = assertThrows(AmbiguousPlaceException::class.java) {
            runBlocking { ShowAssistant(player).play("aurora", place = "Kitchen") }
        }

        assertTrue(refusal.message!!.contains("More than one Hue Bridge has a place called \"Kitchen\""))
        assertTrue(refusal.message!!.contains("listPlaces"))
        // Nothing started, in neither kitchen and nowhere else.
        assertEquals(listOf("lava"), player.playing.map { it.showId })

        assertThrows(AmbiguousPlaceException::class.java) { ShowAssistant(player).stop("kitchen") }
        assertEquals(1, player.playing.size)
    }

    @Test
    fun theIdOfAPlaceSaysWhichBridgeIsMeant() = runTest {
        val player = FakePlayer()
        player.places = severalBridges(current = "attic/r3")
        val assistant = ShowAssistant(player)

        val answer = assistant.play("aurora", place = "hall/r1")
        assertEquals("Aurora is now playing in Kitchen (Bridge in the hall) on 4 lights.", answer.message)
        assistant.play("lava", place = "garden/r1")
        assertEquals(listOf("hall/r1", "garden/r1"), player.playing.map { it.placeId })

        // So does the name written with its bridge, which is how the app's answers name it.
        val stopped = assistant.stop("Kitchen (Bridge in the hall)")
        assertEquals("The show in Kitchen (Bridge in the hall) was stopped.", stopped.message)
        assertEquals(listOf("garden/r1"), player.playing.map { it.placeId })

        val other = assistant.stop("garden/r1")
        assertEquals("The show in Kitchen (Garden house) was stopped.", other.message)
        assertTrue(player.playing.isEmpty())
    }

    @Test
    fun aNameOnlyOneBridgeHasNeedsNoBridge() = runTest {
        val player = FakePlayer()
        player.places = severalBridges(current = "attic/r3")

        val answer = ShowAssistant(player).play("aurora", place = "shed")

        assertEquals("Aurora is now playing in Shed on 1 light.", answer.message)
        assertThrows(UnknownPlaceException::class.java) { ShowAssistant(player).stop("Garage") }
    }

    // endregion

    @Test
    fun stoppingInAPlaceTheBridgeDoesNotHaveStopsNothing() {
        val player = FakePlayer()
        player.start("aurora", "room-1")

        assertThrows(UnknownPlaceException::class.java) { ShowAssistant(player).stop("Garage") }

        assertEquals(1, player.playing.size)
    }

    // region Shows a bridge carries on (spec/on-the-bridge.md)

    @Test
    fun aShowTheBridgeCarriesOnIsStoppedWhereItIsNamedAlsoWhenTheAppListsNoPlaces() {
        // The app has no screen open and does not ask the bridge what rooms it has.
        val player = FakePlayer().apply { places = emptyList() }
        player.carry("aurora", "bridge-1/room-7", "Study")
        player.carry("lava", "bridge-1/room-8", "Hall")
        val assistant = ShowAssistant(player)

        val byName = assistant.stop(" study ")
        assertTrue(byName.stopped)
        assertEquals("The show in Study was stopped.", byName.message)
        assertEquals(listOf("bridge-1/room-8"), player.playing.map { it.placeId })

        val byId = assistant.stop("bridge-1/room-8")
        assertTrue(byId.stopped)
        assertEquals("The show in Hall was stopped.", byId.message)
        assertTrue(player.playing.isEmpty())

        // Nothing is carried there any more, and the app knows no such place.
        assertThrows(UnknownPlaceException::class.java) { assistant.stop("Study") }
    }

    @Test
    fun stopWithoutAPlaceAlsoStopsWhatABridgeCarriesOn() {
        val player = FakePlayer()
        player.start("aurora", "room-1")
        player.carry("lava", "bridge-1/room-7", "Study")

        val answer = ShowAssistant(player).stop()

        assertTrue(answer.stopped)
        assertEquals("2 shows were stopped, in every place that was playing.", answer.message)
        assertTrue(player.playing.isEmpty())
    }

    @Test
    fun aPlaceTheAppListsIsFoundBeforeOneABridgeCarries() {
        val player = FakePlayer()
        player.carry("lava", "room-2", "Kitchen")

        // The kitchen is listed, so it is stopped as the listed place it is.
        val answer = ShowAssistant(player).stop("Kitchen")

        assertTrue(answer.stopped)
        assertTrue(player.playing.isEmpty())
    }

    @Test
    fun twoCarriedPlacesWithOneNameAreNotGuessedBetween() {
        val player = FakePlayer().apply { places = emptyList() }
        player.carry("aurora", "bridge-1/room-7", "Study")
        player.carry("lava", "bridge-2/room-3", "Study")
        val assistant = ShowAssistant(player)

        assertThrows(AmbiguousPlaceException::class.java) { assistant.stop("Study") }
        assertEquals(2, player.playing.size)

        // By its id it is clear which one is meant.
        assertTrue(assistant.stop("bridge-2/room-3").stopped)
        assertEquals(listOf("bridge-1/room-7"), player.playing.map { it.placeId })
    }

    // endregion

    @Test
    fun brightnessGoesToTheShowThatIsPlayingWhenNoneIsNamed() {
        val player = FakePlayer()
        player.start("aurora")

        val answer = ShowAssistant(player).setBrightness(percent = 40, showId = null)

        assertEquals("aurora", answer.show.id)
        assertEquals(40, answer.percent)
        assertTrue(answer.appliedNow)
        assertEquals(0.4, player.brightness.getValue("aurora"), 1e-9)
    }

    @Test
    fun withShowsInSeveralPlacesBrightnessGoesToTheOneInThePlaceChosenInTheApp() {
        val player = FakePlayer()
        player.start("aurora", "room-1")
        player.start("lava", "room-2")

        val answer = ShowAssistant(player).setBrightness(percent = 30, showId = null)

        assertEquals("aurora", answer.show.id)
        assertFalse(player.brightness.containsKey("lava"))
    }

    @Test
    fun withDifferentShowsElsewhereAndNoneNamedBrightnessAsksWhichOne() {
        val player = FakePlayer()
        player.start("zen", "room-2")
        player.start("lava", "zone-1")

        val refusal = assertThrows(IllegalArgumentException::class.java) {
            ShowAssistant(player).setBrightness(percent = 30, showId = null)
        }

        assertTrue(refusal.message!!.contains("showId"))
        assertTrue(refusal.message!!.contains("getPlayingShows"))
        assertTrue(player.brightness.isEmpty())
    }

    @Test
    fun theSameShowInTwoOtherPlacesIsStillOneShow() {
        val player = FakePlayer()
        player.start("zen", "room-2")
        player.start("zen", "zone-1")

        assertEquals("zen", ShowAssistant(player).setBrightness(percent = 30, showId = null).show.id)
    }

    @Test
    fun brightnessOfANamedShowIsKeptForNextTime() {
        val player = FakePlayer()
        player.start("aurora")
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
        player.start("aurora")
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
