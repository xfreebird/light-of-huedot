package com.lightofdot.app.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import com.lightofdot.app.AppViewModel
import com.lightofdot.app.PairState
import com.lightofdot.app.hue.DiscoveredBridge
import com.lightofdot.app.l10n.L10n
import kotlinx.coroutines.launch

/** First screen: find a bridge on the network, type its address, or look around in demo mode. */
@Composable
fun ConnectScreen(vm: AppViewModel) {
    var askAddress by rememberSaveable { mutableStateOf(false) }

    BoxWithConstraints(Modifier.fillMaxSize(), contentAlignment = Alignment.TopCenter) {
        // In a low window, such as a phone on its side, everything scrolls together so the bridges keep their room.
        val short = maxHeight < ShortWindowHeight
        Column(
            Modifier
                .widthIn(max = ContentMaxWidth)
                .fillMaxSize()
                .padding(horizontal = 24.dp, vertical = 16.dp),
        ) {
            if (!short) {
                ConnectIntro()
                ScanStatus(vm)
            }

            LazyColumn(
                modifier = Modifier.weight(1f).fillMaxWidth(),
                verticalArrangement = Arrangement.spacedBy(10.dp),
                contentPadding = PaddingValues(vertical = 4.dp),
            ) {
                if (short) {
                    item(key = "intro") { ConnectIntro() }
                    item(key = "status") { ScanStatus(vm) }
                }
                items(vm.discovered, key = { it.id }) { found ->
                    BridgeRow(found = found, paired = vm.isPaired(found.id), onClick = { vm.beginPairing(found) })
                }
                if (vm.discovered.isEmpty() && !vm.scanning) {
                    item(key = "hint") {
                        Text(
                            text = L10n.connectNoneFoundHelpAndroid,
                            style = MaterialTheme.typography.bodyMedium,
                            color = DotColors.TextDim,
                        )
                    }
                }
                if (short) {
                    item(key = "actions") {
                        ConnectActions(onAddress = { askAddress = true }, onDemo = { vm.enterDemo() })
                    }
                }
            }

            if (!short) {
                Spacer(Modifier.height(12.dp))
                ConnectActions(onAddress = { askAddress = true }, onDemo = { vm.enterDemo() })
            }
        }
    }

    if (askAddress) {
        AddressDialog(vm = vm, onDismiss = { askAddress = false })
    }
}

/**
 * One more bridge, from Settings: the same search as at the start, and the same way to enter an address
 * (spec/bridges.md, section 1). A bridge the device is paired with already is shown as paired and cannot be
 * chosen.
 */
@Composable
fun AddBridgeScreen(vm: AppViewModel) {
    var askAddress by rememberSaveable { mutableStateOf(false) }
    Column(Modifier.fillMaxSize(), horizontalAlignment = Alignment.CenterHorizontally) {
        ScreenHeader(title = L10n.settingsAddBridge, onBack = { vm.back() })
        Column(
            Modifier
                .widthIn(max = ContentMaxWidth)
                .fillMaxSize()
                .padding(horizontal = 24.dp, vertical = 8.dp),
        ) {
            ScanStatus(vm)
            LazyColumn(
                modifier = Modifier.weight(1f).fillMaxWidth(),
                verticalArrangement = Arrangement.spacedBy(10.dp),
                contentPadding = PaddingValues(vertical = 4.dp),
            ) {
                items(vm.discovered, key = { it.id }) { found ->
                    BridgeRow(found = found, paired = vm.isPaired(found.id), onClick = { vm.beginPairing(found) })
                }
                if (vm.discovered.isEmpty() && !vm.scanning) {
                    item(key = "hint") {
                        Text(
                            text = L10n.connectNoneFoundHelpAndroid,
                            style = MaterialTheme.typography.bodyMedium,
                            color = DotColors.TextDim,
                        )
                    }
                }
            }
            Spacer(Modifier.height(12.dp))
            OutlinedButton(onClick = { askAddress = true }, modifier = Modifier.fillMaxWidth().height(52.dp)) {
                Text(L10n.connectEnterAddress)
            }
        }
    }
    if (askAddress) {
        AddressDialog(vm = vm, onDismiss = { askAddress = false })
    }
}

/** The app's name and what it is for. */
@Composable
private fun ConnectIntro() {
    Column {
        Spacer(Modifier.height(24.dp))
        Wordmark(large = true)
        Spacer(Modifier.height(8.dp))
        Text(
            text = L10n.connectIntro,
            style = MaterialTheme.typography.bodyLarge,
            color = DotColors.TextDim,
        )
        Spacer(Modifier.height(28.dp))
    }
}

/** How the search for a bridge is going, with a way to search again. */
@Composable
private fun ScanStatus(vm: AppViewModel) {
    Row(Modifier.padding(bottom = 8.dp), verticalAlignment = Alignment.CenterVertically) {
        Text(
            text = when {
                vm.scanning && vm.discovered.isEmpty() -> L10n.connectSearching
                vm.discovered.isEmpty() -> L10n.connectNoneFoundTitle
                else -> L10n.connectFoundTitle
            },
            style = MaterialTheme.typography.titleMedium,
            color = DotColors.Text,
            modifier = Modifier.weight(1f),
        )
        if (vm.scanning) {
            CircularProgressIndicator(
                modifier = Modifier.size(20.dp),
                color = DotColors.Accent,
                strokeWidth = 2.dp,
            )
        } else {
            TextButton(onClick = { vm.startScan() }) { Text(L10n.connectSearchAgain) }
        }
    }
}

/** The two ways on when no bridge is picked from the list. */
@Composable
private fun ConnectActions(onAddress: () -> Unit, onDemo: () -> Unit) {
    Column {
        OutlinedButton(onClick = onAddress, modifier = Modifier.fillMaxWidth().height(52.dp)) {
            Text(L10n.connectEnterAddress)
        }
        Spacer(Modifier.height(10.dp))
        Button(onClick = onDemo, modifier = Modifier.fillMaxWidth().height(52.dp)) {
            Text(L10n.connectTryDemo)
        }
    }
}

/** A bridge that was found. One the device is [paired] with already says so and cannot be chosen. */
@Composable
private fun BridgeRow(found: DiscoveredBridge, paired: Boolean, onClick: () -> Unit) {
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(18.dp))
            .background(DotColors.Surface)
            .clickable(enabled = !paired, onClick = onClick)
            .padding(16.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Dot(diameter = 28.dp, color = DotColors.Accent, level = if (paired) 0.35f else 0.9f)
        Spacer(Modifier.width(12.dp))
        Column(Modifier.weight(1f)) {
            Text(
                text = found.name ?: L10n.hueBridge,
                style = MaterialTheme.typography.titleMedium,
                fontWeight = FontWeight.SemiBold,
                color = DotColors.Text,
            )
            // A bridge of demo mode is not there, so it has no address to show.
            val tail = found.id.takeLast(6).uppercase()
            Text(
                text = if (found.host.isEmpty()) tail else L10n.commonTwoParts(found.host, tail),
                style = MaterialTheme.typography.bodySmall,
                color = DotColors.TextDim,
            )
        }
        Text(
            text = if (paired) L10n.connectPaired else L10n.connectConnect,
            style = MaterialTheme.typography.labelLarge,
            color = if (paired) DotColors.TextDim else DotColors.Accent,
        )
    }
}

@Composable
private fun AddressDialog(vm: AppViewModel, onDismiss: () -> Unit) {
    val scope = rememberCoroutineScope()
    var address by rememberSaveable { mutableStateOf("") }
    var problem by remember { mutableStateOf<String?>(null) }
    var checking by remember { mutableStateOf(false) }

    AlertDialog(
        onDismissRequest = onDismiss,
        containerColor = DotColors.Surface,
        title = { Text(L10n.connectBridgeAddress) },
        text = {
            Column {
                Text(
                    text = L10n.connectAddressHint,
                    style = MaterialTheme.typography.bodyMedium,
                    color = DotColors.TextDim,
                )
                Spacer(Modifier.height(12.dp))
                val message = problem
                OutlinedTextField(
                    value = address,
                    onValueChange = {
                        address = it
                        problem = null
                    },
                    label = { Text(L10n.commonIpAddress) },
                    placeholder = { Text("192.168.1.20") },
                    singleLine = true,
                    isError = message != null,
                    supportingText = if (message != null) {
                        { Text(message) }
                    } else {
                        null
                    },
                    keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Uri),
                    modifier = Modifier.fillMaxWidth(),
                )
            }
        },
        confirmButton = {
            TextButton(
                enabled = address.isNotBlank() && !checking,
                onClick = {
                    checking = true
                    scope.launch {
                        val failure = vm.connectManually(address)
                        checking = false
                        if (failure == null) onDismiss() else problem = failure
                    }
                },
            ) { Text(if (checking) L10n.connectChecking else L10n.connectConnect) }
        },
        dismissButton = { TextButton(onClick = onDismiss) { Text(L10n.commonCancel) } },
    )
}

/** Waiting for the user to press the button on the bridge. */
@Composable
fun PairScreen(vm: AppViewModel) {
    val target = vm.pairTarget
    val state = vm.pairState

    Column(Modifier.fillMaxSize(), horizontalAlignment = Alignment.CenterHorizontally) {
        ScreenHeader(title = L10n.connectConnect, onBack = { vm.back() })
        // The spacers share what room is left; in a window too low for the content they give way and it scrolls.
        Column(
            modifier = Modifier
                .widthIn(max = ContentMaxWidth)
                .fillMaxSize()
                .verticalScroll(rememberScrollState())
                .padding(horizontal = 28.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
        ) {
            Spacer(Modifier.weight(1f))
            PulsingDot(diameter = 140.dp, active = state is PairState.Waiting)
            Spacer(Modifier.height(24.dp))
            Text(
                text = L10n.pairPressButton,
                style = MaterialTheme.typography.headlineSmall,
                fontWeight = FontWeight.SemiBold,
                color = DotColors.Text,
                textAlign = TextAlign.Center,
            )
            Spacer(Modifier.height(8.dp))
            if (target != null) {
                Text(
                    text = L10n.commonTwoParts(target.name ?: L10n.hueBridge, target.host),
                    style = MaterialTheme.typography.bodyMedium,
                    color = DotColors.TextDim,
                    textAlign = TextAlign.Center,
                )
            }
            Spacer(Modifier.height(24.dp))
            when (state) {
                is PairState.Waiting -> {
                    Text(
                        text = L10n.pairWaiting(state.secondsLeft),
                        style = MaterialTheme.typography.titleMedium,
                        color = DotColors.Accent,
                    )
                    if (state.note != null) {
                        Spacer(Modifier.height(8.dp))
                        Text(
                            text = state.note,
                            style = MaterialTheme.typography.bodyMedium,
                            color = DotColors.Danger,
                            textAlign = TextAlign.Center,
                        )
                    }
                }
                is PairState.TimedOut -> {
                    Text(
                        text = L10n.pairTimedOut,
                        style = MaterialTheme.typography.bodyLarge,
                        color = DotColors.TextDim,
                        textAlign = TextAlign.Center,
                    )
                    Spacer(Modifier.height(16.dp))
                    Button(onClick = { target?.let { vm.beginPairing(it) } }) { Text(L10n.commonTryAgain) }
                }
                is PairState.Failed -> {
                    Text(
                        text = state.message,
                        style = MaterialTheme.typography.bodyLarge,
                        color = DotColors.Danger,
                        textAlign = TextAlign.Center,
                    )
                    Spacer(Modifier.height(16.dp))
                    Button(onClick = { target?.let { vm.beginPairing(it) } }) { Text(L10n.commonTryAgain) }
                }
                is PairState.Idle -> Unit
            }
            Spacer(Modifier.weight(1.4f))
        }
    }
}
