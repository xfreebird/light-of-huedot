package com.lightofdot.app.ui

import android.content.Context
import android.content.Intent
import android.media.MediaRouter2
import android.net.Uri
import android.os.Build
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
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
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
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.lightofdot.app.AppViewModel
import com.lightofdot.app.R
import com.lightofdot.app.core.DotColor
import com.lightofdot.app.l10n.L10n
import com.lightofdot.app.playback.PlaceSession
import com.lightofdot.app.playback.AwaitedSound
import com.lightofdot.app.playback.ShowSoundInfo
import com.lightofdot.app.shows.DotState
import com.lightofdot.app.shows.DotVisual
import com.lightofdot.app.shows.ShowCatalog
import com.lightofdot.app.shows.ShowConfig
import com.lightofdot.app.shows.ShowEngine
import com.lightofdot.app.shows.ShowTuning
import kotlin.math.roundToInt

/**
 * One show: a live picture of the lights, its two controls, its sound, and play/stop. While the show is not
 * playing the dots run a silent preview, so the user sees what it does before it reaches the lights. The
 * preview of a show that follows sound plays a made-up tune: the microphone is opened only when the show
 * itself plays.
 *
 * The screen acts on the current place: Play starts the show there, and it shows as playing when it plays
 * there. The show may be playing in other places as well, which a line under the button says.
 */
@Composable
fun ShowScreen(vm: AppViewModel, showId: String) {
    val config = vm.showFor(showId) ?: ShowCatalog.all.first()
    // The show of the current place, when it is this one.
    val session = vm.sessionHere?.takeIf { it.config.id == config.id }
    // Or the bridge carries it on here by itself, which counts as playing.
    val carriedHere = vm.carriedIn(vm.currentPlace?.key)?.takeIf { it.showId == config.id }
    val playing = session != null || carriedHere != null
    var choosingPlace by rememberSaveable { mutableStateOf(false) }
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
    // While the bridge carries the show on, the app does not know what each light is doing: the picture is
    // the show's preview, as when nothing plays.
    val played = session != null
    LaunchedEffect(preview, played, animationsOn) {
        if (preview != null && !played && animationsOn) preview.play()
    }

    val liveEngine = when {
        session != null -> session.engine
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
    // A launcher shortcut or an assistant opened this screen to play the show: the same as pressing Play,
    // in the place the request names if it names one. Right after the app has started the lights are still
    // being fetched, and the request waits for them.
    val ready = vm.playRequestIsReady
    LaunchedEffect(vm.playRequest, config.id, ready) {
        if (ready && vm.takePlayRequest(config.id) && vm.sessionHere?.config?.id != config.id) play()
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
                            session = session,
                            carried = carriedHere != null,
                            count = count,
                            tuning = tuning,
                            onPlay = play,
                            onChoosePlace = { choosingPlace = true },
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
                            session = session,
                            carried = carriedHere != null,
                            count = count,
                            tuning = tuning,
                            onPlay = play,
                            onChoosePlace = { choosingPlace = true },
                        )
                    }
                }
            }
        }
    }

    if (choosingPlace) PlaceSheet(vm = vm, onDismiss = { choosingPlace = false })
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

/** What the show is, its two controls, its sound, and play/stop. */
@Composable
private fun ShowDetails(
    vm: AppViewModel,
    config: ShowConfig,
    session: PlaceSession?,
    /** The bridge carries the show on in the current place by itself. It counts as playing. */
    carried: Boolean,
    count: Int,
    tuning: ShowTuning,
    onPlay: () -> Unit,
    onChoosePlace: () -> Unit,
) {
    val playing = session != null || carried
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

        // A show that follows sound has none of its own: it would hear itself.
        if (!config.listens) {
            Spacer(Modifier.height(16.dp))
            SoundSection(vm = vm, config = config)
        }

        Spacer(Modifier.height(20.dp))
        if (session?.pausedByUser == true) {
            // Paused from the controls of its sound, on the lock screen or a headset. Here it carries on.
            OutlinedButton(
                onClick = { vm.carryOn(session.place.key) },
                modifier = Modifier.fillMaxWidth().height(52.dp),
            ) {
                Icon(painter = painterResource(R.drawable.ic_play), contentDescription = null)
                Spacer(Modifier.width(8.dp))
                Text(L10n.commonTwoParts(L10n.commonPaused, L10n.showCarryOn))
            }
            Spacer(Modifier.height(10.dp))
        }
        if (carried) {
            Text(
                text = L10n.carriedNote,
                style = MaterialTheme.typography.bodyMedium,
                color = DotColors.TextDim,
                textAlign = TextAlign.Center,
                modifier = Modifier.fillMaxWidth(),
            )
            Spacer(Modifier.height(10.dp))
        }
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
        // Where Play plays it. With more than one place this opens the place picker.
        Box(Modifier.fillMaxWidth(), contentAlignment = Alignment.Center) {
            PlaceChip(vm = vm, onChoose = onChoosePlace)
        }
        // The same show can be playing in other places too; the home screen is where those are stopped.
        val here = vm.currentPlace?.key
        val elsewhere = vm.sessions.filter { it.config.id == config.id && it.place.key != here }.map { vm.nameOf(it.place) } +
            vm.carried.filter { it.showId == config.id && it.key != here }.map { it.placeName }
        if (elsewhere.isNotEmpty()) {
            Spacer(Modifier.height(8.dp))
            Text(
                text = L10n.commonTwoParts(L10n.commonPlaying, elsewhere.joinToString()),
                style = MaterialTheme.typography.bodySmall,
                color = DotColors.TextDim,
                textAlign = TextAlign.Center,
                modifier = Modifier.fillMaxWidth(),
            )
        }
        val problem = vm.trouble?.message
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

/**
 * The sound of the show (spec/show-sound.md). A built-in show comes with one, which can be switched off, or
 * given up for a file of the person's own and taken back. A show of the person's own has the audio file
 * they pick, or, when it came from the community gallery with a sound, the one fetched for it. The system's
 * own picker is what chooses a file, so the app asks for no access to storage.
 */
@Composable
private fun SoundSection(vm: AppViewModel, config: ShowConfig) {
    val context = LocalContext.current
    val setting = vm.soundSetting(config.id)
    val pick = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { picked ->
        if (picked != null) vm.addSound(config.id, picked)
    }
    val choose = { pick.launch(SOUND_TYPES) }

    if (!setting.has) {
        val awaited = vm.awaitedSounds[config.id]
        if (awaited != null) {
            AwaitedSoundCard(vm, config.id, awaited)
            Spacer(Modifier.height(10.dp))
        }
        OutlinedButton(onClick = choose, enabled = !vm.addingSound, modifier = Modifier.fillMaxWidth()) {
            Icon(painter = painterResource(R.drawable.ic_add), contentDescription = null, modifier = Modifier.size(18.dp))
            Spacer(Modifier.width(8.dp))
            Text(L10n.showSoundAdd)
        }
        Spacer(Modifier.height(6.dp))
        Text(text = L10n.showSoundHint, style = MaterialTheme.typography.bodySmall, color = DotColors.TextDim)
        return
    }

    val own = setting.own
    val cameWithApp = setting.cameWithApp != null
    val shape = RoundedCornerShape(14.dp)
    Column(
        modifier = Modifier
            .fillMaxWidth()
            .clip(shape)
            .background(DotColors.Surface)
            .padding(start = 14.dp, top = 6.dp, end = 4.dp, bottom = 10.dp),
    ) {
        // One row for the sound and what can be done with it, so that Play stays on the screen under it.
        Row(verticalAlignment = Alignment.CenterVertically) {
            Column(Modifier.weight(1f)) {
                if (cameWithApp) {
                    // A built-in show always has a sound: what leads is its switch, at the end of this row,
                    // and under its words is which sound it is. That keeps the card as high as it was.
                    Text(text = L10n.showSoundOn, style = MaterialTheme.typography.labelLarge, color = DotColors.Text)
                    Text(
                        text = own?.name ?: L10n.showSoundCameWithApp,
                        style = MaterialTheme.typography.bodySmall,
                        color = DotColors.TextDim,
                        maxLines = if (own != null) 1 else 2,
                        overflow = if (own != null) TextOverflow.MiddleEllipsis else TextOverflow.Ellipsis,
                    )
                } else {
                    Text(text = L10n.showSoundTitle, style = MaterialTheme.typography.labelSmall, color = DotColors.TextDim)
                    Text(
                        text = own?.name.orEmpty(),
                        style = MaterialTheme.typography.labelLarge,
                        color = DotColors.Text,
                        maxLines = 1,
                        overflow = TextOverflow.MiddleEllipsis,
                    )
                }
            }
            val heard = vm.soundIsOf(config.id) && !vm.soundState.takenOver
            if (heard && Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
                // The system's own choice of speakers and headphones, the one the notification has too.
                SoundAction(R.drawable.ic_speaker, L10n.showSoundSpeakers) { chooseSpeakers(context) }
            }
            SoundAction(
                icon = R.drawable.ic_folder,
                label = if (own != null) L10n.showSoundReplace else L10n.showSoundUseOwn,
                enabled = !vm.addingSound,
                onClick = choose,
            )
            when {
                own == null -> Unit
                // Deletes the person's copy, and the show has the sound it came with again.
                cameWithApp -> SoundAction(R.drawable.ic_undo, L10n.showSoundBackToOwn, enabled = !vm.addingSound) {
                    vm.removeSound(config.id)
                }
                else -> SoundAction(R.drawable.ic_delete, L10n.showSoundRemove, enabled = !vm.addingSound) {
                    vm.removeSound(config.id)
                }
            }
            if (cameWithApp) {
                Switch(
                    checked = !setting.off,
                    onCheckedChange = { vm.setSoundOn(config.id, it) },
                    modifier = Modifier.padding(start = 4.dp, end = 10.dp).semantics { contentDescription = L10n.showSoundOn },
                )
            }
        }
        Column(Modifier.padding(end = 10.dp)) {
            when {
                config.id in vm.missingSounds -> {
                    // The copy is gone, as after the device's backup was restored. The show plays without it.
                    Text(
                        text = if (cameWithApp && own != null) L10n.showSoundMissingOwn else L10n.showSoundMissing,
                        style = MaterialTheme.typography.bodySmall,
                        color = DotColors.Warning,
                    )
                }
                setting.off -> Unit
                else -> {
                    LabeledSlider(
                        label = L10n.showSoundVolume,
                        valueText = L10n.commonPercent((setting.volume * 100).roundToInt()),
                        value = setting.volume.toFloat(),
                        range = ShowSoundInfo.MIN_VOLUME.toFloat()..ShowSoundInfo.MAX_VOLUME.toFloat(),
                        onChange = { vm.setSoundVolume(config.id, it.toDouble()) },
                        onFinished = { vm.saveSoundVolume(config.id) },
                    )
                    if (!vm.playSounds) {
                        Text(text = L10n.showSoundAllOff, style = MaterialTheme.typography.bodySmall, color = DotColors.TextDim)
                    } else if (vm.soundIsOf(config.id) && vm.soundState.takenOver) {
                        Text(text = L10n.showSoundTakenOver, style = MaterialTheme.typography.bodySmall, color = DotColors.TextDim)
                        // Moved left by the button's own inner margin, so that its words line up with the text.
                        TextButton(onClick = { vm.playSoundAgain() }, modifier = Modifier.offset(x = (-12).dp)) {
                            Text(L10n.showSoundPlayAgain)
                        }
                    }
                }
            }
        }
    }
}

/**
 * The sound a community show comes with is on its way from the website, or could not be fetched
 * (spec/community-sound.md, section 4). The show can be played meanwhile. When it could not be fetched, the
 * person tries again or leaves it; until then this stays.
 */
@Composable
private fun AwaitedSoundCard(vm: AppViewModel, showId: String, awaited: AwaitedSound) {
    Column(
        modifier = Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(14.dp))
            .background(DotColors.Surface)
            .padding(start = 14.dp, top = 10.dp, end = 6.dp, bottom = if (awaited.fetching) 10.dp else 2.dp),
    ) {
        if (awaited.fetching) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                CircularProgressIndicator(modifier = Modifier.size(16.dp), strokeWidth = 2.dp, color = DotColors.Accent)
                Spacer(Modifier.width(10.dp))
                Text(text = L10n.showSoundFetching, style = MaterialTheme.typography.bodyMedium, color = DotColors.Text)
            }
        } else {
            Text(text = L10n.showSoundFetchFailed, style = MaterialTheme.typography.bodyMedium, color = DotColors.Warning)
            Row(Modifier.offset(x = (-12).dp)) {
                TextButton(onClick = { vm.fetchSoundAgain(showId) }) { Text(L10n.showSoundFetchAgain) }
                TextButton(onClick = { vm.leaveSound(showId) }) { Text(L10n.showSoundFetchLeave) }
            }
        }
    }
}

/** One of the small buttons beside a show's sound. Its [label] is what a screen reader says. */
@Composable
private fun SoundAction(icon: Int, label: String, enabled: Boolean = true, onClick: () -> Unit) {
    IconButton(onClick = onClick, enabled = enabled) {
        Icon(
            painter = painterResource(icon),
            contentDescription = label,
            tint = if (enabled) DotColors.Accent else DotColors.TextDim,
            modifier = Modifier.size(22.dp),
        )
    }
}

/** What the picker offers: audio. Ogg files are often filed under "application". */
private val SOUND_TYPES = arrayOf("audio/*", "application/ogg")

/** Opens the system's panel for choosing where sound plays. Before Android 14 only the notification has it. */
private fun chooseSpeakers(context: Context) {
    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
        MediaRouter2.getInstance(context).showSystemOutputSwitcher()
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
