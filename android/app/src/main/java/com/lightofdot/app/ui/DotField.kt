package com.lightofdot.app.ui

import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.size
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.lerp
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import com.lightofdot.app.shows.DotVisual
import kotlin.math.ceil

/** Transitions longer than this are drawn as this long; lamps can take minutes, a screen should not. */
private const val MAX_ANIMATION_MS = 20_000

/**
 * A glowing dot. [level] is how much light it gives, 0..1: the core brightens from a dark stub to [color]
 * and a soft halo grows around it.
 */
@Composable
fun Dot(diameter: Dp, color: Color, level: Float, modifier: Modifier = Modifier) {
    Canvas(modifier.size(diameter)) {
        val radius = this.size.minDimension / 2f
        if (radius <= 0f) return@Canvas
        val light = level.coerceIn(0f, 1f)
        drawCircle(
            brush = Brush.radialGradient(
                colors = listOf(color.copy(alpha = 0.6f * light), Color.Transparent),
                center = center,
                radius = radius,
            ),
            radius = radius,
            center = center,
        )
        drawCircle(
            color = lerp(DotColors.DotOff, color, 0.15f + 0.85f * light),
            radius = radius * 0.5f,
            center = center,
        )
    }
}

/** A dot that follows a light: it glides to each new colour and brightness over the command's own duration. */
@Composable
fun GlowDot(visual: DotVisual, diameter: Dp, modifier: Modifier = Modifier) {
    val duration = visual.transitionMs.coerceIn(0, MAX_ANIMATION_MS)
    val color by animateColorAsState(
        targetValue = visual.state.color.toColor(),
        animationSpec = tween(durationMillis = duration, easing = LinearEasing),
        label = "dotColor",
    )
    val level by animateFloatAsState(
        targetValue = visual.state.brightness.toFloat().coerceIn(0f, 1f),
        animationSpec = tween(durationMillis = duration, easing = LinearEasing),
        label = "dotLevel",
    )
    Dot(diameter = diameter, color = color, level = level, modifier = modifier)
}

/** The accent dot breathing slowly; used while the app waits for something. */
@Composable
fun PulsingDot(diameter: Dp, modifier: Modifier = Modifier, active: Boolean = true) {
    if (!active) {
        Dot(diameter = diameter, color = DotColors.Accent, level = 0.35f, modifier = modifier)
        return
    }
    val transition = rememberInfiniteTransition(label = "pulse")
    val level by transition.animateFloat(
        initialValue = 0.3f,
        targetValue = 1f,
        animationSpec = infiniteRepeatable(animation = tween(durationMillis = 1_100), repeatMode = RepeatMode.Reverse),
        label = "pulseLevel",
    )
    Dot(diameter = diameter, color = DotColors.Accent, level = level, modifier = modifier)
}

/**
 * One dot per light, in order, wrapped into centred rows. Dots shrink as their number grows so a whole house
 * still fits on the screen. [scale] enlarges them where there is room to spare, as on a tablet.
 */
@Composable
fun DotField(
    dots: List<DotVisual>,
    modifier: Modifier = Modifier,
    description: String? = null,
    scale: Float = 1f,
) {
    val labelled = if (description != null) {
        modifier.clearAndSetSemantics { contentDescription = description }
    } else {
        modifier
    }
    BoxWithConstraints(modifier = labelled, contentAlignment = Alignment.Center) {
        val count = dots.size
        if (count == 0) return@BoxWithConstraints
        val diameter = when {
            count <= 6 -> 76.dp
            count <= 12 -> 60.dp
            count <= 24 -> 44.dp
            else -> 32.dp
        } * scale
        val gap = diameter / 6
        val fit = ((maxWidth + gap) / (diameter + gap)).toInt().coerceAtLeast(1)
        val rows = ceil(count / fit.toFloat()).toInt().coerceAtLeast(1)
        val perRow = ceil(count / rows.toFloat()).toInt().coerceAtLeast(1)
        Column(
            verticalArrangement = Arrangement.spacedBy(gap),
            horizontalAlignment = Alignment.CenterHorizontally,
        ) {
            dots.chunked(perRow).forEachIndexed { rowIndex, row ->
                Row(horizontalArrangement = Arrangement.spacedBy(gap)) {
                    row.forEachIndexed { column, visual ->
                        key(rowIndex * perRow + column) {
                            GlowDot(visual = visual, diameter = diameter)
                        }
                    }
                }
            }
        }
    }
}
