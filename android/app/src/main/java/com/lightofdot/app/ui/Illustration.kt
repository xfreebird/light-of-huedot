package com.lightofdot.app.ui

import android.graphics.Bitmap
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableDoubleStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Canvas
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.GraphicsContext
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.asAndroidBitmap
import androidx.compose.ui.graphics.drawscope.CanvasDrawScope
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.drawscope.scale
import androidx.compose.ui.graphics.drawscope.translate
import androidx.compose.ui.graphics.drawscope.withTransform
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.layer.CompositingStrategy
import androidx.compose.ui.graphics.layer.GraphicsLayer
import androidx.compose.ui.graphics.layer.drawLayer
import androidx.compose.ui.graphics.lerp
import androidx.compose.ui.platform.LocalGraphicsContext
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.IntSize
import androidx.compose.ui.unit.LayoutDirection
import com.lightofdot.app.core.Motion
import com.lightofdot.app.core.MotionPose
import com.lightofdot.app.core.framesPerSecondFor
import com.lightofdot.app.core.VectorCommand
import com.lightofdot.app.core.VectorPath
import com.lightofdot.app.shows.ShowConfig
import kotlin.math.ceil
import kotlin.math.floor
import kotlinx.coroutines.delay

/**
 * Where a shape gets its colour: from the show's own palette ([paletteIndex], wrapping around), or a fixed
 * colour ([rgb], 0xRRGGBB) when [paletteIndex] is negative.
 */
data class Ink(val paletteIndex: Int, val rgb: Int, val alpha: Float) {
    companion object {
        fun palette(index: Int, alpha: Float = 1f) = Ink(index, 0, alpha)
        fun fixed(rgb: Int, alpha: Float = 1f) = Ink(-1, rgb, alpha)
    }
}

/** One filled or stroked outline of an illustration, drawn on a 120 × 80 canvas, and how it moves if it does. */
data class IllustrationShape(
    val path: String,
    val fill: Ink? = null,
    val stroke: Ink? = null,
    val strokeWidth: Float = 0f,
    val motion: Motion? = null,
)

/**
 * The picture that stands for a show: a small scene drawn in the show's own colours, gently moving. Always
 * 3:2. With [animated] false, or with animations switched off on the device, it stands still as it is at
 * time 0. It is decoration, so it says nothing to screen readers; the card around it carries the show's name.
 *
 * What keeps the movement cheap:
 * - every moving outline is drawn once, into a layer of its own that the graphics card keeps as a picture.
 *   A new frame only moves, turns, scales and fades those layers; no outline is drawn again. Drawing the
 *   outlines again for every frame was where nearly all the time went;
 * - the outlines that stand still are kept the same way, a run of them to a layer;
 * - every picture on screen steps at the same moments, so the screen is redrawn once for all of them, 20
 *   times a second, or 30 while one of them moves quickly;
 * - the time is read only while drawing, so no frame recomposes or measures anything;
 * - it stops when it leaves the screen or the app leaves the foreground.
 */
@Composable
fun ShowIllustration(show: ShowConfig, modifier: Modifier = Modifier, animated: Boolean = true) {
    val palette = remember(show.palette) { coloursOf(show) }
    val picture = remember(show.id, palette) { PreparedPicture(IllustrationData.shapesFor(show.id), palette) }
    val moving = animated && picture.moves && rememberAnimationsEnabled()
    val graphics = LocalGraphicsContext.current
    val stage = remember(picture, graphics) { PictureStage(picture, graphics) }
    DisposableEffect(stage) {
        onDispose { stage.release() }
    }
    // Read only while drawing, so a new frame redraws the picture without recomposing anything.
    var seconds by remember { mutableDoubleStateOf(0.0) }
    if (moving) {
        DisposableEffect(picture.framesPerSecond) {
            IllustrationClock.join(picture.framesPerSecond)
            onDispose { IllustrationClock.leave(picture.framesPerSecond) }
        }
        LaunchedEffect(picture) {
            while (true) {
                val sleepMillis = withFrameNanos { now ->
                    seconds = IllustrationClock.secondsAt(now)
                    IllustrationClock.sleepMillisAfter(now)
                }
                // Sleep through the display frames no picture needs, then wait for the next one.
                delay(sleepMillis)
            }
        }
    }
    Canvas(
        modifier
            .aspectRatio(ILLUSTRATION_WIDTH / ILLUSTRATION_HEIGHT)
            // Outlines that move may reach past the picture's edge; the layer cuts them off there.
            .graphicsLayer { clip = true },
    ) {
        drawRect(picture.backdrop)
        with(stage) { draw(if (moving) seconds else 0.0) }
    }
}

/**
 * The time every moving picture shows. It moves on in steps, and all pictures take the same steps, so
 * they change in the same display frame and the screen is redrawn once for all of them. Used on the main
 * thread only.
 */
private object IllustrationClock {
    private var startNanos = -1L
    private val watchers = HashMap<Int, Int>()
    private var stepNanos = NANOS_PER_SECOND / CALM_FRAMES_PER_SECOND

    /** A picture that needs [framesPerSecond] has come on screen. */
    fun join(framesPerSecond: Int) {
        watchers[framesPerSecond] = (watchers[framesPerSecond] ?: 0) + 1
        retime()
    }

    fun leave(framesPerSecond: Int) {
        val left = (watchers[framesPerSecond] ?: 1) - 1
        if (left > 0) watchers[framesPerSecond] = left else watchers.remove(framesPerSecond)
        retime()
    }

    /** The quickest picture on screen sets the pace for all of them. */
    private fun retime() {
        stepNanos = NANOS_PER_SECOND / (watchers.keys.maxOrNull() ?: CALM_FRAMES_PER_SECOND)
    }

    /** The time to show in the display frame that starts at [frameNanos]: the last step at or before it. */
    fun secondsAt(frameNanos: Long): Double {
        if (startNanos < 0) startNanos = frameNanos
        return (frameNanos - startNanos) / stepNanos * stepNanos / NANOS_PER_SECOND.toDouble()
    }

    /** How long a picture may sleep after that frame and still be awake for the one with the next step. */
    fun sleepMillisAfter(frameNanos: Long): Long {
        val untilNextStep = stepNanos - (frameNanos - startNanos) % stepNanos
        return (untilNextStep / NANOS_PER_MILLI - FRAME_WAIT_MILLIS).coerceAtLeast(0)
    }
}

/**
 * The layers of one picture on screen. Each piece of the picture (see [Piece]) is recorded into a layer
 * once, when the picture's size is known; after that a frame only places the layers.
 */
private class PictureStage(private val picture: PreparedPicture, private val graphics: GraphicsContext) {
    private val pieces = picture.pieces
    private val layers = arrayOfNulls<GraphicsLayer>(pieces.size)
    /** The part of a pixel each layer sits off the pixel grid, which its own position cannot express. */
    private val restX = FloatArray(pieces.size)
    private val restY = FloatArray(pieces.size)
    /** Pixels for one unit of the 120 × 80 canvas at the size the layers were recorded for. */
    private var recordedUnit = 0f

    fun DrawScope.draw(time: Double) {
        val unit = size.width / ILLUSTRATION_WIDTH
        if (unit != recordedUnit) {
            record(unit)
            recordedUnit = unit
        }
        for (index in pieces.indices) {
            val piece = pieces[index]
            val layer = layers[index]
            if (layer == null) {
                drawPiece(piece, unit, time)
                continue
            }
            piece.motion?.let { layer.place(it.poseAt(time), piece, index, unit) }
            drawLayer(layer)
        }
    }

    fun release() {
        for (index in layers.indices) {
            layers[index]?.let(graphics::releaseGraphicsLayer)
            layers[index] = null
        }
        recordedUnit = 0f
    }

    private fun DrawScope.record(unit: Float) {
        val pictureArea = size.width * size.height
        for (index in pieces.indices) {
            val piece = pieces[index]
            // An outline that grows is recorded at its largest, so it stays sharp when it gets there.
            val pixelsPerUnit = unit * piece.reach
            val width = ceil(piece.bounds.width * pixelsPerUnit).toInt().coerceAtLeast(1)
            val height = ceil(piece.bounds.height * pixelsPerUnit).toInt().coerceAtLeast(1)
            val tooLarge = width.toFloat() * height > MAX_LAYER_AREA * pictureArea || maxOf(width, height) > MAX_LAYER_SIDE
            if (tooLarge) {
                // Not worth the memory: this one is drawn afresh in every frame, as all of them used to be.
                layers[index]?.let(graphics::releaseGraphicsLayer)
                layers[index] = null
                continue
            }
            val layer = layers[index] ?: graphics.createGraphicsLayer().also {
                it.compositingStrategy = CompositingStrategy.Offscreen
                layers[index] = it
            }
            layer.record(IntSize(width, height)) {
                scale(pixelsPerUnit, pivot = Offset.Zero) {
                    translate(-piece.bounds.left, -piece.bounds.top) {
                        for (shape in piece.shapes) {
                            drawShape(shape, 1f)
                        }
                    }
                }
            }
            // The layer holds its outline `reach` times too large and is scaled back around the point the
            // outline turns and grows around. For the outline to land in its place, the layer's corner has
            // to be this far from that point.
            val pivotX = piece.pivot.x * unit
            val pivotY = piece.pivot.y * unit
            val cornerX = pivotX - piece.reach * (pivotX - piece.bounds.left * unit)
            val cornerY = pivotY - piece.reach * (pivotY - piece.bounds.top * unit)
            val left = floor(cornerX)
            val top = floor(cornerY)
            restX[index] = cornerX - left
            restY[index] = cornerY - top
            layer.topLeft = IntOffset(left.toInt(), top.toInt())
            layer.pivotOffset = Offset(pivotX - cornerX, pivotY - cornerY)
            layer.place(MotionPose(dx = 0f, dy = 0f, degrees = 0f, scale = 1f, opacity = 1f), piece, index, unit)
        }
    }

    /** Moves a layer to where [pose] puts its outline. Only the layer's properties change; nothing is drawn. */
    private fun GraphicsLayer.place(pose: MotionPose, piece: Piece, index: Int, unit: Float) {
        translationX = restX[index] + pose.dx * unit
        translationY = restY[index] + pose.dy * unit
        rotationZ = pose.degrees
        scaleX = pose.scale / piece.reach
        scaleY = pose.scale / piece.reach
        alpha = pose.opacity
    }
}

/** Draws a piece's outlines themselves, where they are at [time], with [unit] pixels for one of the canvas. */
private fun DrawScope.drawPiece(piece: Piece, unit: Float, time: Double) {
    scale(unit, pivot = Offset.Zero) {
        val motion = piece.motion
        if (motion == null) {
            for (shape in piece.shapes) {
                drawShape(shape, 1f)
            }
        } else {
            val pose = motion.poseAt(time)
            withTransform({
                translate(pose.dx, pose.dy)
                rotate(pose.degrees, piece.pivot)
                scale(pose.scale, pose.scale, piece.pivot)
            }) {
                for (shape in piece.shapes) {
                    drawShape(shape, pose.opacity)
                }
            }
        }
    }
}

/**
 * The picture of a show as it stands still, at time 0, drawn into a bitmap [width] × [height] pixels large:
 * for the widgets and the player's controls, which are not the app's own to draw. It fills the bitmap; what a
 * shape other than 3:2 has no room for is left out at the two sides. It can be drawn on any thread.
 */
internal fun drawStillPicture(show: ShowConfig, width: Int, height: Int): Bitmap {
    val image = ImageBitmap(width, height)
    val picture = PreparedPicture(IllustrationData.shapesFor(show.id), coloursOf(show))
    CanvasDrawScope().draw(Density(1f), LayoutDirection.Ltr, Canvas(image), Size(width.toFloat(), height.toFloat())) {
        drawRect(picture.backdrop)
        val unit = maxOf(width / ILLUSTRATION_WIDTH, height / ILLUSTRATION_HEIGHT)
        translate((width - ILLUSTRATION_WIDTH * unit) / 2, (height - ILLUSTRATION_HEIGHT * unit) / 2) {
            for (piece in picture.pieces) drawPiece(piece, unit, time = 0.0)
        }
    }
    return image.asAndroidBitmap()
}

private fun coloursOf(show: ShowConfig): List<Color> = show.palette.map { it.toColor() }.ifEmpty { listOf(Color.White) }

private fun DrawScope.drawShape(shape: PreparedShape, opacity: Float) {
    if (shape.fill != null) {
        drawPath(shape.path, shape.fill, alpha = opacity)
    }
    if (shape.stroke != null && shape.style != null) {
        drawPath(shape.path, shape.stroke, alpha = opacity, style = shape.style)
    }
}

/** A drawing with everything a frame needs already made: nothing is built or looked up while it plays. */
private class PreparedPicture(shapes: List<IllustrationShape>, palette: List<Color>) {
    val pieces: List<Piece> = piecesOf(
        shapes.map { shape ->
            val path = VectorPath.parse(shape.path).toPath()
            val stroke = shape.stroke?.resolve(palette)
            PreparedShape(
                path = path,
                fill = shape.fill?.resolve(palette),
                stroke = stroke,
                style = stroke?.let { Stroke(width = shape.strokeWidth, cap = StrokeCap.Round, join = StrokeJoin.Round) },
                motion = shape.motion,
                // Room for half the line's width and for the soft edge of the outline.
                bounds = path.getBounds().inflate((if (stroke != null) shape.strokeWidth / 2 else 0f) + EDGE_MARGIN),
            )
        },
    )
    val backdrop: Brush = Brush.verticalGradient(
        listOf(
            // A picture keeps its own night sky, whatever the page around it looks like.
            lerp(DotScheme.Dark.background, palette.first(), 0.30f),
            lerp(DotScheme.Dark.stage, palette[1 % palette.size], 0.12f),
        ),
    )
    val moves: Boolean = shapes.any { it.motion != null }

    /** How many times a second this picture has to change to look smooth. */
    val framesPerSecond: Int = framesPerSecondFor(shapes.mapNotNull { it.motion })
}

private class PreparedShape(
    val path: Path,
    val fill: Color?,
    val stroke: Color?,
    val style: Stroke?,
    val motion: Motion?,
    /** The part of the canvas the outline covers, with its line and soft edge. */
    val bounds: Rect,
)

/**
 * What goes into one layer: one moving outline, or a run of neighbouring outlines that stand still.
 * The pieces are drawn in the order of the outlines, so what was in front stays in front.
 */
private class Piece(val shapes: List<PreparedShape>, val motion: Motion?, val bounds: Rect) {
    /** The point the piece turns and grows around. */
    val pivot: Offset = motion?.let { Offset(it.px, it.py) } ?: bounds.topLeft

    /** The largest the piece ever gets, as a multiple of its drawn size; 1 when it only shrinks or keeps its size. */
    val reach: Float = when (motion?.kind) {
        Motion.Kind.SWAY -> 1f + kotlin.math.abs(motion.grow)
        Motion.Kind.LOOP -> 1f + kotlin.math.abs(motion.grow) / 2
        null -> 1f
    }
}

private fun piecesOf(shapes: List<PreparedShape>): List<Piece> {
    val canvas = Rect(0f, 0f, ILLUSTRATION_WIDTH, ILLUSTRATION_HEIGHT)
    val pieces = ArrayList<Piece>()
    val still = ArrayList<PreparedShape>()
    fun closeRun() {
        if (still.isEmpty()) return
        // What stands still is never seen outside the picture, so its layer need not reach past the edge.
        val bounds = still.map { it.bounds }.reduce { all, next ->
            Rect(minOf(all.left, next.left), minOf(all.top, next.top), maxOf(all.right, next.right), maxOf(all.bottom, next.bottom))
        }.intersect(canvas)
        if (bounds.width > 0f && bounds.height > 0f) {
            pieces += Piece(still.toList(), null, bounds)
        }
        still.clear()
    }
    for (shape in shapes) {
        if (shape.motion == null) {
            still += shape
        } else {
            closeRun()
            pieces += Piece(listOf(shape), shape.motion, shape.bounds)
        }
    }
    closeRun()
    return pieces
}

private const val ILLUSTRATION_WIDTH = 120f
private const val ILLUSTRATION_HEIGHT = 80f

/** Left over for the wait until the display's next frame, so a picture is never a whole frame late. */
private const val FRAME_WAIT_MILLIS = 6L

/** The pace when nothing on screen moves quickly: what [framesPerSecondFor] gives a picture that only drifts. */
private val CALM_FRAMES_PER_SECOND = framesPerSecondFor(emptyList())
private const val NANOS_PER_SECOND = 1_000_000_000L
private const val NANOS_PER_MILLI = 1_000_000L

/** Canvas units added around an outline so its soft edge is not cut off by its layer. */
private const val EDGE_MARGIN = 1f

/** A layer may be at most this many times the picture's own area, and this many pixels on a side. */
private const val MAX_LAYER_AREA = 2f
private const val MAX_LAYER_SIDE = 2048

private fun Ink.resolve(palette: List<Color>): Color {
    val base = if (paletteIndex >= 0) {
        palette[paletteIndex % palette.size]
    } else {
        Color(red = (rgb shr 16) and 0xFF, green = (rgb shr 8) and 0xFF, blue = rgb and 0xFF)
    }
    return base.copy(alpha = alpha.coerceIn(0f, 1f))
}

private fun List<VectorCommand>.toPath(): Path {
    val path = Path()
    for (command in this) {
        when (command) {
            is VectorCommand.MoveTo -> path.moveTo(command.x, command.y)
            is VectorCommand.LineTo -> path.lineTo(command.x, command.y)
            is VectorCommand.QuadTo -> path.quadraticTo(command.cx, command.cy, command.x, command.y)
            is VectorCommand.CubicTo ->
                path.cubicTo(command.c1x, command.c1y, command.c2x, command.c2y, command.x, command.y)
            VectorCommand.Close -> path.close()
        }
    }
    return path
}
