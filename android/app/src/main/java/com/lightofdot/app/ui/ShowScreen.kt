package com.lightofdot.app.ui

import android.content.Intent
import android.net.Uri
import android.provider.Settings
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import com.lightofdot.app.AppViewModel
import com.lightofdot.app.R
import com.lightofdot.app.core.DotColor
import com.lightofdot.app.l10n.L10n
import com.lightofdot.app.shows.DotState
import com.lightofdot.app.shows.DotVisual
import com.lightofdot.app.shows.ShowCatalog
import com.lightofdot.app.shows.ShowConfig
import com.lightofdot.app.shows.ShowEngine
import com.lightofdot.app.shows.ShowTuning
import kotlin.math.roundToInt

/**
 * One show: a live picture of the lights, its two controls, and play/stop. While the show is not playing the
 * dots run a silent preview, so the user sees what it does before it reaches the lights. The preview of a show
 * that follows sound plays a made-up tune: the microphone is opened only when the show itself plays.
 */
@Composable
fun ShowScreen(vm: AppViewModel, showId: String) {
    val config = vm.showFor(showId) ?: ShowCatalog.all.first()
    val playing = vm.activeShowId == config.id
    val count = vm.targetCount
    val groupAvailable = vm.groupAvailable
    val tuning = vm.tuningFor(config.id)
    val animationsOn = rememberAnimationsEnabled()

    // Keyed on the whole show, so a show changed in the editor gets a fresh preview.
    val preview = remember(config, count, groupAvailable) {
        if (count > 0) ShowEngine(config, count, groupAvailable) else null
    }
    SideEffect {
        preview?.speed = tuning.speed
        preview?.brightness = tuning.brightness
    }
    LaunchedEffect(preview, playing, animationsOn) {
        if (preview != null && !playing && animationsOn) preview.play()
    }

    val liveEngine = when {
        playing -> vm.activeEngine
        animationsOn -> preview
        else -> null
    }
    val liveDots = liveEngine?.dots?.collectAsState()?.value
    val stillDots = remember(config, count) { stillPreview(config, count) }
    val dots = liveDots ?: stillDots

    val stageDescription = if (playing) L10n.showIsPlayingOn(config.name, L10n.countLights(count)) else L10n.showPreviewOf(config.name)

    // What a show needs from the user is asked for when Play is pressed, never earlier. The show starts
    // whatever the answer about notifications is; a show that listens says what to do if it may not.
    val askFirst = rememberLauncherForActivityResult(ActivityResultContracts.RequestMultiplePermissions()) {
        vm.startShow(config)
    }
    val play = {
        val wanted = vm.permissionsToAskBeforePlaying(config)
        if (wanted.isEmpty()) vm.startShow(config) else askFirst.launch(wanted.toTypedArray())
    }
    // A launcher shortcut or an assistant opened this screen to play the show: the same as pressing Play.
    // Right after the app has started the lights are still being fetched, and the request waits for them.
    val ready = count > 0 || !vm.refreshing
    LaunchedEffect(vm.playRequest, config.id, ready) {
        if (ready && vm.takePlayRequest(config.id) && !playing) play()
    }

    // The layout follows the window, not the device, so split-screen and resized windows get the right one too.
    BoxWithConstraints(Modifier.fillMaxSize()) {
        if (widthClassFor(maxWidth.value) == WidthClass.EXPANDED) {
            // Wide window: the lights fill the left side, everything to read and set sits in a column beside them.
            Column(Modifier.fillMaxSize()) {
                ShowHeader(vm, config)
                Row(Modifier.weight(1f).fillMaxWidth()) {
                    BoxWithConstraints(
                        modifier = Modifier
                            .weight(1f)
                            .fillMaxHeight()
                            .padding(start = 20.dp, bottom = 20.dp)
                            .clip(RoundedCornerShape(28.dp))
                            .background(DotColors.Stage),
                    ) {
                        // Larger dots only where the pane has the room for them in both directions.
                        val dotScale = if (maxWidth >= RoomyPaneWidth && maxHeight >= ShortWindowHeight) 1.5f else 1f
                        // Scrolls only when there are more dots than a low window can show; otherwise centred.
                        Column(
                            modifier = Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(20.dp),
                            verticalArrangement = Arrangement.Center,
                            horizontalAlignment = Alignment.CenterHorizontally,
                        ) {
                            OnStage {
                                StageContent(
                                    count = count,
                                    dots = dots,
                                    description = stageDescription,
                                    scale = dotScale,
                                )
                            }
                        }
                    }
                    Column(Modifier.width(400.dp).fillMaxHeight().verticalScroll(rememberScrollState())) {
                        ShowDetails(
                            vm = vm,
                            config = config,
                            playing = playing,
                            count = count,
                            tuning = tuning,
                            onPlay = play,
                        )
                    }
                }
            }
        } else {
            Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState())) {
                ShowHeader(vm, config)
                CenteredContent {
                    Column {
                        Box(
                            modifier = Modifier
                                .fillMaxWidth()
                                .padding(horizontal = 20.dp)
                                .clip(RoundedCornerShape(28.dp))
                                .background(DotColors.Stage)
                                .heightIn(min = 240.dp)
                                .padding(20.dp),
                            contentAlignment = Alignment.Center,
                        ) {
                            OnStage {
                                StageContent(count = count, dots = dots, description = stageDescription, scale = 1f)
                            }
                        }
                        ShowDetails(
                            vm = vm,
                            config = config,
                            playing = playing,
                            count = count,
                            tuning = tuning,
                            onPlay = play,
                        )
                    }
                }
            }
        }
    }
}

@Composable
private fun ShowHeader(vm: AppViewModel, config: ShowConfig) {
    val context = LocalContext.current
    // Only a show the user made can be shared and edited; everyone has the built-in ones.
    val own = vm.customShows.firstOrNull { it.id == config.id }
    ScreenHeader(
        title = config.name,
        onBack = { vm.back() },
        action = if (own != null) {
            {
                IconButton(onClick = { shareShow(context, own) }) {
                    Icon(
                        painter = painterResource(R.drawable.ic_share),
                        contentDescription = L10n.shareAction,
                        tint = DotColors.Accent,
                    )
                }
                TextButton(onClick = { vm.openEditor(config.id) }) {
                    Icon(
                        painter = painterResource(R.drawable.ic_edit),
                        contentDescription = null,
                        modifier = Modifier.size(18.dp),
                    )
                    Spacer(Modifier.width(6.dp))
                    Text(L10n.commonEdit)
                }
            }
        } else {
            null
        },
    )
}

/** The dots, or a line saying there are no lights to show. */
@Composable
private fun StageContent(count: Int, dots: List<DotVisual>, description: String, scale: Float) {
    if (count == 0) {
        Text(
            text = L10n.showNoLights,
            style = MaterialTheme.typography.bodyMedium,
            color = DotColors.TextDim,
            textAlign = TextAlign.Center,
        )
    } else {
        DotField(dots = dots, modifier = Modifier.fillMaxWidth(), description = description, scale = scale)
    }
}

/** What the show is, its two controls, and play/stop. */
@Composable
private fun ShowDetails(
    vm: AppViewModel,
    config: ShowConfig,
    playing: Boolean,
    count: Int,
    tuning: ShowTuning,
    onPlay: () -> Unit,
) {
    Column(Modifier.padding(horizontal = 24.dp, vertical = 20.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            ShowIllustration(
                show = config,
                modifier = Modifier.width(96.dp).clip(RoundedCornerShape(12.dp)),
            )
            Spacer(Modifier.width(14.dp))
            Text(
                text = config.tagline,
                style = MaterialTheme.typography.titleMedium,
                fontWeight = FontWeight.SemiBold,
                color = DotColors.Accent,
                modifier = Modifier.weight(1f),
            )
        }
        Spacer(Modifier.height(12.dp))
        Text(text = config.description, style = MaterialTheme.typography.bodyLarge, color = DotColors.Text)

        if (config.intense) {
            Spacer(Modifier.height(14.dp))
            FlashNotice()
        }
        if (config.listens) {
            Spacer(Modifier.height(10.dp))
            Text(
                text = L10n.showListeningNote,
                style = MaterialTheme.typography.bodySmall,
                color = DotColors.TextDim,
            )
            if (vm.microphoneBlocked) {
                Spacer(Modifier.height(14.dp))
                MicrophoneNotice()
            }
        }

        Spacer(Modifier.height(20.dp))
        // A show that follows sound answers as fast as the lights allow; there is no pace to set.
        if (!config.listens) {
            LabeledSlider(
                label = L10n.commonSpeed,
                valueText = String.format(LocalConfiguration.current.locales[0], "%.2f×", tuning.speed),
                value = tuning.speed.toFloat(),
                range = ShowTuning.MIN_SPEED.toFloat()..ShowTuning.MAX_SPEED.toFloat(),
                onChange = { vm.setSpeed(config.id, it.toDouble()) },
                onFinished = { vm.saveTuning(config.id) },
            )
            Spacer(Modifier.height(8.dp))
        }
        LabeledSlider(
            label = L10n.commonBrightness,
            valueText = L10n.commonPercent((tuning.brightness * 100).roundToInt()),
            value = tuning.brightness.toFloat(),
            range = ShowTuning.MIN_BRIGHTNESS.toFloat()..ShowTuning.MAX_BRIGHTNESS.toFloat(),
            onChange = { vm.setBrightness(config.id, it.toDouble()) },
            onFinished = { vm.saveTuning(config.id) },
        )

        Spacer(Modifier.height(20.dp))
        Button(
            onClick = { if (playing) vm.stopShow() else onPlay() },
            enabled = playing || (count > 0 && !vm.starting),
            modifier = Modifier.fillMaxWidth().height(58.dp),
            colors = ButtonDefaults.buttonColors(
                containerColor = if (playing) DotColors.QuietButton else DotColors.Accent,
                contentColor = if (playing) DotColors.OnQuietButton else DotColors.OnAccent,
            ),
        ) {
            Icon(
                painter = painterResource(if (playing) R.drawable.ic_stop else R.drawable.ic_play),
                contentDescription = null,
            )
            Spacer(Modifier.width(8.dp))
            Text(
                text = when {
                    playing -> L10n.commonStop
                    vm.starting -> L10n.showStarting
                    else -> L10n.showPlay
                },
                style = MaterialTheme.typography.titleMedium,
                fontWeight = FontWeight.SemiBold,
            )
        }
        Spacer(Modifier.height(10.dp))
        Text(
            text = vm.targetLabel,
            style = MaterialTheme.typography.bodySmall,
            color = DotColors.TextDim,
            textAlign = TextAlign.Center,
            modifier = Modifier.fillMaxWidth(),
        )
        val problem = vm.errorMessage
        if (problem != null) {
            Spacer(Modifier.height(10.dp))
            Text(
                text = problem,
                style = MaterialTheme.typography.bodyMedium,
                color = DotColors.Danger,
                textAlign = TextAlign.Center,
                modifier = Modifier.fillMaxWidth(),
            )
        }
    }
}

@Composable
internal fun FlashNotice() {
    val shape = RoundedCornerShape(14.dp)
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .clip(shape)
            .background(DotColors.Warning.copy(alpha = 0.14f))
            .border(1.dp, DotColors.Warning.copy(alpha = 0.6f), shape)
            .padding(horizontal = 14.dp, vertical = 10.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Column {
            Text(
                text = L10n.showFlashesTitle,
                style = MaterialTheme.typography.labelLarge,
                fontWeight = FontWeight.SemiBold,
                color = DotColors.Warning,
            )
            Text(
                text = L10n.showFlashesDetail,
                style = MaterialTheme.typography.bodySmall,
                color = DotColors.TextDim,
            )
        }
    }
}

/** Why a show that listens did not start, and the way to the system setting that lets it. */
@Composable
private fun MicrophoneNotice() {
    val context = LocalContext.current
    val shape = RoundedCornerShape(14.dp)
    Column(
        modifier = Modifier
            .fillMaxWidth()
            .clip(shape)
            .border(1.dp, DotColors.Accent.copy(alpha = 0.6f), shape)
            .padding(horizontal = 14.dp, vertical = 10.dp),
    ) {
        Text(
            text = L10n.showMicrophoneNeededTitle,
            style = MaterialTheme.typography.labelLarge,
            fontWeight = FontWeight.SemiBold,
            color = DotColors.Accent,
        )
        Text(
            text = L10n.showMicrophoneNeededText,
            style = MaterialTheme.typography.bodySmall,
            color = DotColors.TextDim,
        )
        Spacer(Modifier.height(8.dp))
        OutlinedButton(
            onClick = {
                val app = Uri.fromParts("package", context.packageName, null)
                context.startActivity(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, app))
            },
        ) { Text(L10n.showMicrophoneOpenSettings) }
    }
}

@Composable
private fun LabeledSlider(
    label: String,
    valueText: String,
    value: Float,
    range: ClosedFloatingPointRange<Float>,
    onChange: (Float) -> Unit,
    onFinished: () -> Unit,
) {
    Column(Modifier.fillMaxWidth()) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text(
                text = label,
                style = MaterialTheme.typography.labelLarge,
                color = DotColors.Text,
                modifier = Modifier.weight(1f),
            )
            Text(text = valueText, style = MaterialTheme.typography.labelLarge, color = DotColors.TextDim)
        }
        DotSlider(
            value = value.coerceIn(range.start, range.endInclusive),
            onValueChange = onChange,
            range = range,
            onValueChangeFinished = onFinished,
            modifier = Modifier.fillMaxWidth().semantics { contentDescription = label },
        )
    }
}

/** The dots as a still picture of the show's colours, for when the system has animations turned off. */
private fun stillPreview(config: ShowConfig, count: Int): List<DotVisual> = List(count) { index ->
    DotVisual(DotState(DotColor.samplePalette(config.palette, index.toDouble() / count), 0.8), 0)
}

/** False when the user has switched animations off system-wide. */
@Composable
internal fun rememberAnimationsEnabled(): Boolean {
    val context = LocalContext.current
    return remember(context) {
        Settings.Global.getFloat(context.contentResolver, Settings.Global.ANIMATOR_DURATION_SCALE, 1f) != 0f
    }
}
