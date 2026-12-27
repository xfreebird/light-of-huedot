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
