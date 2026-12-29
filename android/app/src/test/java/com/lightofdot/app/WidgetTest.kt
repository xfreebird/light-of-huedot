package com.lightofdot.app

import com.lightofdot.app.playback.NowPlaying
import com.lightofdot.app.shows.ShowCatalog
import com.lightofdot.app.shows.ShowConfig
import com.lightofdot.app.widget.WidgetChoice
import com.lightofdot.app.widget.WidgetContent
import com.lightofdot.app.widget.WidgetFacts
import com.lightofdot.app.widget.WidgetKind
import com.lightofdot.app.widget.WidgetLayout
import com.lightofdot.app.widget.WidgetPlace
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** What the widgets on the home screen say and do (spec/widgets.md), without a home screen. */
class WidgetTest {

    private val own = ShowCatalog.byId("lava")!!.copy(id = "custom-1", name = "Mine")
    private val shows: List<ShowConfig> = ShowCatalog.all + own

    private fun playing(showId: String, place: String, startedAtMs: Long = 0L, paused: Boolean = false, onBridge: Boolean = false) =
        NowPlaying(
            showId = showId, showName = shows.first { it.id == showId }.name, placeId = place, placeName = "The $place",
            demo = false, lightCount = 2, paused = paused, listens = false, startedAtMs = startedAtMs, onBridge = onBridge,
        )

    private fun facts(vararg playing: NowPlaying, ready: Boolean = true, current: String? = "kitchen") = WidgetFacts(
        ready = ready, shows = shows, currentPlace = current, playing = playing.toList(),
        places = listOf(WidgetPlace("kitchen", "The kitchen"), WidgetPlace("study", "The study")),
    )

    private fun small(facts: WidgetFacts, choice: WidgetChoice = WidgetChoice()) = WidgetContent.of(WidgetKind.SHOW, choice, facts)
    private fun wide(facts: WidgetFacts, choice: WidgetChoice = WidgetChoice()) = WidgetContent.of(WidgetKind.SHOWS, choice, facts)

    @Test
    fun untilThePersonChoosesTheWidgetsHaveTheirOwnShowsAndThePlaceOfTheApp() {
        assertEquals(listOf("campfire"), small(facts()).tiles.map { it.show.id })
        assertEquals(listOf("campfire", "sunset", "ocean", "aurora"), wide(facts()).tiles.map { it.show.id })
        assertNull(small(facts()).tiles.single().placeKey)
    }

    @Test
    fun aDeletedShowLeavesTheDefaultOfItsOwnTile() {
        val choice = WidgetChoice(listOf("disco", "custom-gone", "custom-1", "custom-gone-too"))
        assertEquals(listOf("disco", "sunset", "custom-1", "aurora"), wide(facts(), choice).tiles.map { it.show.id })
        assertEquals("campfire", small(facts(), WidgetChoice(listOf("custom-gone"))).tiles.single().show.id)
    }

    @Test
    fun liveSoundIsNotOfferedAndNotShown() {
        assertTrue(WidgetContent.offered(shows).none { it.listens })
        assertEquals(shows.size - 1, WidgetContent.offered(shows).size)
        assertEquals("campfire", small(facts(), WidgetChoice(listOf("sound"))).tiles.single().show.id)
    }

    @Test
    fun theButtonIsStopOnlyWhereTheShowPlaysInTheWidgetsPlace() {
        val inTheStudy = facts(playing("campfire", "study"))
        // The app's place is the kitchen, where nothing plays.
        assertNull(small(inTheStudy).tiles.single().playing)
        assertEquals("The study", small(inTheStudy, WidgetChoice(placeKey = "study")).tiles.single().playing?.where)
        // The place chosen in the app is asked for when the widget is drawn, not when it was set up.
        assertEquals("study", small(inTheStudy.copy(currentPlace = "study")).tiles.single().playing?.placeId)
        // Another show there is not this widget's.
        assertNull(small(facts(playing("ocean", "kitchen"))).tiles.single().playing)
    }

    @Test
    fun aPlaceThatIsGoneStaysTheWidgetsPlace() {
        val tile = small(facts(playing("campfire", "kitchen")), WidgetChoice(placeKey = "attic")).tiles.single()
        assertEquals("attic", tile.placeKey)
        assertNull(tile.playing)
    }

    @Test
    fun aShowThatWaitsOrThatABridgeCarriesSaysSo() {
        assertEquals("The kitchen · Paused", small(facts(playing("campfire", "kitchen", paused = true))).tiles.single().playing?.where)
        val carried = facts(playing("campfire", "kitchen", onBridge = true))
        assertEquals("The kitchen · On the bridge", small(carried).tiles.single().playing?.where)
        assertEquals("Campfire · The kitchen · On the bridge", wide(carried).headline)
    }

    @Test
    fun theLineSaysWhatPlaysAndTheButtonBesideItStopsEverything() {
        assertEquals("No show is playing.", wide(facts()).headline)
        assertNull(wide(facts()).stopLabel)

        val one = wide(facts(playing("disco", "study")))
        assertEquals("Disco Pulse · The study", one.headline)
        assertEquals("Stop", one.stopLabel)

        val two = wide(facts(playing("disco", "study", 1), playing("campfire", "kitchen", 2)))
        assertTrue(two.headline, two.headline.startsWith("Campfire · The kitchen"))
        assertTrue(two.headline, two.headline.contains("1"))
        assertEquals("Stop all", two.stopLabel)
        // A widget with one show has no such line; its own button is there.
        assertEquals("The kitchen", small(facts(playing("campfire", "kitchen"))).tiles.single().playing?.where)
    }

    @Test
    fun withoutABridgeAndWithoutDemoModeTheWidgetAsksToOpenTheApp() {
        assertTrue(small(facts(ready = false)).connectFirst)
        assertFalse(small(facts()).connectFirst)
    }

    @Test
    fun theLayoutFollowsTheRoomThereIs() {
        // Two cells by two on a phone, one cell high, and the wide one.
        assertEquals(WidgetLayout(inARow = false, tiles = 2, names = true), WidgetLayout.of(160, 180))
        assertTrue(WidgetLayout.of(160, 80).inARow)
        assertTrue(WidgetLayout.of(172, 111).inARow)
        assertFalse(WidgetLayout.of(172, 150).inARow)
        assertEquals(4, WidgetLayout.of(330, 180).tiles)
        assertEquals(3, WidgetLayout.of(200, 180).tiles)
        assertEquals(2, WidgetLayout.of(100, 180).tiles)
        assertFalse(WidgetLayout.of(330, 116).names)
        assertEquals(4, WidgetLayout.of(900, 180).tiles)
    }
}
