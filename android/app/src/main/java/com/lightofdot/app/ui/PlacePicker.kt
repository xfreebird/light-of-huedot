package com.lightofdot.app.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.ModalBottomSheetProperties
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.lightofdot.app.AppViewModel
import com.lightofdot.app.BridgeState
import com.lightofdot.app.BridgeStatus
import com.lightofdot.app.R
import com.lightofdot.app.hue.GroupKind
import com.lightofdot.app.hue.HueGroup
import com.lightofdot.app.l10n.L10n

/**
 * Says where a show plays when Play is pressed: the current place. With more than one place to choose from
 * it opens the place picker.
 */
@Composable
fun PlaceChip(vm: AppViewModel, onChoose: () -> Unit, modifier: Modifier = Modifier) {
    val canChoose = vm.allPlaces.size > 1
    Row(
        modifier = modifier
            .clip(RoundedCornerShape(50))
            .background(DotColors.Surface)
            .keepsFocus("place")
            .focusEdge(RoundedCornerShape(50))
            .clickable(
                enabled = canChoose,
                onClickLabel = L10n.homeChoosePlaceHint,
                role = Role.Button,
                onClick = onChoose,
            )
            .padding(horizontal = 16.dp, vertical = 10.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(
            text = vm.targetLabel,
            style = MaterialTheme.typography.labelLarge,
            color = DotColors.Text,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
            modifier = Modifier.weight(1f, fill = false),
        )
        if (canChoose) {
            Spacer(Modifier.width(4.dp))
            Icon(
                painter = painterResource(R.drawable.ic_expand),
                contentDescription = null,
                tint = DotColors.TextDim,
                modifier = Modifier.size(18.dp),
            )
        }
    }
}

/**
 * The place picker: every room, zone and the whole home, with the show that plays there if one does. Picking
 * a place makes it the current one and stops nothing; shows keep playing where they are.
 *
 * With several bridges the places are listed bridge by bridge, in the order the bridges were paired, each
 * under its name (spec/bridges.md). A bridge that cannot be reached has no places for as long as that lasts,
 * and says so under its name. With one bridge the list is what it always was.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun PlaceSheet(vm: AppViewModel, onDismiss: () -> Unit) {
    val selectedKey = vm.currentPlace?.key
    val list = vm.placeList
    val bridges = if (list.several) vm.bridges.associateBy { it.id } else emptyMap()
    // The sheet lies over the page in a window of its own, and that window decides how the system bars are
    // drawn while it is up: dark icons on a light page, light ones on a dark page.
    val lightBars = !DotColors.IsDark
    ModalBottomSheet(
        onDismissRequest = onDismiss,
        containerColor = DotColors.Surface,
        properties = ModalBottomSheetProperties(
            isAppearanceLightStatusBars = lightBars,
            isAppearanceLightNavigationBars = lightBars,
        ),
    ) {
        // The sheet's window closes on Back by itself, and on Escape because of this.
        Column(Modifier.fillMaxWidth().escapeCloses(onDismiss).verticalScroll(rememberScrollState()).padding(bottom = 24.dp)) {
            Text(
                text = L10n.homePlacePickerTitle,
                style = MaterialTheme.typography.titleMedium,
                fontWeight = FontWeight.SemiBold,
                color = DotColors.Text,
                modifier = Modifier.padding(horizontal = 24.dp, vertical = 8.dp),
            )
            for (section in list.sections) {
                if (list.several) BridgeHeading(name = section.name, status = bridges[section.bridgeId])
                for (place in section.places) {
                    PlaceRow(vm, place, several = list.several, selected = place.key == selectedKey, onDismiss = onDismiss)
                }
            }
        }
    }
}

/** The name of a bridge over its places, and what is wrong with it when its places cannot be listed. */
@Composable
private fun BridgeHeading(name: String, status: BridgeStatus?) {
    Column(Modifier.fillMaxWidth().padding(start = 24.dp, top = 14.dp, end = 24.dp, bottom = 2.dp)) {
        Text(
            text = name,
            style = MaterialTheme.typography.labelLarge,
            color = DotColors.TextDim,
            modifier = Modifier.semantics { heading() },
        )
        val wrong = when (status?.state) {
            BridgeState.UNREACHABLE -> L10n.bridgeStateUnreachable
            BridgeState.NEEDS_PAIRING -> L10n.bridgeStateNeedsPairing
            BridgeState.ASKING -> L10n.homeLoadingLights
            else -> null
        }
        if (wrong != null) {
            Text(
                text = wrong,
                style = MaterialTheme.typography.bodySmall,
                color = if (status?.state == BridgeState.ASKING) DotColors.TextDim else DotColors.Danger,
            )
        }
    }
}

/** One place: what it is, how many lights it has, and the show that plays there if one does. */
@Composable
private fun PlaceRow(vm: AppViewModel, place: HueGroup, several: Boolean, selected: Boolean, onDismiss: () -> Unit) {
    val playing = vm.sessionIn(place.key)
    val carried = vm.carriedIn(place.key)
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .focusEdge(RoundedCornerShape(14.dp))
            .clickable(
                role = Role.Button,
                onClick = {
                    vm.choosePlace(place.key)
                    onDismiss()
                },
            )
            .padding(horizontal = 24.dp, vertical = 12.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Column(Modifier.weight(1f)) {
            Text(
                text = place.name,
                style = MaterialTheme.typography.bodyLarge,
                color = if (selected) DotColors.Accent else DotColors.Text,
            )
            Text(
                text = L10n.commonTwoParts(
                    kindName(place.kind, several),
                    if (vm.demo) L10n.countDots(place.lightIds.size) else AppViewModel.lightCount(place.lightIds.size),
                ),
                style = MaterialTheme.typography.bodySmall,
                color = DotColors.TextDim,
            )
            if (playing != null) {
                Text(
                    text = L10n.commonTwoParts(
                        if (playing.pausedByUser) L10n.commonPaused else L10n.commonPlaying,
                        playing.config.name,
                    ),
                    style = MaterialTheme.typography.bodySmall,
                    fontWeight = FontWeight.SemiBold,
                    color = DotColors.Accent,
                )
            } else if (carried != null) {
                // The bridge carries the show on by itself. It counts as playing.
                Text(
                    text = L10n.commonTwoParts(L10n.commonOnTheBridge, vm.showFor(carried.showId)?.name ?: carried.showName),
                    style = MaterialTheme.typography.bodySmall,
                    fontWeight = FontWeight.SemiBold,
                    color = DotColors.Accent,
                )
            }
        }
        if (selected) Dot(diameter = 22.dp, color = DotColors.Accent, level = 1f)
    }
}

/** What kind of place it is. With several bridges no one of them is the whole home: it has all its own lights. */
private fun kindName(kind: GroupKind, several: Boolean): String = when (kind) {
    GroupKind.HOME -> if (several) L10n.hueAllLights else L10n.placeWholeHome
    GroupKind.ROOM -> L10n.placeRoom
    GroupKind.ZONE -> L10n.placeZone
}
