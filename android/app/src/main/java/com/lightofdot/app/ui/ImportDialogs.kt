package com.lightofdot.app.ui

import android.content.ClipboardManager
import android.content.Context
import android.text.format.Formatter
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import com.lightofdot.app.AppViewModel
import com.lightofdot.app.l10n.L10n
import com.lightofdot.app.shows.DotState
import com.lightofdot.app.shows.DotVisual
import com.lightofdot.app.shows.ShareLink
import com.lightofdot.app.shows.ShowEngine
import com.lightofdot.app.shows.formatDuration

/** More than the longest link with a message around it; what is pasted beyond it is cut off. */
private const val MAX_PASTED_CHARS = 20_000

/**
 * "Add from a link": a field to paste a show link into, and a Paste button that takes it from the clipboard.
 * As soon as the field holds a link the app can read, [onLink] gets the text; until then the field says that
 * it does not. The clipboard is read only when Paste is pressed.
 */
@Composable
fun ImportPrompt(onLink: (String) -> Unit, onDismiss: () -> Unit) {
    val context = LocalContext.current
    var text by rememberSaveable { mutableStateOf("") }
    var unreadable by rememberSaveable { mutableStateOf(false) }

    val take: (String) -> Unit = { entered ->
        val pasted = entered.take(MAX_PASTED_CHARS)
        text = pasted
        when {
            pasted.isBlank() -> unreadable = false
            ShareLink.read(pasted) != null -> onLink(pasted)
            else -> unreadable = true
        }
    }

    AlertDialog(
        onDismissRequest = onDismiss,
        containerColor = DotColors.Surface,
        title = { Text(L10n.importAction) },
        text = {
            OutlinedTextField(
                value = text,
                onValueChange = take,
                label = { Text(L10n.importPrompt) },
                singleLine = true,
                isError = unreadable,
                supportingText = if (unreadable) {
                    { Text(L10n.importInvalid) }
                } else {
                    null
                },
                keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Uri),
                modifier = Modifier.fillMaxWidth(),
            )
        },
        confirmButton = {
            TextButton(onClick = { take(clipboardText(context)) }) { Text(L10n.importPaste) }
        },
        dismissButton = { TextButton(onClick = onDismiss) { Text(L10n.commonCancel) } },
    )
}

/** What the clipboard holds, as text; empty when it holds nothing or the system will not say. */
private fun clipboardText(context: Context): String = try {
    val clip = context.getSystemService(ClipboardManager::class.java)?.primaryClip
    if (clip != null && clip.itemCount > 0) clip.getItemAt(0).coerceToText(context)?.toString().orEmpty() else ""
} catch (e: RuntimeException) {
    ""
}

/**
 * A show arrived in a link: what it is called, how long it is, what it looks like, and the choice to add it
 * or not. The dots are a preview on the screen. Nothing reaches the lights from here, and nothing is kept
 * unless the user says so.
 */
@Composable
fun IncomingShowDialog(vm: AppViewModel) {
    val shared = vm.incomingShow ?: return
    // A show from the community gallery may come with a sound. It is fetched only if the person says so.
    val itsSound = vm.incomingSound
    val context = LocalContext.current
    val show = remember(shared) { vm.incomingAsShow(shared) }
    val config = remember(show) { show.toConfig() }
    val count = if (vm.targetCount > 0) vm.targetCount else AppViewModel.DEMO_DOTS
    val groupAvailable = vm.groupAvailable
    val animationsOn = rememberAnimationsEnabled()

    val engine = remember(config, count, groupAvailable, animationsOn) {
        if (animationsOn) ShowEngine(config, count, groupAvailable) else null
    }
    LaunchedEffect(engine) { engine?.play() }
    val liveDots = engine?.dots?.collectAsState()?.value
    // With animations off in the system: the first step, standing still.
    val stillDots = remember(show, count) {
        val first = show.steps.first()
        List(count) { index ->
            val shown = first.colors[index % first.colors.size]
            DotVisual(DotState(shown.rgb, shown.brightness), 0)
        }
    }

    AlertDialog(
        onDismissRequest = { vm.dismissIncomingShow() },
        containerColor = DotColors.Surface,
        title = { Text(L10n.importTitle) },
        text = {
            Column(Modifier.verticalScroll(rememberScrollState())) {
                Box(
                    modifier = Modifier
                        .fillMaxWidth()
                        .clip(RoundedCornerShape(20.dp))
                        .background(DotColors.Stage)
                        .heightIn(min = 132.dp)
                        .padding(14.dp),
                    contentAlignment = Alignment.Center,
                ) {
                    OnStage {
                        DotField(
                            dots = liveDots ?: stillDots,
                            modifier = Modifier.fillMaxWidth(),
                            description = L10n.showPreviewOf(show.name),
                        )
                    }
                }
                Spacer(Modifier.height(14.dp))
                Text(
                    text = show.name,
                    style = MaterialTheme.typography.titleMedium,
                    fontWeight = FontWeight.SemiBold,
                    color = DotColors.Text,
                )
                Text(
                    text = L10n.editorLoopSummary(formatDuration(show.loopMs), L10n.countSteps(show.steps.size)),
                    style = MaterialTheme.typography.bodyMedium,
                    color = DotColors.TextDim,
                )
                if (config.intense) {
                    Spacer(Modifier.height(12.dp))
                    FlashNotice()
                }
                Spacer(Modifier.height(12.dp))
                Text(text = L10n.importNote, style = MaterialTheme.typography.bodyMedium, color = DotColors.TextDim)
                if (itsSound != null) {
                    Spacer(Modifier.height(12.dp))
                    Text(
                        text = L10n.importSoundNote(Formatter.formatShortFileSize(context, itsSound.size.toLong())),
                        style = MaterialTheme.typography.bodyMedium,
                        color = DotColors.Text,
                    )
                }
            }
        },
        confirmButton = {
            if (itsSound == null) {
                TextButton(onClick = { vm.addIncomingShow() }) { Text(L10n.importAdd) }
            } else {
                // Three answers, one under the other: their words are too long to stand side by side.
                Column(horizontalAlignment = Alignment.End) {
                    TextButton(onClick = { vm.addIncomingShow(withSound = true) }) { Text(L10n.importAddWithSound) }
                    TextButton(onClick = { vm.addIncomingShow(withSound = false) }) { Text(L10n.importAddWithoutSound) }
                    TextButton(onClick = { vm.dismissIncomingShow() }) { Text(L10n.commonCancel) }
                }
            }
        },
        dismissButton = if (itsSound == null) {
            { TextButton(onClick = { vm.dismissIncomingShow() }) { Text(L10n.commonCancel) } }
        } else {
            null
        },
    )
}

/** One plain message with one button, such as that a link could not be read. */
@Composable
fun NoticeDialog(vm: AppViewModel) {
    val message = vm.notice ?: return
    AlertDialog(
        onDismissRequest = { vm.dismissNotice() },
        containerColor = DotColors.Surface,
        text = { Text(text = message, style = MaterialTheme.typography.bodyLarge, color = DotColors.Text) },
        confirmButton = { TextButton(onClick = { vm.dismissNotice() }) { Text(L10n.commonOk) } },
    )
}
