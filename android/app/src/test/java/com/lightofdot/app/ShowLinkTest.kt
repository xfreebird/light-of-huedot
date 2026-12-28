package com.lightofdot.app

import com.lightofdot.app.assistant.ShowLink
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class ShowLinkTest {

    @Test
    fun aLinkNamesItsShow() {
        assertEquals("aurora", ShowLink.showId("lightofhuedot://show/aurora"))
        assertEquals("running-dot", ShowLink.showId("lightofhuedot://show/running-dot"))
        assertEquals("custom-1b9d6bcd", ShowLink.showId("lightofhuedot://show/custom-1b9d6bcd"))
    }

    @Test
    fun theLinkAShowGetsLeadsBackToIt() {
        assertEquals("lightofhuedot://show/aurora", ShowLink.forShow("aurora"))
        for (id in listOf("sound", "running-dot", "custom-1b9d6bcd-bbfd-4b2d-9b5d-ab8dfbbd4bed")) {
            assertEquals(id, ShowLink.showId(ShowLink.forShow(id)))
        }
    }

    @Test
    fun theLinkTheAppHandsItselfToPlayCarriesThePlace() {
        assertEquals("lightofhuedot://show/aurora", ShowLink.forPlaying("aurora", null))
        assertEquals("lightofhuedot://show/aurora", ShowLink.forPlaying("aurora", "  "))
        assertNull(ShowLink.place(ShowLink.forPlaying("aurora", null)))

        // A place is named by its name or by its id, which has its bridge's id before it (spec/bridges.md).
        val places = listOf(
            "Kitchen", "Living room", "Bed & bath", "Küche", "a=b?c#d", "5f1c2d3e-0000-4000-8000-0123456789ab",
            "001788fffe1a2b3c/5f1c2d3e-0000-4000-8000-0123456789ab", "001788fffe1a2b3c/home", "Kitchen (Garden house)",
        )
        for (place in places) {
            val link = ShowLink.forPlaying("aurora", place)
            assertEquals(place, ShowLink.place(link))
            // The show is still read from it, whatever the place is called.
            assertEquals("aurora", ShowLink.showId(link))
        }
    }

    @Test
    fun aLinkWithoutAPlaceNamesNone() {
        assertNull(ShowLink.place(null))
        assertNull(ShowLink.place("lightofhuedot://show/aurora"))
        assertNull(ShowLink.place("lightofhuedot://show/aurora?play=1"))
        assertNull(ShowLink.place("lightofhuedot://show/aurora?place="))
        assertNull(ShowLink.place("not a link"))
    }

    @Test
    fun whatComesAfterTheShowIsIgnored() {
        assertEquals("aurora", ShowLink.showId("lightofhuedot://show/aurora/"))
        assertEquals("aurora", ShowLink.showId("lightofhuedot://show/aurora?play=1"))
        assertEquals("aurora", ShowLink.showId("lightofhuedot://show/aurora#now"))
        assertEquals("aurora", ShowLink.showId("LightOfHuedot://Show/aurora"))
    }

    @Test
    fun anythingElseIsNotALinkToAShow() {
        assertNull(ShowLink.showId(null))
        assertNull(ShowLink.showId(""))
        assertNull(ShowLink.showId("lightofhuedot://show"))
        assertNull(ShowLink.showId("lightofhuedot://show/"))
        assertNull(ShowLink.showId("lightofhuedot://show/aurora/play"))
        assertNull(ShowLink.showId("lightofhuedot://play/aurora"))
        assertNull(ShowLink.showId("lightofhuedot:show/aurora"))
        assertNull(ShowLink.showId("https://show/aurora"))
        assertNull(ShowLink.showId("lightofhuedot://show/au rora"))
    }
}
