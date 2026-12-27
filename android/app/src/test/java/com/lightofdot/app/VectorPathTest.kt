package com.lightofdot.app

import com.lightofdot.app.core.VectorCommand
import com.lightofdot.app.core.VectorPath
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class VectorPathTest {

    @Test
    fun everyKindOfCommandIsRead() {
        assertEquals(
            listOf(
                VectorCommand.MoveTo(10f, 20f),
                VectorCommand.LineTo(30.5f, -4f),
                VectorCommand.QuadTo(1f, 2f, 3f, 4f),
                VectorCommand.CubicTo(1f, 2f, 3f, 4f, 5f, 6f),
                VectorCommand.Close,
            ),
            VectorPath.parse("M 10 20 L 30.5 -4 Q 1 2 3 4 C 1 2 3 4 5 6 Z"),
        )
    }

    @Test
    fun extraSpacesDoNotMatter() {
        assertEquals(
            listOf(VectorCommand.MoveTo(1f, 2f), VectorCommand.LineTo(3f, 4f)),
            VectorPath.parse("  M 1  2   L 3 4 "),
        )
    }

    @Test
    fun nothingComesFromNothing() {
        assertTrue(VectorPath.parse("").isEmpty())
        assertTrue(VectorPath.parse("   ").isEmpty())
    }

    @Test
    fun readingStopsAtTheFirstThingThatDoesNotFit() {
        val start = listOf(VectorCommand.MoveTo(1f, 2f), VectorCommand.LineTo(3f, 4f))
        assertEquals(start, VectorPath.parse("M 1 2 L 3 4 X 5 6 L 7 8"))
        assertEquals(start, VectorPath.parse("M 1 2 L 3 4 L 5"))
        assertEquals(start, VectorPath.parse("M 1 2 L 3 4 Q 5 six 7 8"))
        assertEquals(start, VectorPath.parse("M 1 2 L 3 4 L NaN 2"))
        assertEquals(start, VectorPath.parse("M 1 2 L 3 4 m 5 6"))
        assertTrue(VectorPath.parse("1 2 L 3 4").isEmpty())
    }
}
