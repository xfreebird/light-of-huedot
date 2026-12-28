package com.lightofdot.app

import com.lightofdot.app.hue.GroupKind
import com.lightofdot.app.playback.DemoPlaces
import com.lightofdot.app.playback.PlaceList
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** The three places of demo mode (spec/rooms.md, section 5), on one bridge or on two (spec/bridges.md, section 6). */
class DemoPlacesTest {

    @Test
    fun thereAreThreeWithSixFourAndThreeDots() {
        val places = DemoPlaces.all

        assertEquals(listOf("Demo room", "Demo kitchen", "Demo bedroom"), places.map { it.name })
        assertEquals(listOf(6, 4, 3), places.map { it.lightIds.size })
        assertEquals(DemoPlaces.ROOM_ID, places.first().id)
        assertEquals(3, places.map { it.id }.toSet().size)
        assertTrue(places.all { it.kind == GroupKind.ROOM })
    }

    @Test
    fun theyShareNoDotsSoAllThreeCanPlayAtOnce() {
        val places = DemoPlaces.all

        assertEquals(13, places.flatMap { it.lightIds }.toSet().size)
        for (one in places) {
            for (other in places) {
                if (one !== other) assertFalse("${one.name} and ${other.name} share a dot", one.sharesLightsWith(other))
            }
        }
        // And no two would send a command with the same key.
        assertEquals(13 + 3, places.flatMap { it.commandKeys }.toSet().size)
    }

    @Test
    fun whatAPersonSeesIsOneBridgeThatNothingNames() {
        val bridges = DemoPlaces.bridges(1)
        val list = PlaceList(bridges)

        assertEquals(1, bridges.size)
        assertEquals(DemoPlaces.all, bridges.single().places)
        assertFalse(list.several)
        assertEquals(listOf("Demo room", "Demo kitchen", "Demo bedroom"), list.all.map { list.nameAlone(it) })
        // The demo room is where demo mode starts.
        assertEquals(DemoPlaces.ROOM_ID, list.current(null)?.id)
        // Anything but two is the demo a person sees.
        assertEquals(bridges, DemoPlaces.bridges(0))
    }

    @Test
    fun forChecksAndPicturesThereCanBeTwoBridges() {
        val bridges = DemoPlaces.bridges(2)
        val list = PlaceList(bridges)

        assertEquals(listOf("Demo bridge 1", "Demo bridge 2"), bridges.map { it.name })
        // The first has the demo room and the place with four dots, the second the place with three.
        assertEquals(listOf(listOf(6, 4), listOf(3)), bridges.map { bridge -> bridge.places.map { it.lightIds.size } })
        assertEquals(listOf("Demo room", "Demo kitchen"), bridges[0].places.map { it.name })
        assertEquals(listOf("Demo bedroom"), bridges[1].places.map { it.name })
        assertEquals(2, bridges.map { it.id }.toSet().size)
        for (bridge in bridges) assertTrue(bridge.places.all { it.bridgeId == bridge.id })

        assertTrue(list.several)
        assertEquals(listOf("Demo bridge 1", "Demo bridge 2"), list.sections.map { it.name })
        assertEquals(3, list.all.map { it.key }.toSet().size)
        assertEquals(DemoPlaces.ROOM_ID, list.current(null)?.id)
        // More than two is two.
        assertEquals(bridges, DemoPlaces.bridges(5))
    }

    @Test
    fun withTheFirstDemoBridgeDisconnectedTheBedroomIsTheCurrentPlace() {
        val (first, second) = DemoPlaces.bridges(2)
        val chosen = first.places.first().key

        val left = PlaceList(listOf(second))

        assertEquals(DemoPlaces.BEDROOM_ID, left.current(chosen)?.id)
        assertFalse(left.several)
    }
}
