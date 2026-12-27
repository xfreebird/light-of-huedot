package com.lightofdot.app

import com.lightofdot.app.ui.WidthClass
import com.lightofdot.app.ui.homeColumnsFor
import com.lightofdot.app.ui.widthClassFor
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class WindowLayoutTest {

    @Test
    fun aWindowIsCompactBelow600AndExpandedFrom840() {
        assertEquals(WidthClass.COMPACT, widthClassFor(320f))
        assertEquals(WidthClass.COMPACT, widthClassFor(411f))
        assertEquals(WidthClass.COMPACT, widthClassFor(599.9f))
        assertEquals(WidthClass.MEDIUM, widthClassFor(600f))
        assertEquals(WidthClass.MEDIUM, widthClassFor(839.9f))
        assertEquals(WidthClass.EXPANDED, widthClassFor(840f))
        assertEquals(WidthClass.EXPANDED, widthClassFor(1280f))
    }

    @Test
    fun theHomeGridGrowsWithTheWindow() {
        assertEquals(2, homeColumnsFor(360f))
        assertEquals(2, homeColumnsFor(411f))
        assertEquals(3, homeColumnsFor(600f))
        assertEquals(4, homeColumnsFor(840f))
        assertEquals(6, homeColumnsFor(1280f))
    }

    @Test
    fun theHomeGridNeverHasFewerThanTwoColumns() {
        assertEquals(2, homeColumnsFor(0f))
        assertEquals(2, homeColumnsFor(200f))
        assertEquals(2, homeColumnsFor(280f))
    }

    @Test
    fun aWiderWindowNeverGetsFewerColumns() {
        var last = 0
        for (width in 200..2_000 step 10) {
            val columns = homeColumnsFor(width.toFloat())
            assertTrue("$width dp gives $columns columns after $last", columns >= last)
            last = columns
        }
    }

    @Test
    fun everyCardKeepsAtLeast160DpWhenThereAreMoreThanTwoColumns() {
        for (width in 360..2_000 step 10) {
            val columns = homeColumnsFor(width.toFloat())
            if (columns > 2) {
                val card = (width - 32f - 12f * (columns - 1)) / columns
                assertTrue("$width dp gives cards of $card dp", card >= 160f)
            }
        }
    }
}
