package com.lightofdot.app.ui

import androidx.compose.foundation.border
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.ReadOnlyComposable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.Modifier
import androidx.compose.ui.composed
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.graphics.lerp
import androidx.compose.ui.input.key.Key
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.isAltPressed
import androidx.compose.ui.input.key.isCtrlPressed
import androidx.compose.ui.input.key.isMetaPressed
import androidx.compose.ui.input.key.isShiftPressed
import androidx.compose.ui.input.key.key
import androidx.compose.ui.input.key.onKeyEvent
import androidx.compose.ui.input.key.type
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import com.lightofdot.app.core.FocusMemory

/**
 * The edge of what the keyboard is on (spec/keyboard.md: the focus is always seen): the lighter edge a
 * show's tile has under a pointer (spec/tiles.md), in the page's light or dark colours.
 */
val FocusEdge: Color
    @Composable @ReadOnlyComposable
    get() = lerp(DotColors.Outline, DotColors.Text, TileLook.EDGE_MIX)

/** How wide that edge is on a control that has no edge of its own. */
val FocusEdgeWidth: Dp = 2.dp

/**
 * Draws the edge round this control while the keyboard is on it. It goes before what makes the control
 * pressable. A finger never brings it up: what a finger presses does not take the focus.
 */
fun Modifier.focusEdge(shape: Shape = CircleShape, color: Color = Color.Unspecified): Modifier = composed {
    var focused by remember { mutableStateOf(false) }
    val edge = if (color != Color.Unspecified) color else FocusEdge
    onFocusChanged { focused = it.isFocused }
        .border(FocusEdgeWidth, if (focused) edge else Color.Transparent, shape)
}

/**
 * Escape closes what this is the content of (spec/keyboard.md), and nothing else happens. For a sheet: a
 * dialog closes on Escape by itself, and a screen by the activity.
 */
fun Modifier.escapeCloses(close: () -> Unit): Modifier = onKeyEvent { event ->
    val plain = !event.isCtrlPressed && !event.isAltPressed && !event.isMetaPressed && !event.isShiftPressed
    if (event.key != Key.Escape || !plain) return@onKeyEvent false
    if (event.type == KeyEventType.KeyUp) close()
    true
}

/** The screen a control is on, for [keepsFocus] and [takesFocusWhenOpened]. */
class ScreenFocus(val memory: FocusMemory, val depth: Int)

val LocalScreenFocus = staticCompositionLocalOf { ScreenFocus(FocusMemory(), 0) }

/**
 * Remembers under [name] that the keyboard is on this control, and takes the focus back when the screen
 * returns from another that was opened over it. It goes before what makes the control pressable.
 */
fun Modifier.keepsFocus(name: String): Modifier = composed {
    val screen = LocalScreenFocus.current
    val requester = remember { FocusRequester() }
    LaunchedEffect(name) {
        if (screen.memory.takesItBack(screen.depth, name)) {
            // Once it is laid out. With a finger in use nothing takes the focus, and nothing changes.
            withFrameNanos { }
            runCatching { requester.requestFocus() }
        }
    }
    focusRequester(requester).onFocusChanged { if (it.isFocused) screen.memory.keep(screen.depth, name) }
}

/**
 * The first control of a screen: the keyboard is on it when the screen opens, so that the focus is not
 * left on a screen that is gone.
 */
fun Modifier.takesFocusWhenOpened(): Modifier = composed {
    val screen = LocalScreenFocus.current
    val requester = remember { FocusRequester() }
    LaunchedEffect(Unit) {
        if (screen.memory.justOpened(screen.depth)) {
            withFrameNanos { }
            runCatching { requester.requestFocus() }
        }
    }
    focusRequester(requester)
}
