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
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.lightofdot.app.AppViewModel
import com.lightofdot.app.R
import com.lightofdot.app.hue.GroupKind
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
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun PlaceSheet(vm: AppViewModel, onDismiss: () -> Unit) {
    val selectedId = vm.currentPlace?.id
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
        Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).padding(bottom = 24.dp)) {
            Text(
                text = L10n.homePlacePickerTitle,
                style = MaterialTheme.typography.titleMedium,
                fontWeight = FontWeight.SemiBold,
                color = DotColors.Text,
                modifier = Modifier.padding(horizontal = 24.dp, vertical = 8.dp),
            )
            for (place in vm.allPlaces) {
                val selected = place.id == selectedId
                val playing = vm.sessionIn(place.id)
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .clickable(
                            role = Role.Button,
                            onClick = {
                                vm.choosePlace(place.id)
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
                                kindName(place.kind),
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
                        }
                    }
                    if (selected) Dot(diameter = 22.dp, color = DotColors.Accent, level = 1f)
                }
            }
        }
    }
}

private fun kindName(kind: GroupKind): String = when (kind) {
    GroupKind.HOME -> L10n.placeWholeHome
    GroupKind.ROOM -> L10n.placeRoom
    GroupKind.ZONE -> L10n.placeZone
}
