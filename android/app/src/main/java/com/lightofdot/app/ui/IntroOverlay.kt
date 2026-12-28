package com.lightofdot.app.ui

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableDoubleStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.graphics.BlendMode
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Paint
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.clipPath
import androidx.compose.ui.graphics.drawscope.drawIntoCanvas
import androidx.compose.ui.graphics.drawscope.withTransform
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.drawText
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.rememberTextMeasurer
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.lightofdot.app.core.IntroMotion
import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.hypot
import kotlin.math.max
import kotlin.math.min
import kotlin.math.sin

/** The field the intro plays on, whatever the app's appearance. The window starts in this colour too. */
val IntroField = Color(0xFF080912)

/**
 * The icon's scene coming together, with the app's name under it, over everything else (spec/intro.md).
 * It plays once, then fades and calls [finished]. A tap or the back button ends it early.
 *
 * @param interrupted true when something came in that should not be kept waiting, such as a show link.
 * @param heldAt for looking at one moment: the intro stays at that many seconds and never ends.
 */
@Composable
fun IntroOverlay(interrupted: Boolean, heldAt: Double? = null, finished: () -> Unit) {
    val motion = remember0(!rememberAnimationsEnabled())
    var t by remember { mutableDoubleStateOf(heldAt ?: 0.0) }
    var skipped by remember { mutableStateOf(false) }
    var leavingSince by remember { mutableStateOf<Double?>(null) }
    val done by rememberUpdatedState(finished)
    val cut by rememberUpdatedState(interrupted)

    LaunchedEffect(Unit) {
        if (heldAt != null) return@LaunchedEffect
        val began = withFrameNanos { it }
        while (true) {
            val now = (withFrameNanos { it } - began) / 1e9
            t = now
            val since = leavingSince
            if (since == null) {
                if (now >= motion.length || skipped || cut) leavingSince = now
            } else if (now - since >= motion.leave) {
                done()
                break
            }
        }
    }

    BackHandler(enabled = heldAt == null && leavingSince == null) { skipped = true }

    val measurer = rememberTextMeasurer()
    val fade = leavingSince?.let { 1 - IntroMotion.smooth((t - it) / motion.leave) } ?: 1.0
    Canvas(
        Modifier
            .fillMaxSize()
            .graphicsLayer { alpha = fade.toFloat() }
            // Taps end the intro and do not reach the screen under it.
            .pointerInput(Unit) { detectTapGestures { skipped = true } }
            .semantics { contentDescription = "Light of Huedot" },
    ) {
        val side = (min(size.width, size.height) * 0.80f).coerceIn(200.dp.toPx(), 440.dp.toPx())
        val middle = Offset(size.width / 2, size.height / 2 - side * 0.06f)
        paintIntro(middle, side, motion, t)

        val shown = motion.nameOpacity(t).toFloat()
        if (shown > 0f) {
            val text = measurer.measure(
                "Light of Huedot",
                TextStyle(fontSize = max(side * 0.105f, 20.sp.toPx()).toSp(), fontWeight = FontWeight.SemiBold),
            )
            val y = middle.y + side * (0.60f + motion.nameRise(t).toFloat())
            drawText(
                text, color = Color.White.copy(alpha = 0.94f), alpha = shown,
                topLeft = Offset(middle.x - text.size.width / 2f, y - text.size.height / 2f),
            )
        }
    }
}

@Composable
private fun remember0(calm: Boolean): IntroMotion = remember(calm) { IntroMotion(calm) }

private fun rgb(r: Int, g: Int, b: Int, a: Double = 1.0) = Color(r, g, b, (a.coerceIn(0.0, 1.0) * 255).toInt())

private fun mix(value: Int, towards: Int, amount: Double) = (value + (towards - value) * amount).toInt()

/** Draws the scene as the icon has it (tools/platform_icons.swift), with what a Compose canvas offers. */
private fun DrawScope.paintIntro(middle: Offset, side: Float, motion: IntroMotion, t: Double) {
    // The field: near black, with a little indigo in the middle.
    drawRect(IntroField)
    val reach = max(size.width, size.height) * 0.78f
    drawRect(
        Brush.radialGradient(0f to rgb(34, 36, 84), 0.5f to rgb(17, 19, 42), 1f to IntroField, center = middle, radius = reach),
    )

    val unit = side * IntroMotion.STAGE_SCALE.toFloat()
    val amount = motion.glow(t)
    glow(
        middle, unit * 0.47f,
        0f to rgb(255, 168, 60, 0.66 * amount), 0.46f to rgb(255, 150, 48, 0.42 * amount),
        0.72f to rgb(255, 128, 40, 0.10 * amount), 1f to rgb(255, 120, 30, 0.0),
    )
    val placed = motion.placed(t)
    val ring = motion.ringOpacity(t)
    ring(middle, unit, near = false, opacity = ring)
    placed.filter { it.near < 0 }.forEach { orb(it, middle, unit) }
    ball(
        middle, unit * (IntroMotion.SPHERE_RADIUS * motion.sphereScale(t)).toFloat(), motion.sphereOpacity(t),
        listOf(
            0.0 to rgb(255, 253, 240), 0.16 to rgb(255, 240, 178), 0.46 to rgb(255, 200, 84),
            0.76 to rgb(250, 148, 40), 0.93 to rgb(214, 100, 24), 1.0 to rgb(160, 66, 18),
        ),
        shine = 1.0, edge = rgb(255, 214, 170, 0.34),
    )
    ring(middle, unit, near = true, opacity = ring)
    placed.filter { it.near >= 0 }.forEach { orb(it, middle, unit) }
}

/** Light that adds to what is under it. */
private fun DrawScope.glow(centre: Offset, radius: Float, vararg stops: Pair<Float, Color>) {
    drawCircle(Brush.radialGradient(*stops, center = centre, radius = radius), radius, centre, blendMode = BlendMode.Plus)
}

private fun colourAt(stops: List<Pair<Double, Color>>, u: Double): Color {
    val next = stops.indexOfFirst { it.first >= u }
    if (next <= 0) return if (next == 0) stops.first().second else stops.last().second
    val (from, a) = stops[next - 1]
    val (to, b) = stops[next]
    val f = ((u - from) / (to - from)).toFloat()
    return Color(
        a.red + (b.red - a.red) * f, a.green + (b.green - a.green) * f, a.blue + (b.blue - a.blue) * f,
        a.alpha + (b.alpha - a.alpha) * f,
    )
}

/**
 * A lit ball: bright where the light falls (upper left), darker towards the far edge, a soft shine, and a
 * thin lighter edge on the side away from the light. The shading runs from the lit point to the ball's
 * outline; a canvas here has no gradient between two circles on every version of Android, so the circles in
 * between are drawn one inside the other.
 */
private fun DrawScope.ball(
    centre: Offset, radius: Float, opacity: Double, stops: List<Pair<Double, Color>>, shine: Double, edge: Color,
) {
    if (radius <= 0.5f || opacity <= 0) return
    val whole = opacity >= 1
    drawIntoCanvas { canvas ->
        if (!whole) {
            val box = Rect(centre.x - radius - 1, centre.y - radius - 1, centre.x + radius + 1, centre.y + radius + 1)
            canvas.saveLayer(box, Paint().apply { alpha = opacity.toFloat() })
        }
        val lit = Offset(centre.x - radius * 0.34f, centre.y - radius * 0.38f)
        val steps = (radius / 1.25f).toInt().coerceIn(18, 160)
        for (step in steps downTo 1) {
            val u = step.toDouble() / steps
            val f = u.toFloat()
            drawCircle(colourAt(stops, u), radius * f, Offset(lit.x + (centre.x - lit.x) * f, lit.y + (centre.y - lit.y) * f))
        }
        val outline = Path().apply { addOval(Rect(centre, radius)) }
        clipPath(outline) {
            val pushed = Offset(centre.x - radius * 0.20f, centre.y - radius * 0.22f)
            val clear = edge.copy(alpha = 0f)
            drawCircle(
                Brush.radialGradient(0f to clear, 0.86f to clear, 1f to edge, center = pushed, radius = radius * 1.26f),
                radius * 1.26f, pushed,
            )
            withTransform({
                translate(centre.x - radius * 0.36f, centre.y - radius * 0.44f)
                rotate(-40f, Offset.Zero)
                scale(1f, 0.62f, Offset.Zero)
            }) {
                drawCircle(
                    Brush.radialGradient(
                        0f to Color.White.copy(alpha = shine.toFloat()), 0.45f to Color.White.copy(alpha = (shine * 0.35).toFloat()),
                        1f to Color.White.copy(alpha = 0f), center = Offset.Zero, radius = radius * 0.42f,
                    ),
                    radius * 0.42f, Offset.Zero,
                )
            }
        }
        if (!whole) canvas.restore()
    }
}

/** One half of the ring: one shape, thicker and brighter where it is nearer. */
private fun DrawScope.ring(middle: Offset, unit: Float, near: Boolean, opacity: Double) {
    if (opacity <= 0) return
    val across = IntroMotion.RING_ACROSS.toFloat() * unit
    val along = IntroMotion.RING_ALONG.toFloat() * unit
    val outer = ArrayList<Offset>()
    val inner = ArrayList<Offset>()
    val steps = 120
    for (step in 0..steps) {
        // In the ring's own frame, y upwards: the near half is the lower one.
        val angle = (if (near) PI else 0.0) + PI * step / steps
        val point = Offset(across * cos(angle).toFloat(), along * sin(angle).toFloat())
        var nx = along * cos(angle).toFloat()
        var ny = across * sin(angle).toFloat()
        val length = max(hypot(nx, ny), 0.0001f)
        nx /= length
        ny /= length
        val half = unit * (0.0040f + 0.0062f * (1 - sin(angle).toFloat()) / 2) / 2
        outer += Offset(point.x + nx * half, point.y + ny * half)
        inner += Offset(point.x - nx * half, point.y - ny * half)
    }
    val outline = Path().apply {
        moveTo(outer.first().x, outer.first().y)
        outer.drop(1).forEach { lineTo(it.x, it.y) }
        inner.asReversed().forEach { lineTo(it.x, it.y) }
        close()
    }
    withTransform({
        translate(middle.x, middle.y)
        rotate(-IntroMotion.RING_ROLL_DEGREES.toFloat(), Offset.Zero)
        scale(1f, -1f, Offset.Zero)
    }) {
        drawPath(
            outline,
            Brush.linearGradient(
                0f to rgb(200, 206, 255, 0.16 * opacity), 1f to rgb(206, 212, 255, 0.74 * opacity),
                start = Offset(0f, along), end = Offset(0f, -along),
            ),
        )
    }
}

private fun DrawScope.orb(item: IntroMotion.Placed, middle: Offset, unit: Float) {
    if (item.opacity <= 0) return
    val at = Offset(middle.x + item.x.toFloat() * unit, middle.y - item.y.toFloat() * unit)
    val radius = item.radius.toFloat() * unit
    val far = item.near < 0
    val (r, g, b) = Triple(item.orb.red, item.orb.green, item.orb.blue)
    glow(
        at, radius * 3.6f,
        0f to rgb(r, g, b, (if (far) 0.34 else 0.50) * item.opacity), 0.4f to rgb(r, g, b, (if (far) 0.12 else 0.18) * item.opacity),
        1f to rgb(r, g, b, 0.0),
    )
    ball(
        at, radius, item.opacity,
        listOf(
            0.0 to rgb(mix(r, 255, 0.72), mix(g, 255, 0.72), mix(b, 255, 0.72)), 0.34 to rgb(r, g, b),
            1.0 to rgb(mix(r, 0, 0.58), mix(g, 0, 0.58), mix(b, 0, 0.58)),
        ),
        shine = 0.85, edge = rgb(210, 214, 255, 0.35),
    )
}
