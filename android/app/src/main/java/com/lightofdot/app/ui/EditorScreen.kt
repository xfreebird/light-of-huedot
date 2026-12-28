package com.lightofdot.app.ui

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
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
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.lerp
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import com.lightofdot.app.AppViewModel
import com.lightofdot.app.R
import com.lightofdot.app.core.DotColor
import com.lightofdot.app.l10n.L10n
import com.lightofdot.app.shows.CustomShow
import com.lightofdot.app.shows.DotState
import com.lightofdot.app.shows.DotVisual
import com.lightofdot.app.shows.ShowEngine
import com.lightofdot.app.shows.StepColor
import com.lightofdot.app.shows.TimelineStep
import com.lightofdot.app.shows.formatDuration
import kotlin.math.abs
import kotlin.math.roundToInt

/** The lengths a step can have, in seconds. The Length slider moves through these. */
internal val STEP_LENGTHS_SECONDS = listOf(
    0.3, 0.5, 0.75, 1.0, 1.5, 2.0, 3.0, 4.0, 5.0, 6.0, 8.0, 10.0, 15.0, 20.0, 30.0, 45.0, 60.0,
)

/** The fade slider moves in twentieths of the step's length. */
private const val FADE_PARTS = 20

private class Swatch(val name: String, val hue: Double, val saturation: Double)

private val SWATCHES = listOf(
    Swatch(L10n.colourWarmWhite, 0.09, 0.25),
    Swatch(L10n.colourAmber, 0.09, 0.8),
    Swatch(L10n.colourOrange, 0.06, 1.0),
    Swatch(L10n.colourRed, 0.0, 1.0),
    Swatch(L10n.colourRose, 0.95, 0.6),
    Swatch(L10n.colourMagenta, 0.86, 0.9),
    Swatch(L10n.colourViolet, 0.75, 0.75),
    Swatch(L10n.colourBlue, 0.63, 0.9),
    Swatch(L10n.colourCyan, 0.52, 0.8),
    Swatch(L10n.colourTeal, 0.46, 0.8),
    Swatch(L10n.colourGreen, 0.36, 0.85),
    Swatch(L10n.colourLime, 0.22, 0.8),
)

/**
 * Where the user builds a show of their own: a row of steps along a timeline, and for the chosen step how
 * long it lasts, how slowly the lights glide into it, and which colours they take. The dots at the top show
 * the chosen step, or the whole show when Preview is pressed. Nothing reaches the lights from here.
 */
@Composable
fun EditorScreen(vm: AppViewModel) {
    val draft = vm.editorDraft
    if (draft == null || draft.steps.isEmpty() || draft.steps.any { it.colors.isEmpty() }) {
        // No sound show to edit: repair it if there is one, otherwise leave.
        LaunchedEffect(draft) { if (draft == null) vm.back() else vm.updateDraft(draft.sanitized()) }
        return
    }

    var stepIndex by rememberSaveable { mutableIntStateOf(0) }
    var colorIndex by rememberSaveable { mutableIntStateOf(0) }
    var previewing by remember { mutableStateOf(false) }
    var confirmDiscard by rememberSaveable { mutableStateOf(false) }
    var confirmDelete by rememberSaveable { mutableStateOf(false) }

    val selectedStep = stepIndex.coerceIn(0, draft.steps.lastIndex)
    val step = draft.steps[selectedStep]
    val selectedColor = colorIndex.coerceIn(0, step.colors.lastIndex)
    val color = step.colors[selectedColor]
    val count = if (vm.targetCount > 0) vm.targetCount else AppViewModel.DEMO_DOTS
    val groupAvailable = vm.groupAvailable
    val animationsOn = rememberAnimationsEnabled()

    // Every change goes through here, so a running preview never shows an older version of the show.
    val edit: (CustomShow) -> Unit = { changed ->
        if (changed != draft) {
            previewing = false
            vm.updateDraft(changed)
        }
    }
    val editStep: (TimelineStep) -> Unit = { changed -> edit(draft.withStep(selectedStep, changed)) }
    val editColor: (StepColor) -> Unit = { changed ->
        editStep(step.copy(colors = step.colors.toMutableList().also { it[selectedColor] = changed }))
    }
    val duplicateStep: () -> Unit = {
        if (draft.steps.size < CustomShow.MAX_STEPS) {
            edit(draft.duplicatingStep(selectedStep))
            stepIndex = selectedStep + 1
        }
    }
    val addStep: () -> Unit = {
        if (draft.steps.size < CustomShow.MAX_STEPS) {
            edit(draft.appendingCopyOfStep(selectedStep))
            stepIndex = draft.steps.size
        }
    }
    val close: () -> Unit = { if (vm.editorHasChanges) confirmDiscard = true else vm.back() }
    val context = LocalContext.current

    BackHandler { close() }

    val engine = remember(previewing, animationsOn, draft, count, groupAvailable) {
        if (previewing && animationsOn) ShowEngine(draft.toConfig(), count, groupAvailable) else null
    }
    LaunchedEffect(engine) { engine?.play() }
    val liveDots = engine?.dots?.collectAsState()?.value
    val playingStep = engine?.frame?.collectAsState()?.value?.let { it % draft.steps.size }
    val stillDots = remember(step, count) {
        List(count) { index ->
            val shown = step.colors[index % step.colors.size]
            DotVisual(DotState(shown.rgb, shown.brightness), 300)
        }
    }
    val showingPreview = engine != null

    val header: @Composable () -> Unit = {
        ScreenHeader(
            title = if (vm.editorIsNew) L10n.homeNewShow else L10n.editorEditShow,
            onBack = close,
            action = {
                // Shares the show as it stands here, saved or not.
                IconButton(onClick = { shareShow(context, draft) }) {
                    Icon(
                        painter = painterResource(R.drawable.ic_share),
                        contentDescription = L10n.shareAction,
                        tint = DotColors.Accent,
                    )
                }
                TextButton(onClick = { vm.saveDraft() }, enabled = draft.name.isNotBlank()) { Text(L10n.commonSave) }
            },
        )
    }
    // The name, the dots and the timeline: what the show is. With room to spare the dots are drawn larger.
    val showPart: @Composable (Boolean) -> Unit = { roomy ->
        OutlinedTextField(
            value = draft.name,
            onValueChange = { edit(draft.copy(name = CustomShow.cutName(it))) },
            label = { Text(L10n.commonName) },
            singleLine = true,
            modifier = Modifier.fillMaxWidth(),
        )

        Stage(
            dots = liveDots ?: stillDots,
            description = if (showingPreview) {
                L10n.editorPreviewOfShow
            } else {
                L10n.editorStepAsItWillLook(selectedStep + 1, draft.steps.size)
            },
            caption = if (showingPreview) L10n.editorPreviewing else L10n.editorStepOf(selectedStep + 1, draft.steps.size),
            previewing = showingPreview,
            canPreview = animationsOn,
            onToggle = { previewing = !showingPreview },
            roomy = roomy,
        )

        Timeline(
            show = draft,
            selected = selectedStep,
            playing = playingStep,
            onSelect = { stepIndex = it },
            onAdd = addStep,
        )

        StepActions(
            canDuplicate = draft.steps.size < CustomShow.MAX_STEPS,
            canMoveEarlier = selectedStep > 0,
            canMoveLater = selectedStep < draft.steps.lastIndex,
            canDelete = draft.steps.size > 1,
            onDuplicate = duplicateStep,
            onMoveEarlier = {
                edit(draft.movingStep(selectedStep, -1))
                stepIndex = selectedStep - 1
            },
            onMoveLater = {
                edit(draft.movingStep(selectedStep, 1))
                stepIndex = selectedStep + 1
            },
            onDelete = {
                edit(draft.removingStep(selectedStep))
                stepIndex = selectedStep.coerceAtMost(draft.steps.lastIndex - 1).coerceAtLeast(0)
            },
        )
    }
    // The chosen step's timing and colours: what is being changed.
    val stepPart: @Composable () -> Unit = {
        TimingPanel(step = step, count = count, groupAvailable = groupAvailable, onChange = editStep)

        ColoursPanel(
            step = step,
            selected = selectedColor,
            onSelect = { colorIndex = it },
            onAdd = {
                if (step.colors.size < CustomShow.MAX_COLORS) {
                    editStep(step.copy(colors = step.colors.toMutableList().also { it.add(selectedColor + 1, color) }))
                    colorIndex = selectedColor + 1
                }
            },
            onRemove = {
                if (step.colors.size > 1) {
                    editStep(step.copy(colors = step.colors.toMutableList().also { it.removeAt(selectedColor) }))
                    colorIndex = selectedColor.coerceAtMost(step.colors.lastIndex - 1).coerceAtLeast(0)
                }
            },
        )

        ColourEditor(color = color, number = selectedColor + 1, onChange = editColor)

        if (!vm.editorIsNew) {
            OutlinedButton(
                onClick = { confirmDelete = true },
                modifier = Modifier.fillMaxWidth().height(52.dp),
            ) { Text(L10n.editorDeleteShow, color = DotColors.Danger) }
        }
    }

    // The layout follows the window, not the device, so split-screen and resized windows get the right one too.
    BoxWithConstraints(Modifier.fillMaxSize()) {
        if (widthClassFor(maxWidth.value) == WidthClass.EXPANDED) {
            // What is left for the show once the step's pane, the gap and the edges are taken.
            val roomy = maxWidth - 420.dp - 48.dp >= RoomyPaneWidth
            // Wide window: the show stays in view on the left while the chosen step is edited on the right.
            Column(Modifier.fillMaxSize()) {
                header()
                Row(
                    modifier = Modifier.weight(1f).fillMaxWidth().padding(horizontal = 16.dp),
                    horizontalArrangement = Arrangement.spacedBy(16.dp),
                ) {
                    Column(
                        modifier = Modifier
                            .weight(1f)
                            .fillMaxHeight()
                            .verticalScroll(rememberScrollState())
                            .padding(top = 8.dp, bottom = 20.dp),
                        verticalArrangement = Arrangement.spacedBy(14.dp),
                    ) { showPart(roomy) }
                    Column(
                        modifier = Modifier
                            .width(420.dp)
                            .fillMaxHeight()
                            .verticalScroll(rememberScrollState())
                            .padding(top = 8.dp, bottom = 20.dp),
                        verticalArrangement = Arrangement.spacedBy(14.dp),
                    ) { stepPart() }
                }
            }
        } else {
            Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState())) {
                header()
                CenteredContent {
                    Column(
                        modifier = Modifier.padding(horizontal = 16.dp, vertical = 8.dp),
                        verticalArrangement = Arrangement.spacedBy(14.dp),
                    ) {
                        showPart(false)
                        stepPart()
                        Spacer(Modifier.height(12.dp))
                    }
                }
            }
        }
    }

    if (confirmDiscard) {
        AlertDialog(
            onDismissRequest = { confirmDiscard = false },
            containerColor = DotColors.Surface,
            title = { Text(L10n.editorDiscardTitle) },
            text = { Text(L10n.editorDiscardMessage) },
            confirmButton = {
                TextButton(
                    onClick = {
                        confirmDiscard = false
                        vm.back()
                    },
                ) { Text(L10n.editorDiscard, color = DotColors.Danger) }
            },
            dismissButton = {
                TextButton(onClick = { confirmDiscard = false }, modifier = Modifier.focusedWhenAsked()) { Text(L10n.editorKeepEditing) }
            },
        )
    }

    if (confirmDelete) {
        AlertDialog(
            onDismissRequest = { confirmDelete = false },
            containerColor = DotColors.Surface,
            title = { Text(L10n.editorDeleteTitle) },
            text = { Text(L10n.editorDeleteMessage(draft.name)) },
            confirmButton = {
                TextButton(
                    onClick = {
                        confirmDelete = false
                        vm.deleteDraft()
                    },
                ) { Text(L10n.commonDelete, color = DotColors.Danger) }
            },
            dismissButton = {
                TextButton(onClick = { confirmDelete = false }, modifier = Modifier.focusedWhenAsked()) { Text(L10n.commonCancel) }
            },
        )
    }
}

/** The dots: the chosen step standing still, or the show playing. */
@Composable
private fun Stage(
    dots: List<DotVisual>,
    description: String,
    caption: String,
    previewing: Boolean,
    canPreview: Boolean,
    onToggle: () -> Unit,
    roomy: Boolean = false,
) {
    Column(
        modifier = Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(28.dp))
            .background(DotColors.Stage)
            .padding(16.dp),
    ) {
        // The stage is dark in both appearances; what is on it takes the dark colours.
        OnStage {
            Box(
                modifier = Modifier.fillMaxWidth().heightIn(min = if (roomy) 300.dp else 180.dp),
                contentAlignment = Alignment.Center,
            ) {
                DotField(
                    dots = dots,
                    modifier = Modifier.fillMaxWidth(),
                    description = description,
                    scale = if (roomy) 1.5f else 1f,
                )
            }
            Spacer(Modifier.height(8.dp))
            Row(verticalAlignment = Alignment.CenterVertically, modifier = Modifier.heightIn(min = 48.dp)) {
                Text(
                    text = caption,
                    style = MaterialTheme.typography.labelLarge,
                    color = DotColors.TextDim,
                    modifier = Modifier.weight(1f),
                )
                if (canPreview) {
                    OutlinedButton(onClick = onToggle) {
                        Icon(
                            painter = painterResource(if (previewing) R.drawable.ic_stop else R.drawable.ic_play),
                            contentDescription = null,
                            modifier = Modifier.size(18.dp),
                        )
                        Spacer(Modifier.width(6.dp))
                        Text(if (previewing) L10n.editorStopPreview else L10n.commonPreview)
                    }
                }
            }
        }
    }
}

/**
 * The steps side by side, each as wide as it is long in time. The block after the last one adds a step at the
 * end, starting as a copy of the chosen one.
 */
@Composable
private fun Timeline(
    show: CustomShow,
    selected: Int,
    playing: Int?,
    onSelect: (Int) -> Unit,
    onAdd: () -> Unit,
) {
    val scroll = rememberScrollState()
    // A step added at the end becomes the chosen one: follow it once the row has grown.
    LaunchedEffect(show.steps.size) {
        if (selected == show.steps.lastIndex) {
            withFrameNanos { }
            scroll.animateScrollTo(scroll.maxValue)
        }
    }
    Column(Modifier.fillMaxWidth()) {
        Row(
            modifier = Modifier.fillMaxWidth().horizontalScroll(scroll),
            horizontalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            show.steps.forEachIndexed { index, step ->
                StepBlock(
                    step = step,
                    label = L10n.editorStepOfWithLength(index + 1, show.steps.size, formatDuration(step.durationMs)),
                    selected = index == selected,
                    playing = index == playing,
                    onClick = { onSelect(index) },
                )
            }
            AddStepBlock(enabled = show.steps.size < CustomShow.MAX_STEPS, onClick = onAdd)
        }
        Spacer(Modifier.height(8.dp))
        Text(
            text = L10n.editorLoopSummary(formatDuration(show.loopMs), L10n.countSteps(show.steps.size)),
            style = MaterialTheme.typography.labelLarge,
            color = DotColors.TextDim,
        )
    }
}

@Composable
private fun StepBlock(step: TimelineStep, label: String, selected: Boolean, playing: Boolean, onClick: () -> Unit) {
    val width = (step.durationMs / 1_000.0 * 22.0).coerceIn(56.0, 200.0).dp
    val shape = RoundedCornerShape(12.dp)
    val outline = when {
        playing -> DotColors.Text
        selected -> DotColors.Accent
        else -> Color.Transparent
    }
    Column(
        modifier = Modifier
            .width(width)
            .focusEdge(shape)
            .selectable(selected = selected, role = Role.Tab, onClick = onClick)
            .semantics { contentDescription = label },
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        Row(Modifier.fillMaxWidth().height(56.dp).clip(shape).border(2.dp, outline, shape)) {
            for (shown in step.colors) {
                Box(Modifier.weight(1f).fillMaxHeight().background(shown.onScreen()))
            }
        }
        Spacer(Modifier.height(4.dp))
        // The block's own description already says the length.
        Text(
            text = formatDuration(step.durationMs),
            style = MaterialTheme.typography.labelSmall,
            color = if (selected) DotColors.Text else DotColors.TextDim,
            modifier = Modifier.clearAndSetSemantics { },
        )
    }
}

@Composable
private fun AddStepBlock(enabled: Boolean, onClick: () -> Unit) {
    val shape = RoundedCornerShape(12.dp)
    Column(
        modifier = Modifier
            .width(56.dp)
            .alpha(if (enabled) 1f else 0.4f)
            .focusEdge(shape)
            .clickable(enabled = enabled, role = Role.Button, onClick = onClick)
            .clearAndSetSemantics { contentDescription = L10n.editorAddStep },
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        Box(
            modifier = Modifier
                .size(56.dp)
                .clip(shape)
                .border(1.5.dp, DotColors.TextDim.copy(alpha = 0.45f), shape),
            contentAlignment = Alignment.Center,
        ) {
            Icon(painter = painterResource(R.drawable.ic_add), contentDescription = null, tint = DotColors.Accent)
        }
        Spacer(Modifier.height(4.dp))
        Text(text = L10n.editorAdd, style = MaterialTheme.typography.labelSmall, color = DotColors.TextDim)
    }
}

/** What can be done with the chosen step as a whole. */
@Composable
private fun StepActions(
    canDuplicate: Boolean,
    canMoveEarlier: Boolean,
    canMoveLater: Boolean,
    canDelete: Boolean,
    onDuplicate: () -> Unit,
    onMoveEarlier: () -> Unit,
    onMoveLater: () -> Unit,
    onDelete: () -> Unit,
) {
    Row(Modifier.fillMaxWidth()) {
        StepAction(R.drawable.ic_copy, L10n.editorDuplicate, canDuplicate, onDuplicate, Modifier.weight(1f))
        StepAction(R.drawable.ic_move_earlier, L10n.editorMoveEarlier, canMoveEarlier, onMoveEarlier, Modifier.weight(1f))
        StepAction(R.drawable.ic_move_later, L10n.editorMoveLater, canMoveLater, onMoveLater, Modifier.weight(1f))
        StepAction(R.drawable.ic_delete, L10n.commonDelete, canDelete, onDelete, Modifier.weight(1f))
    }
}

@Composable
private fun StepAction(icon: Int, label: String, enabled: Boolean, onClick: () -> Unit, modifier: Modifier = Modifier) {
    Column(
        modifier = modifier
            .clip(RoundedCornerShape(12.dp))
            .focusEdge(RoundedCornerShape(12.dp))
            .clickable(enabled = enabled, role = Role.Button, onClick = onClick)
            .alpha(if (enabled) 1f else 0.4f)
            .heightIn(min = 56.dp)
            .padding(vertical = 6.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.Center,
    ) {
        Icon(painter = painterResource(icon), contentDescription = null, tint = DotColors.Text)
        Spacer(Modifier.height(2.dp))
        Text(
            text = label,
            style = MaterialTheme.typography.labelSmall,
            color = DotColors.TextDim,
            textAlign = TextAlign.Center,
            maxLines = 1,
        )
    }
}

/** How long the chosen step lasts, and how much of that the lights spend gliding into it. */
@Composable
private fun TimingPanel(step: TimelineStep, count: Int, groupAvailable: Boolean, onChange: (TimelineStep) -> Unit) {
    val share = if (step.durationMs > 0.0) (step.fadeMs / step.durationMs).coerceIn(0.0, 1.0) else 0.0
    Panel {
        EditorSlider(
            label = L10n.editorLength,
            valueText = formatDuration(step.durationMs),
            value = nearestLengthIndex(step.durationMs).toFloat(),
            range = 0f..STEP_LENGTHS_SECONDS.lastIndex.toFloat(),
            steps = STEP_LENGTHS_SECONDS.size - 2,
            onChange = { position ->
                val index = position.roundToInt().coerceIn(0, STEP_LENGTHS_SECONDS.lastIndex)
                val durationMs = STEP_LENGTHS_SECONDS[index] * 1_000.0
                // The fade keeps its share of the step, so a longer step also glides for longer.
                onChange(step.copy(durationMs = durationMs, fadeMs = share * durationMs))
            },
        )
        Spacer(Modifier.height(4.dp))
        EditorSlider(
            label = L10n.editorFade,
            valueText = if (step.fadeMs <= 0.0) L10n.editorJump else formatDuration(step.fadeMs),
            value = share.toFloat(),
            range = 0f..1f,
            steps = FADE_PARTS - 1,
            onChange = { position ->
                val parts = (position * FADE_PARTS).roundToInt().coerceIn(0, FADE_PARTS)
                onChange(step.copy(fadeMs = step.durationMs * parts / FADE_PARTS))
            },
        )
        Text(
            text = L10n.editorFadeHelp,
            style = MaterialTheme.typography.bodySmall,
            color = DotColors.TextDim,
        )
        val neededMs = step.neededMs(count, groupAvailable)
        if (step.durationMs < neededMs) {
            Spacer(Modifier.height(8.dp))
            Text(
                text = L10n.editorTooFastNote(AppViewModel.lightCount(count), formatDuration(neededMs)),
                style = MaterialTheme.typography.bodySmall,
                color = DotColors.Accent,
            )
        }
    }
}

/** The colours of the chosen step, in the order they repeat along the lights. */
@Composable
private fun ColoursPanel(
    step: TimelineStep,
    selected: Int,
    onSelect: (Int) -> Unit,
    onAdd: () -> Unit,
    onRemove: () -> Unit,
) {
    Panel {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text(
                text = L10n.editorColours,
                style = MaterialTheme.typography.titleMedium,
                fontWeight = FontWeight.SemiBold,
                color = DotColors.Text,
                modifier = Modifier.weight(1f),
            )
            IconButton(onClick = onRemove, enabled = step.colors.size > 1) {
                Icon(
                    painter = painterResource(R.drawable.ic_remove),
                    contentDescription = L10n.editorRemoveColour,
                    tint = DotColors.Text.copy(alpha = if (step.colors.size > 1) 1f else 0.4f),
                )
            }
            IconButton(onClick = onAdd, enabled = step.colors.size < CustomShow.MAX_COLORS) {
                Icon(
                    painter = painterResource(R.drawable.ic_add),
                    contentDescription = L10n.editorAddColour,
                    tint = DotColors.Text.copy(alpha = if (step.colors.size < CustomShow.MAX_COLORS) 1f else 0.4f),
                )
            }
        }
        Row {
            step.colors.forEachIndexed { index, shown ->
                val chosen = index == selected
                Box(
                    modifier = Modifier
                        .size(48.dp)
                        .focusEdge(CircleShape)
                        .selectable(selected = chosen, role = Role.RadioButton, onClick = { onSelect(index) })
                        .semantics { contentDescription = L10n.editorColourOf(index + 1, step.colors.size) },
                    contentAlignment = Alignment.Center,
                ) {
                    Box(
                        Modifier
                            .size(40.dp)
                            .clip(CircleShape)
                            .background(shown.onScreen())
                            .border(
                                width = if (chosen) 3.dp else 1.dp,
                                color = if (chosen) DotColors.Text else DotColors.TextDim.copy(alpha = 0.4f),
                                shape = CircleShape,
                            ),
                    )
                }
            }
        }
        Spacer(Modifier.height(6.dp))
        Text(
            text = if (step.colors.size == 1) {
                L10n.editorOneColourNote
            } else {
                L10n.editorManyColoursNote
            },
            style = MaterialTheme.typography.bodySmall,
            color = DotColors.TextDim,
        )
    }
}

/** Sets the chosen colour: a tap on a ready-made one, or the three sliders for anything in between. */
@Composable
private fun ColourEditor(color: StepColor, number: Int, onChange: (StepColor) -> Unit) {
    val full = DotColor.hsv(color.hue, 1.0, 1.0).toColor()
    val tinted = color.rgb.toColor()
    Panel {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text(
                text = L10n.editorColourNumber(number),
                style = MaterialTheme.typography.titleMedium,
                fontWeight = FontWeight.SemiBold,
                color = DotColors.Text,
                modifier = Modifier.weight(1f),
            )
            OutlinedButton(onClick = { onChange(color.copy(brightness = 0.0)) }, enabled = color.isLit) {
                Text(L10n.editorOff)
            }
        }
        Spacer(Modifier.height(4.dp))
        for (row in SWATCHES.chunked(6)) {
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
                for (swatch in row) {
                    Box(
                        modifier = Modifier
                            .size(48.dp)
                            .clip(CircleShape)
                            .focusEdge(CircleShape)
                            .clickable(
                                role = Role.Button,
                                onClick = {
                                    onChange(
                                        color.copy(
                                            hue = swatch.hue,
                                            saturation = swatch.saturation,
                                            brightness = if (color.isLit) color.brightness else 0.8,
                                        ),
                                    )
                                },
                            )
                            .semantics { contentDescription = swatch.name },
                        contentAlignment = Alignment.Center,
                    ) {
                        Box(
                            Modifier
                                .size(36.dp)
                                .clip(CircleShape)
                                .background(DotColor.hsv(swatch.hue, swatch.saturation, 1.0).toColor()),
                        )
                    }
                }
            }
        }
        Spacer(Modifier.height(10.dp))
        EditorSlider(
            label = L10n.editorColour,
            valueText = "",
            value = color.hue.toFloat(),
            legend = Brush.horizontalGradient(RAINBOW),
            onChange = { onChange(color.copy(hue = it.toDouble())) },
        )
        EditorSlider(
            label = L10n.editorColourStrength,
            valueText = L10n.commonPercent((color.saturation * 100).roundToInt()),
            value = color.saturation.toFloat(),
            legend = Brush.horizontalGradient(listOf(Color.White, full)),
            onChange = { onChange(color.copy(saturation = it.toDouble())) },
        )
        EditorSlider(
            label = L10n.commonBrightness,
            valueText = if (color.isLit) L10n.commonPercent((color.brightness * 100).roundToInt()) else L10n.editorOff,
            value = color.brightness.toFloat(),
            legend = Brush.horizontalGradient(listOf(DotColors.DotOff, tinted)),
            onChange = { onChange(color.copy(brightness = it.toDouble())) },
        )
    }
}

/** A slider with its name and value above it and, when given, a strip of colour that shows what it does. */
@Composable
private fun EditorSlider(
    label: String,
    valueText: String,
    value: Float,
    onChange: (Float) -> Unit,
    range: ClosedFloatingPointRange<Float> = 0f..1f,
    steps: Int = 0,
    legend: Brush? = null,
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
        if (legend != null) {
            Spacer(Modifier.height(6.dp))
            Box(Modifier.fillMaxWidth().height(8.dp).clip(RoundedCornerShape(4.dp)).background(legend))
        }
        DotSlider(
            value = value.coerceIn(range.start, range.endInclusive),
            onValueChange = onChange,
            range = range,
            steps = steps,
            modifier = Modifier.fillMaxWidth().semantics {
                contentDescription = label
                if (valueText.isNotEmpty()) stateDescription = valueText
            },
        )
    }
}

private val RAINBOW: List<Color> = (0..6).map { DotColor.hsv(it / 6.0, 1.0, 1.0).toColor() }

/** A step colour as the timeline and the chips draw it: dimmer colours sink towards the unlit dot colour. */
private fun StepColor.onScreen(): Color =
    if (isLit) lerp(DotColors.DotOff, rgb.toColor(), (0.15 + 0.85 * brightness).toFloat()) else DotColors.DotOff

private fun nearestLengthIndex(durationMs: Double): Int {
    val seconds = durationMs / 1_000.0
    var best = 0
    for (index in STEP_LENGTHS_SECONDS.indices) {
        if (abs(STEP_LENGTHS_SECONDS[index] - seconds) < abs(STEP_LENGTHS_SECONDS[best] - seconds)) best = index
    }
    return best
}
