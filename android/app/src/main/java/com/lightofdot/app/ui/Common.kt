package com.lightofdot.app.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxScope
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Slider
import androidx.compose.material3.SliderDefaults
import androidx.compose.material3.SliderState
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.lightofdot.app.R
import com.lightofdot.app.l10n.L10n
import kotlin.math.floor
import kotlin.math.max

/**
 * How much room the app's window gives, by its width in dp: a phone, a small tablet or an unfolded phone, or a
 * large tablet. It comes from the window, not the device, so split-screen and resized windows adapt as well.
 */
enum class WidthClass { COMPACT, MEDIUM, EXPANDED }

/** A window narrower than this is laid out like a phone. */
const val MEDIUM_WIDTH_DP = 600f

/** From this width on, screens place two panes side by side. */
const val EXPANDED_WIDTH_DP = 840f

/** A window lower than this cannot keep headers and buttons fixed in place; they scroll with the content. */
val ShortWindowHeight = 480.dp

/** The widest a single column of content gets; in a wider window it is centred. */
val ContentMaxWidth = 640.dp

/** From this width on, the pane that shows the lights draws its dots larger. */
val RoomyPaneWidth = 560.dp

fun widthClassFor(widthDp: Float): WidthClass = when {
    widthDp < MEDIUM_WIDTH_DP -> WidthClass.COMPACT
    widthDp < EXPANDED_WIDTH_DP -> WidthClass.MEDIUM
    else -> WidthClass.EXPANDED
}

/**
 * How many show cards the home screen places side by side in a window [widthDp] wide: as many as fit at
 * 180 dp each, with the grid's 16 dp edges and 12 dp gaps, and never fewer than two.
 */
fun homeColumnsFor(widthDp: Float): Int = max(2, floor((widthDp - 32f + 12f) / (180f + 12f)).toInt())

/** Keeps a single column at a readable width and centres it; in a narrow window it fills the width as before. */
@Composable
fun CenteredContent(modifier: Modifier = Modifier, content: @Composable BoxScope.() -> Unit) {
    Box(modifier.fillMaxWidth(), contentAlignment = Alignment.TopCenter) {
        Box(Modifier.widthIn(max = ContentMaxWidth).fillMaxWidth(), content = content)
    }
}

/** The app's name next to its dot. */
@Composable
fun Wordmark(modifier: Modifier = Modifier, large: Boolean = false) {
    Row(modifier = modifier, verticalAlignment = Alignment.CenterVertically) {
        Dot(diameter = if (large) 34.dp else 24.dp, color = DotColors.Accent, level = 1f)
        Spacer(Modifier.width(if (large) 10.dp else 6.dp))
        Text(
            text = L10n.appName,
            style = if (large) MaterialTheme.typography.headlineMedium else MaterialTheme.typography.titleLarge,
            fontWeight = FontWeight.SemiBold,
            color = DotColors.Text,
        )
    }
}

/** A back button and a title, for screens opened on top of another, with room for one [action] at the end. */
@Composable
fun ScreenHeader(
    title: String,
    onBack: () -> Unit,
    modifier: Modifier = Modifier,
    action: (@Composable () -> Unit)? = null,
) {
    Row(
        modifier = modifier.fillMaxWidth().padding(start = 4.dp, end = 8.dp, top = 4.dp, bottom = 4.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        // The first control of a screen: the keyboard is on it when the screen opens.
        IconButton(onClick = onBack, modifier = Modifier.takesFocusWhenOpened()) {
            Icon(painter = painterResource(R.drawable.ic_back), contentDescription = L10n.commonBack, tint = DotColors.Text)
        }
        Text(
            text = title,
            style = MaterialTheme.typography.titleLarge,
            fontWeight = FontWeight.SemiBold,
            color = DotColors.Text,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
            modifier = Modifier.weight(1f).padding(end = 8.dp),
        )
        action?.invoke()
    }
}

/**
 * The app's slider: a plain track in the app's colours, with no dots in it. With [steps] the thumb still
 * moves from stop to stop.
 */
@Composable
fun DotSlider(
    value: Float,
    onValueChange: (Float) -> Unit,
    modifier: Modifier = Modifier,
    range: ClosedFloatingPointRange<Float> = 0f..1f,
    steps: Int = 0,
    onValueChangeFinished: (() -> Unit)? = null,
) {
    val colors = SliderDefaults.colors(
        thumbColor = DotColors.Accent,
        activeTrackColor = DotColors.Accent,
        inactiveTrackColor = DotColors.SurfaceHigh,
    )
    // The value belongs to whoever shows the slider; the state only carries it there and back.
    val state = remember(steps, range) { SliderState(value, steps, range) }
    state.value = value
    Slider(
        state = state,
        onValueChange = onValueChange,
        // The arrow keys move it, and the edge says that the keyboard is on it.
        modifier = modifier.focusEdge(RoundedCornerShape(14.dp)),
        onValueChangeFinished = onValueChangeFinished,
        colors = colors,
        // No dot at the end of the track and none for the stops: the bar and the thumb say it all.
        track = {
            SliderDefaults.Track(sliderState = it, colors = colors, drawStopIndicator = null, drawTick = { _, _ -> })
        },
    )
}

/** A rounded panel on the surface colour. */
@Composable
fun Panel(modifier: Modifier = Modifier, content: @Composable ColumnScope.() -> Unit) {
    Column(
        modifier = modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(20.dp))
            .background(DotColors.Surface)
            .padding(16.dp),
        content = content,
    )
}
