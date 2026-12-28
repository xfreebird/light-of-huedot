package com.lightofdot.app

import com.lightofdot.app.ui.TileLook
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** A show's tile under a pointer (spec/tiles.md). */
class TileLookTest {

    private fun look(hovered: Boolean = false, pressed: Boolean = false, focused: Boolean = false, animations: Boolean = true) =
        TileLook.of(hovered, pressed, focused, animations)

    @Test
    fun aTileNothingIsOverIsAsItIs() {
        assertEquals(TileLook(scale = 1f, lit = false, raised = false), look())
        assertEquals(TileLook.AtRest, look())
        assertEquals(TileLook.AtRest, look(animations = false))
    }

    @Test
    fun underAPointerItGrowsItsEdgeIsLighterAndItsShadowDeeper() {
        val over = look(hovered = true)

        assertEquals(1.03f, over.scale, 0f)
        assertTrue(over.lit)
        assertTrue(over.raised)
        assertEquals(150, TileLook.CHANGE_MS)
    }

    @Test
    fun pressedUnderAPointerItSinksForAsLongAsItIsHeld() {
        val held = look(hovered = true, pressed = true)

        assertEquals(0.98f, held.scale, 0f)
        assertTrue(held.lit)
        assertFalse(held.raised)
        // Let go, with the pointer still over it: it is risen again.
        assertEquals(1.03f, look(hovered = true, pressed = false).scale, 0f)
    }

    @Test
    fun aFingerChangesNothing() {
        // A finger presses without ever hovering.
        assertEquals(TileLook.AtRest, look(pressed = true))
        assertEquals(TileLook.AtRest, look(pressed = true, animations = false))
    }

    @Test
    fun withAnimationsRemovedOnlyTheEdgeChanges() {
        for (pressed in listOf(false, true)) {
            val over = look(hovered = true, pressed = pressed, animations = false)
            assertEquals(1f, over.scale, 0f)
            assertTrue(over.lit)
            assertFalse(over.raised)
        }
    }

    @Test
    fun keyboardFocusShowsTheSameEdgeAndNothingElse() {
        for (animations in listOf(true, false)) {
            assertEquals(TileLook(scale = 1f, lit = true, raised = false), look(focused = true, animations = animations))
        }
        // Focus and a pointer together are a pointer.
        assertEquals(look(hovered = true), look(hovered = true, focused = true))
    }

    @Test
    fun aTileNeverGrowsOrSinksByMoreThanTheRuleSays() {
        for (hovered in listOf(false, true)) for (pressed in listOf(false, true)) for (focused in listOf(false, true)) {
            for (animations in listOf(false, true)) {
                val scale = look(hovered, pressed, focused, animations).scale
                assertTrue(scale == 1f || scale == TileLook.OVER || scale == TileLook.PRESSED)
                if (!hovered) assertEquals(1f, scale, 0f)
            }
        }
    }
}
