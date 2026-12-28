package com.lightofdot.app.ui

import android.content.Intent
import android.provider.Settings
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.SegmentedButton
import androidx.compose.material3.SegmentedButtonDefaults
import androidx.compose.material3.SingleChoiceSegmentedButtonRow
import androidx.compose.material3.SwitchDefaults
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import com.lightofdot.app.AppViewModel
import com.lightofdot.app.BridgeState
import com.lightofdot.app.BridgeStatus
import com.lightofdot.app.core.Appearance
import com.lightofdot.app.l10n.L10n

@Composable
fun SettingsScreen(vm: AppViewModel) {
    // The id of the bridge that is about to be disconnected, while the question is on screen.
    var confirmDisconnect by rememberSaveable { mutableStateOf<String?>(null) }
    val context = LocalContext.current
    val bridges = vm.bridges
    // A bridge is named only when there are several: with one, the panel is the one it always was.
    val named = bridges.size > 1

    Column(
        modifier = Modifier.fillMaxSize().verticalScroll(rememberScrollState()),
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        ScreenHeader(title = L10n.settingsTitle, onBack = { vm.back() })

        // In a wide window the panels keep a readable width and sit in the middle.
        Column(
            modifier = Modifier
                .widthIn(max = ContentMaxWidth)
                .fillMaxWidth()
                .padding(horizontal = 16.dp, vertical = 8.dp),
            verticalArrangement = Arrangement.spacedBy(14.dp),
        ) {
            if (vm.demo) {
                Panel {
                    SectionTitle(L10n.settingsDemoMode)
                    Spacer(Modifier.height(6.dp))
                    Note(L10n.settingsDemoNote)
                    Spacer(Modifier.height(12.dp))
                    OutlinedButton(onClick = { vm.leaveDemo() }, modifier = Modifier.fillMaxWidth()) {
                        Text(L10n.settingsLeaveDemo)
                    }
                }
            }
            // Demo mode as a person sees it is one bridge that is not there, and nothing lists it.
            if (!vm.demo || vm.demoListsBridges) {
                for (bridge in bridges) {
                    key(bridge.id) {
                        BridgePanel(
                            bridge = bridge,
                            named = named,
                            demo = vm.demo,
                            // With one bridge the panel says whatever is wrong, as it always did.
                            problem = if (named) bridge.problem else vm.trouble?.message,
                            onRefresh = { vm.refresh() },
                            onPairAgain = { vm.pairAgain(bridge.id) },
                            onDisconnect = { confirmDisconnect = bridge.id },
                        )
                    }
                }
                OutlinedButton(onClick = { vm.openAddBridge() }, modifier = Modifier.fillMaxWidth()) {
                    Text(L10n.settingsAddBridge)
                }
            }

            Panel {
                SectionTitle(L10n.settingsAppearance)
                Spacer(Modifier.height(10.dp))
                AppearanceChoice(chosen = vm.appearance, onChoose = { vm.updateAppearance(it) })
            }

            Panel {
                SectionTitle(L10n.settingsShowsSection)
                Spacer(Modifier.height(4.dp))
                SwitchRow(
                    title = L10n.settingsRestoreLights,
                    detail = L10n.settingsRestoreLightsDetail,
                    checked = vm.restoreOnStop,
                    onChange = { vm.updateRestoreOnStop(it) },
                )
                SwitchRow(
                    title = L10n.settingsKeepAwake,
                    detail = L10n.settingsKeepAwakeDetail,
                    checked = vm.keepAwake,
                    onChange = { vm.updateKeepAwake(it) },
                )
                SwitchRow(
                    title = L10n.settingsPlaySounds,
                    detail = L10n.settingsPlaySoundsDetail,
                    checked = vm.playSounds,
                    onChange = { vm.updatePlaySounds(it) },
                )
                SwitchRow(
                    title = L10n.settingsCarryOn,
                    detail = L10n.settingsCarryOnDetail,
                    checked = vm.showsGoOn,
                    onChange = { vm.updateShowsGoOn(it) },
                )
                // A bridge that refused the app's scene or its recall, or did not answer when a show was to
                // go on there.
                for (bridge in vm.bridgesThatCouldNotCarry) {
                    Text(
                        text = L10n.settingsCarryOnRefused(bridge),
                        style = MaterialTheme.typography.bodySmall,
                        color = DotColors.Warning,
                        modifier = Modifier.padding(top = 2.dp, bottom = 6.dp),
                    )
                }
            }

            Panel {
                SectionTitle(L10n.settingsGoodToKnow)
                Spacer(Modifier.height(6.dp))
                // With a bridge and "Shows go on without the app", a show the app cannot keep playing goes on
                // on the bridge. Demo mode has no bridge.
                val goesOn = vm.showsGoOn && !vm.demo
                if (vm.canNotify) {
                    Note(
                        when {
                            goesOn -> L10n.settingsBackgroundNoteCarried
                            // Nothing carries a show on there. It plays again when the app is back.
                            vm.showsGoOn -> L10n.settingsBackgroundNoteDemo
                            else -> L10n.settingsBackgroundNote
                        },
                    )
                } else {
                    // Without its notification a show has no Stop button outside the app, so the app does not
                    // play there.
                    Note(if (goesOn) L10n.settingsNotificationsOffNoteCarried else L10n.settingsNotificationsOffNote)
                    Spacer(Modifier.height(8.dp))
                    OutlinedButton(
                        onClick = {
                            context.startActivity(
                                Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS)
                                    .putExtra(Settings.EXTRA_APP_PACKAGE, context.packageName),
                            )
                        },
                        modifier = Modifier.fillMaxWidth(),
                    ) { Text(L10n.settingsAllowNotifications) }
                }
                Spacer(Modifier.height(10.dp))
                Note(L10n.settingsFlashingNote)
                Spacer(Modifier.height(10.dp))
                Note(L10n.backupNote)
            }
            Spacer(Modifier.height(12.dp))
        }
    }

    val leaving = bridges.firstOrNull { it.id == confirmDisconnect }
    if (leaving != null) {
        AlertDialog(
            onDismissRequest = { confirmDisconnect = null },
            containerColor = DotColors.Surface,
            // With several bridges the question says which one.
            title = { Text(if (named) L10n.settingsDisconnectNamedTitle(leaving.name) else L10n.settingsDisconnectTitle) },
            // With several, the shows on the other bridges play on, and the message says so.
            text = {
                Text(if (named) L10n.settingsDisconnectNamedMessage else L10n.settingsDisconnectMessage)
            },
            confirmButton = {
                TextButton(
                    onClick = {
                        confirmDisconnect = null
                        vm.disconnectBridge(leaving.id)
                    },
                ) { Text(L10n.settingsDisconnect, color = DotColors.Danger) }
            },
            dismissButton = {
                TextButton(onClick = { confirmDisconnect = null }, modifier = Modifier.focusedWhenAsked()) { Text(L10n.commonCancel) }
            },
        )
    }
}

/**
 * One paired bridge: what it is, how it is doing, and the way out when something is wrong with it, which is
 * to try again when it cannot be reached and to pair again when it no longer accepts the app
 * (spec/bridges.md, section 3). With several bridges each has its name over it and says how it is doing.
 */
@Composable
private fun BridgePanel(
    bridge: BridgeStatus,
    named: Boolean,
    demo: Boolean,
    problem: String?,
    onRefresh: () -> Unit,
    onPairAgain: () -> Unit,
    onDisconnect: () -> Unit,
) {
    Panel {
        SectionTitle(if (named) bridge.name else L10n.hueBridge)
        Spacer(Modifier.height(8.dp))
        if (!named) Fact(L10n.commonName, bridge.name)
        // A bridge of demo mode is not there: it has no address, and its lights are dots.
        if (bridge.host != null) {
            Fact(L10n.commonIpAddress, bridge.host)
            Fact("ID", bridge.id.uppercase())
        }
        if (demo) Note(L10n.countDots(bridge.lightCount)) else Fact(L10n.settingsLights, bridge.lightCount.toString())
        if (named) {
            Spacer(Modifier.height(6.dp))
            Text(
                text = when (bridge.state) {
                    BridgeState.ASKING -> L10n.homeLoadingLights
                    BridgeState.REACHABLE -> L10n.bridgeStateReachable
                    BridgeState.UNREACHABLE -> L10n.bridgeStateUnreachable
                    BridgeState.NEEDS_PAIRING -> L10n.bridgeStateNeedsPairing
                },
                style = MaterialTheme.typography.bodyMedium,
                fontWeight = FontWeight.SemiBold,
                color = when (bridge.state) {
                    BridgeState.UNREACHABLE, BridgeState.NEEDS_PAIRING -> DotColors.Danger
                    else -> DotColors.TextDim
                },
            )
        }
        Spacer(Modifier.height(12.dp))
        Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            if (!demo) {
                when {
                    named && bridge.state == BridgeState.NEEDS_PAIRING -> OutlinedButton(
                        onClick = onPairAgain,
                        modifier = Modifier.weight(1f),
                    ) { Text(L10n.homePairAgain) }
                    else -> OutlinedButton(
                        onClick = onRefresh,
                        enabled = !bridge.refreshing,
                        modifier = Modifier.weight(1f),
                    ) {
                        Text(
                            when {
                                bridge.refreshing -> L10n.settingsRefreshing
                                named && bridge.state == BridgeState.UNREACHABLE -> L10n.commonTryAgain
                                else -> L10n.settingsRefreshShort
                            },
                        )
                    }
                }
            }
            OutlinedButton(
                onClick = onDisconnect,
                modifier = Modifier.weight(1f),
            ) { Text(L10n.settingsDisconnect, color = DotColors.Danger) }
        }
        if (problem != null) {
            Spacer(Modifier.height(10.dp))
            Text(text = problem, style = MaterialTheme.typography.bodySmall, color = DotColors.Danger)
        }
    }
}

@Composable
private fun SectionTitle(text: String) {
    Text(
        text = text,
        style = MaterialTheme.typography.titleMedium,
        fontWeight = FontWeight.SemiBold,
        color = DotColors.Text,
    )
}

@Composable
private fun Note(text: String) {
    Text(text = text, style = MaterialTheme.typography.bodyMedium, color = DotColors.TextDim)
}

@Composable
private fun Fact(label: String, value: String) {
    Row(Modifier.fillMaxWidth().padding(vertical = 3.dp)) {
        Text(
            text = label,
            style = MaterialTheme.typography.bodyMedium,
            color = DotColors.TextDim,
            modifier = Modifier.width(96.dp),
        )
        Text(
            text = value,
            style = MaterialTheme.typography.bodyMedium,
            color = DotColors.Text,
            modifier = Modifier.weight(1f),
        )
    }
}

/** Light, dark, or as the device is: three words side by side, one of them chosen. */
@Composable
private fun AppearanceChoice(chosen: Appearance, onChoose: (Appearance) -> Unit) {
    val options = Appearance.entries
    SingleChoiceSegmentedButtonRow(Modifier.fillMaxWidth()) {
        options.forEachIndexed { index, option ->
            val shape = SegmentedButtonDefaults.itemShape(index = index, count = options.size)
            SegmentedButton(
                selected = option == chosen,
                onClick = { onChoose(option) },
                modifier = Modifier.focusEdge(shape, color = if (option == chosen) DotColors.OnAccent else Color.Unspecified),
                shape = shape,
                colors = SegmentedButtonDefaults.colors(
                    activeContainerColor = DotColors.Accent,
                    activeContentColor = DotColors.OnAccent,
                    activeBorderColor = DotColors.Accent,
                    inactiveContainerColor = DotColors.Surface,
                    inactiveContentColor = DotColors.Text,
                    inactiveBorderColor = DotColors.TextDim.copy(alpha = 0.45f),
                ),
                // No tick: the fill shows the choice, and the three words keep their width.
                icon = {},
            ) {
                Text(
                    text = when (option) {
                        Appearance.SYSTEM -> L10n.settingsAppearanceSystem
                        Appearance.LIGHT -> L10n.settingsAppearanceLight
                        Appearance.DARK -> L10n.settingsAppearanceDark
                    },
                )
            }
        }
    }
}

/** A setting with its switch; the whole row is the control, so it is easy to hit and reads as one item. */
@Composable
private fun SwitchRow(title: String, detail: String, checked: Boolean, onChange: (Boolean) -> Unit) {
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .focusEdge(RoundedCornerShape(14.dp), outset = 8.dp)
            .toggleable(value = checked, role = Role.Switch, onValueChange = onChange)
            .padding(vertical = 8.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Column(Modifier.weight(1f)) {
            Text(text = title, style = MaterialTheme.typography.bodyLarge, color = DotColors.Text)
            Text(text = detail, style = MaterialTheme.typography.bodySmall, color = DotColors.TextDim)
        }
        Spacer(Modifier.width(12.dp))
        Switch(
            checked = checked,
            onCheckedChange = null,
            colors = SwitchDefaults.colors(
                checkedThumbColor = DotColors.OnAccent,
                checkedTrackColor = DotColors.Accent,
            ),
        )
    }
}
