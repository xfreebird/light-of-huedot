package com.lightofdot.app

import com.lightofdot.app.hue.GroupKind
import com.lightofdot.app.playback.DemoPlaces
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** The three places of demo mode (spec/rooms.md, section 5). */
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
}
