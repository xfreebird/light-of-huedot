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
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.SegmentedButton
import androidx.compose.material3.SegmentedButtonDefaults
import androidx.compose.material3.SingleChoiceSegmentedButtonRow
import androidx.compose.material3.Switch
import androidx.compose.material3.SwitchDefaults
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import com.lightofdot.app.AppViewModel
import com.lightofdot.app.core.Appearance
import com.lightofdot.app.l10n.L10n

@Composable
fun SettingsScreen(vm: AppViewModel) {
    var confirmDisconnect by rememberSaveable { mutableStateOf(false) }
    val context = LocalContext.current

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
            val paired = vm.bridge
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
            } else if (paired != null) {
                Panel {
                    SectionTitle(L10n.hueBridge)
                    Spacer(Modifier.height(8.dp))
                    Fact(L10n.commonName, paired.name)
                    Fact(L10n.commonIpAddress, paired.host)
                    Fact("ID", paired.id.uppercase())
                    Fact(L10n.settingsLights, vm.lights.count { it.supportsDimming }.toString())
                    Spacer(Modifier.height(12.dp))
                    Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                        OutlinedButton(
                            onClick = { vm.refresh() },
                            enabled = !vm.refreshing,
                            modifier = Modifier.weight(1f),
                        ) { Text(if (vm.refreshing) L10n.settingsRefreshing else L10n.settingsRefreshShort) }
                        OutlinedButton(
                            onClick = { confirmDisconnect = true },
                            modifier = Modifier.weight(1f),
                        ) { Text(L10n.settingsDisconnect, color = DotColors.Danger) }
                    }
                    val problem = vm.errorMessage
                    if (problem != null) {
                        Spacer(Modifier.height(10.dp))
                        Text(text = problem, style = MaterialTheme.typography.bodySmall, color = DotColors.Danger)
                    }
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
            }

            Panel {
                SectionTitle(L10n.settingsGoodToKnow)
                Spacer(Modifier.height(6.dp))
                if (vm.canNotify) {
                    Note(L10n.settingsBackgroundNote)
                } else {
                    // Without its notification a show has no Stop button outside the app, so it waits instead.
                    Note(L10n.settingsNotificationsOffNote)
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

    if (confirmDisconnect) {
        AlertDialog(
            onDismissRequest = { confirmDisconnect = false },
            containerColor = DotColors.Surface,
            title = { Text(L10n.settingsDisconnectTitle) },
            text = {
                Text(L10n.settingsDisconnectMessage)
            },
            confirmButton = {
                TextButton(
                    onClick = {
                        confirmDisconnect = false
                        vm.disconnectBridge()
                    },
                ) { Text(L10n.settingsDisconnect, color = DotColors.Danger) }
            },
            dismissButton = { TextButton(onClick = { confirmDisconnect = false }) { Text(L10n.commonCancel) } },
        )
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
            SegmentedButton(
                selected = option == chosen,
                onClick = { onChoose(option) },
                shape = SegmentedButtonDefaults.itemShape(index = index, count = options.size),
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
