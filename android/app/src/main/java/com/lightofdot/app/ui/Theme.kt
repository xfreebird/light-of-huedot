package com.lightofdot.app.ui

import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.ReadOnlyComposable
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.graphics.Color
import com.lightofdot.app.core.Rgb
import com.lightofdot.app.core.ThemePalette

/** One appearance's colours, ready to draw with. The numbers are in [ThemePalette]. */
class DotScheme(val palette: ThemePalette, val dark: Boolean) {
    val background = palette.background.toColor()
    val surface = palette.surface.toColor()
    val surfaceHigh = palette.surfaceHigh.toColor()
    val stage = palette.stage.toColor()
    val accent = palette.accent.toColor()
    val onAccent = palette.onAccent.toColor()
    val text = palette.text.toColor()
    val textDim = text.copy(alpha = palette.textDimAlpha.toFloat())
    val danger = palette.danger.toColor()
    val warning = palette.warning.toColor()
    val outline = palette.outline.toColor()
    val quietButton = palette.quietButton.toColor()
    val onQuietButton = palette.onQuietButton.toColor()

    companion object {
        val Dark = DotScheme(ThemePalette.Dark, dark = true)
        val Light = DotScheme(ThemePalette.Light, dark = false)
    }
}

private val LocalDotScheme = staticCompositionLocalOf { DotScheme.Dark }

/**
 * The app's colours. Each follows the appearance in use: the device's, or the one chosen in Settings.
 * Inside [OnStage] they are the dark ones whatever the page looks like.
 */
object DotColors {
    val Background: Color @Composable @ReadOnlyComposable get() = LocalDotScheme.current.background
    val Surface: Color @Composable @ReadOnlyComposable get() = LocalDotScheme.current.surface
    val SurfaceHigh: Color @Composable @ReadOnlyComposable get() = LocalDotScheme.current.surfaceHigh
    val Stage: Color @Composable @ReadOnlyComposable get() = LocalDotScheme.current.stage
    val Accent: Color @Composable @ReadOnlyComposable get() = LocalDotScheme.current.accent
    val OnAccent: Color @Composable @ReadOnlyComposable get() = LocalDotScheme.current.onAccent
    val Text: Color @Composable @ReadOnlyComposable get() = LocalDotScheme.current.text
    val TextDim: Color @Composable @ReadOnlyComposable get() = LocalDotScheme.current.textDim
    val Danger: Color @Composable @ReadOnlyComposable get() = LocalDotScheme.current.danger
    val Warning: Color @Composable @ReadOnlyComposable get() = LocalDotScheme.current.warning
    val Outline: Color @Composable @ReadOnlyComposable get() = LocalDotScheme.current.outline
    val QuietButton: Color @Composable @ReadOnlyComposable get() = LocalDotScheme.current.quietButton
    val OnQuietButton: Color @Composable @ReadOnlyComposable get() = LocalDotScheme.current.onQuietButton

    /** Whether the page is dark, which decides how the system draws what it lays over the page. */
    val IsDark: Boolean @Composable @ReadOnlyComposable get() = LocalDotScheme.current.dark

    /** A dot with no light in it: still visible, so the layout of the lights can be read. */
    val DotOff = Color(0xFF23273A)
}

@Composable
fun LightOfDotTheme(dark: Boolean, content: @Composable () -> Unit) {
    val scheme = if (dark) DotScheme.Dark else DotScheme.Light
    val colors = if (dark) {
        darkColorScheme(
            primary = scheme.accent,
            onPrimary = scheme.onAccent,
            secondary = scheme.accent,
            onSecondary = scheme.onAccent,
            tertiary = scheme.accent,
            onTertiary = scheme.onAccent,
            background = scheme.background,
            onBackground = scheme.text,
            surface = scheme.surface,
            onSurface = scheme.text,
            surfaceVariant = scheme.surfaceHigh,
            onSurfaceVariant = scheme.textDim,
            surfaceContainerLowest = scheme.background,
            surfaceContainerLow = scheme.surface,
            surfaceContainer = scheme.surface,
            surfaceContainerHigh = scheme.surfaceHigh,
            surfaceContainerHighest = scheme.surfaceHigh,
            outline = scheme.textDim,
            outlineVariant = scheme.surfaceHigh,
            error = scheme.danger,
        )
    } else {
        lightColorScheme(
            primary = scheme.accent,
            onPrimary = scheme.onAccent,
            secondary = scheme.accent,
            onSecondary = scheme.onAccent,
            tertiary = scheme.accent,
            onTertiary = scheme.onAccent,
            background = scheme.background,
            onBackground = scheme.text,
            surface = scheme.surface,
            onSurface = scheme.text,
            surfaceVariant = scheme.surfaceHigh,
            onSurfaceVariant = scheme.textDim,
            surfaceContainerLowest = scheme.surface,
            surfaceContainerLow = scheme.surface,
            surfaceContainer = scheme.surface,
            surfaceContainerHigh = scheme.surfaceHigh,
            surfaceContainerHighest = scheme.surfaceHigh,
            outline = scheme.textDim,
            outlineVariant = scheme.outline,
            error = scheme.danger,
        )
    }
    CompositionLocalProvider(LocalDotScheme provides scheme) {
        MaterialTheme(colorScheme = colors, content = content)
    }
}

/**
 * What is drawn on the stage. The stage is dark in both appearances, so what is written on it and the
 * buttons on it take the dark colours.
 */
@Composable
fun OnStage(content: @Composable () -> Unit) {
    LightOfDotTheme(dark = true, content = content)
}

fun Rgb.toColor(): Color = Color(
    red = r.toFloat().coerceIn(0f, 1f),
    green = g.toFloat().coerceIn(0f, 1f),
    blue = b.toFloat().coerceIn(0f, 1f),
)
