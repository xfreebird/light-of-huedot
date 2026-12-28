package com.lightofdot.app.ui

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.collectIsFocusedAsState
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.ButtonColors
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.SwitchColors
import androidx.compose.material3.SwitchDefaults
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.luminance
import kotlin.math.abs

/*
 * The app's buttons and its switch: Material's, with the edge that says where the keyboard is
 * (spec/keyboard.md). Material shows the focus as a faint layer of colour, which on the app's dark page is
 * as good as not there. The screens use these and not Material's own, which a test holds them to.
 */

/**
 * A filled button. Its edge under the keyboard is the page's text colour or the colour of the button's own
 * words, whichever stands out more from its fill: light on the accent of the dark page, and light on the
 * darker accent of the light page.
 */
@Composable
fun Button(
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    enabled: Boolean = true,
    colors: ButtonColors = ButtonDefaults.buttonColors(),
    content: @Composable RowScope.() -> Unit,
) {
    val interactions = remember { MutableInteractionSource() }
    val focused by interactions.collectIsFocusedAsState()
    val fill = colors.containerColor.luminance()
    val edge = listOf(DotColors.Text, colors.contentColor).maxBy { abs(it.luminance() - fill) }
    androidx.compose.material3.Button(
        onClick = onClick,
        modifier = modifier,
        enabled = enabled,
        colors = colors,
        border = if (focused) BorderStroke(FocusEdgeWidth + FocusEdgeWidth / 2, edge) else null,
        interactionSource = interactions,
        content = content,
    )
}

@Composable
fun OutlinedButton(
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    enabled: Boolean = true,
    content: @Composable RowScope.() -> Unit,
) {
    val interactions = remember { MutableInteractionSource() }
    val focused by interactions.collectIsFocusedAsState()
    androidx.compose.material3.OutlinedButton(
        onClick = onClick,
        modifier = modifier,
        enabled = enabled,
        border = if (focused) BorderStroke(FocusEdgeWidth, DotColors.Text) else ButtonDefaults.outlinedButtonBorder(enabled),
        interactionSource = interactions,
        content = content,
    )
}

@Composable
fun TextButton(
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    enabled: Boolean = true,
    content: @Composable RowScope.() -> Unit,
) {
    val interactions = remember { MutableInteractionSource() }
    val focused by interactions.collectIsFocusedAsState()
    androidx.compose.material3.TextButton(
        onClick = onClick,
        modifier = modifier,
        enabled = enabled,
        border = if (focused) BorderStroke(FocusEdgeWidth, FocusEdge) else null,
        interactionSource = interactions,
        content = content,
    )
}

@Composable
fun IconButton(
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    enabled: Boolean = true,
    content: @Composable () -> Unit,
) {
    androidx.compose.material3.IconButton(
        onClick = onClick,
        modifier = modifier.focusEdge(CircleShape),
        enabled = enabled,
        content = content,
    )
}

/** A switch that is pressed by itself. One inside a row that is the control has [onCheckedChange] null, and the row has the edge. */
@Composable
fun Switch(
    checked: Boolean,
    onCheckedChange: ((Boolean) -> Unit)?,
    modifier: Modifier = Modifier,
    colors: SwitchColors = SwitchDefaults.colors(),
) {
    androidx.compose.material3.Switch(
        checked = checked,
        onCheckedChange = onCheckedChange,
        modifier = if (onCheckedChange != null) modifier.focusEdge(CircleShape) else modifier,
        colors = colors,
    )
}
