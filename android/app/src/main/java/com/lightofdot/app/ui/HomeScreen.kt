package com.lightofdot.app.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.GridItemSpan
import androidx.compose.foundation.lazy.grid.LazyGridState
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.ModalBottomSheetProperties
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import com.lightofdot.app.AppViewModel
import com.lightofdot.app.R
import com.lightofdot.app.Screen
import com.lightofdot.app.hue.GroupKind
import com.lightofdot.app.hue.HueGroup
import com.lightofdot.app.l10n.L10n
import com.lightofdot.app.shows.ShowCatalog
import com.lightofdot.app.shows.ShowConfig

/**
 * The built-in shows and the user's own, where they will play, and what is playing now. [grid] is how far
 * the cards are scrolled; it is kept by whoever shows this screen, so that coming back from a show finds
 * the cards where they were left.
 */
@Composable
fun HomeScreen(vm: AppViewModel, grid: LazyGridState) {
    var choosingGroup by rememberSaveable { mutableStateOf(false) }
    var addingFromLink by rememberSaveable { mutableStateOf(false) }
    val canChoose = !vm.demo && vm.groups.isNotEmpty()
    val ownShows = vm.customShows.map { it.toConfig() }

    // The layout follows the window, not the device, so split-screen and resized windows get the right one too.
    BoxWithConstraints(Modifier.fillMaxSize()) {
        val columns = homeColumnsFor(maxWidth.value)
        // In a low window the heading scrolls away with the cards, so they are not squeezed into a strip.
        val short = maxHeight < ShortWindowHeight

        Column(Modifier.fillMaxSize()) {
            if (!short) {
                HomeTop(vm = vm, canChoose = canChoose, onChoose = { choosingGroup = true }, edge = 16.dp)
            }

            LazyVerticalGrid(
                columns = GridCells.Fixed(columns),
                state = grid,
                modifier = Modifier.weight(1f).fillMaxWidth(),
                contentPadding = PaddingValues(16.dp),
                horizontalArrangement = Arrangement.spacedBy(12.dp),
                verticalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                if (short) {
                    item(key = "top", span = { GridItemSpan(maxLineSpan) }) {
                        HomeTop(vm = vm, canChoose = canChoose, onChoose = { choosingGroup = true }, edge = 0.dp)
                    }
                }
                items(ShowCatalog.all, key = { it.id }) { show ->
                    ShowCard(
                        show = show,
                        playing = vm.activeShowId == show.id,
                        onClick = { vm.open(Screen.Show(show.id)) },
                    )
                }
                item(key = "your-shows", span = { GridItemSpan(maxLineSpan) }) {
                    YourShowsHeader(empty = ownShows.isEmpty())
                }
                items(ownShows, key = { it.id }) { show ->
                    ShowCard(
                        show = show,
                        playing = vm.activeShowId == show.id,
                        onClick = { vm.open(Screen.Show(show.id)) },
                    )
                }
                item(key = "new-show") {
                    ActionCard(
                        icon = R.drawable.ic_add,
                        title = L10n.homeNewShow,
                        line = L10n.homeNewShowHint,
                        clickLabel = L10n.homeCreateNewShow,
                        onClick = { vm.openEditor(null) },
                    )
                }
                item(key = "add-from-link") {
                    ActionCard(
                        icon = R.drawable.ic_link,
                        title = L10n.importAction,
                        line = L10n.importPrompt,
                        clickLabel = L10n.importAction,
                        onClick = { addingFromLink = true },
                    )
                }
            }

            val activeId = vm.activeShowId
            val active = if (activeId != null) vm.showFor(activeId) else null
            if (active != null) {
                // Across a wide window the bar would be a long empty strip, so it stays compact and centred.
                Box(Modifier.fillMaxWidth(), contentAlignment = Alignment.Center) {
                    NowPlayingBar(
                        show = active,
                        onOpen = { vm.open(Screen.Show(active.id)) },
                        onStop = { vm.stopShow() },
                        modifier = Modifier.widthIn(max = ContentMaxWidth),
                    )
                }
            }
        }
    }

    if (addingFromLink) {
        ImportPrompt(
            onLink = { link ->
                addingFromLink = false
                vm.receiveLink(link)
            },
            onDismiss = { addingFromLink = false },
        )
    }

    if (choosingGroup) {
        GroupSheet(
            groups = vm.groups,
            selectedId = vm.selectedGroup?.id,
            onPick = { group ->
                vm.selectGroup(group.id)
                choosingGroup = false
            },
            onDismiss = { choosingGroup = false },
        )
    }
}

/** Says where shows will play; opens the room picker when there is a choice. */
/**
 * The app's name, the way to Settings, where shows play, and what is wrong if something is. [edge] is the room
 * to leave at the sides: none when the grid around it already keeps its own.
 */
@Composable
private fun HomeTop(vm: AppViewModel, canChoose: Boolean, onChoose: () -> Unit, edge: Dp) {
    Column(Modifier.fillMaxWidth()) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .padding(start = edge + 4.dp, end = if (edge > 8.dp) edge - 8.dp else 0.dp, top = 8.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Wordmark(modifier = Modifier.weight(1f))
            IconButton(onClick = { vm.open(Screen.Settings) }) {
                Icon(
                    painter = painterResource(R.drawable.ic_settings),
                    contentDescription = L10n.settingsTitle,
                    tint = DotColors.Text,
                )
            }
        }

        TargetChip(
            label = vm.targetLabel,
            enabled = canChoose,
            onClick = onChoose,
            modifier = Modifier.padding(start = edge + 4.dp, top = 8.dp, end = edge + 4.dp),
        )

        val problem = vm.errorMessage
        if (problem != null) {
            ErrorBanner(
                message = problem,
                action = when {
                    vm.needsPairing -> L10n.homePairAgain
                    vm.refreshing -> L10n.homeTrying
                    else -> L10n.commonTryAgain
                },
                enabled = vm.needsPairing || !vm.refreshing,
                onAction = { if (vm.needsPairing) vm.disconnectBridge() else vm.refresh() },
                modifier = Modifier.padding(start = edge, top = 12.dp, end = edge),
            )
        }
    }
}

@Composable
private fun TargetChip(label: String, enabled: Boolean, onClick: () -> Unit, modifier: Modifier = Modifier) {
    Row(
        modifier = modifier
            .clip(RoundedCornerShape(50))
            .background(DotColors.Surface)
            .clickable(
                enabled = enabled,
                onClickLabel = L10n.homeChoosePlaceHint,
                role = Role.Button,
                onClick = onClick,
            )
            .padding(horizontal = 16.dp, vertical = 10.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(
            text = label,
            style = MaterialTheme.typography.labelLarge,
            color = DotColors.Text,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
        )
        if (enabled) {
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

@Composable
private fun ErrorBanner(
    message: String,
    action: String,
    enabled: Boolean,
    onAction: () -> Unit,
    modifier: Modifier = Modifier,
) {
    Row(
        modifier = modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(16.dp))
            .background(DotColors.Surface)
            .border(1.dp, DotColors.Danger.copy(alpha = 0.6f), RoundedCornerShape(16.dp))
            .padding(start = 14.dp, top = 6.dp, end = 6.dp, bottom = 6.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(
            text = message,
            style = MaterialTheme.typography.bodyMedium,
            color = DotColors.Text,
            modifier = Modifier.weight(1f),
        )
        TextButton(onClick = onAction, enabled = enabled) {
            Text(action)
        }
    }
}

@Composable
private fun ShowCard(show: ShowConfig, playing: Boolean, onClick: () -> Unit) {
    val shape = RoundedCornerShape(20.dp)
    Column(
        modifier = Modifier
            .fillMaxWidth()
            .clip(shape)
            .background(DotColors.Surface)
            .border(1.5.dp, if (playing) DotColors.Accent else DotColors.Outline, shape)
            .clickable(onClickLabel = L10n.homeOpenShow(show.name), role = Role.Button, onClick = onClick),
    ) {
        // The card's own clip rounds the picture's top corners.
        ShowIllustration(show = show, modifier = Modifier.fillMaxWidth())
        CardText(
            title = show.name,
            // While the show plays, the line says so instead of the tagline.
            line = if (playing) L10n.commonPlaying else show.tagline,
            highlighted = playing,
        )
    }
}

/** The name and a two-line second line, the same height on every card so the grid stays even. */
@Composable
private fun CardText(title: String, line: String, highlighted: Boolean) {
    Column(Modifier.padding(start = 14.dp, top = 10.dp, end = 14.dp, bottom = 12.dp)) {
        Text(
            text = title,
            style = MaterialTheme.typography.titleMedium,
            fontWeight = FontWeight.SemiBold,
            color = DotColors.Text,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
        )
        Text(
            text = line,
            style = MaterialTheme.typography.bodySmall,
            fontWeight = if (highlighted) FontWeight.SemiBold else FontWeight.Normal,
            color = if (highlighted) DotColors.Accent else DotColors.TextDim,
            minLines = 2,
            maxLines = 2,
            overflow = TextOverflow.Ellipsis,
        )
    }
}

/** Starts the part of the grid that holds the shows the user made. */
@Composable
private fun YourShowsHeader(empty: Boolean) {
    Column(Modifier.fillMaxWidth().padding(start = 4.dp, top = 12.dp, end = 4.dp)) {
        Text(
            text = L10n.homeYourShows,
            style = MaterialTheme.typography.titleLarge,
            fontWeight = FontWeight.SemiBold,
            color = DotColors.Text,
            modifier = Modifier.semantics { heading() },
        )
        if (empty) {
            Text(
                text = L10n.homeYourShowsHint,
                style = MaterialTheme.typography.bodyMedium,
                color = DotColors.TextDim,
            )
        }
    }
}

/**
 * The cards at the end of the grid that add a show: one opens the editor on a new show, one takes a show
 * from a link. Laid out like a show card so they line up.
 */
@Composable
private fun ActionCard(icon: Int, title: String, line: String, clickLabel: String, onClick: () -> Unit) {
    val shape = RoundedCornerShape(20.dp)
    Column(
        modifier = Modifier
            .fillMaxWidth()
            .clip(shape)
            .border(1.5.dp, DotColors.TextDim.copy(alpha = 0.45f), shape)
            .clickable(onClickLabel = clickLabel, role = Role.Button, onClick = onClick),
    ) {
        Box(
            modifier = Modifier.fillMaxWidth().aspectRatio(1.5f),
            contentAlignment = Alignment.Center,
        ) {
            Icon(
                painter = painterResource(icon),
                contentDescription = null,
                tint = DotColors.Accent,
                modifier = Modifier.size(40.dp),
            )
        }
        CardText(title = title, line = line, highlighted = false)
    }
}

@Composable
private fun NowPlayingBar(show: ShowConfig, onOpen: () -> Unit, onStop: () -> Unit, modifier: Modifier = Modifier) {
    Row(
        modifier = modifier
            .fillMaxWidth()
            .padding(start = 16.dp, end = 16.dp, bottom = 12.dp)
            .clip(RoundedCornerShape(20.dp))
            .background(DotColors.SurfaceHigh)
            .clickable(onClickLabel = L10n.homeOpenShow(show.name), role = Role.Button, onClick = onOpen)
            .padding(start = 12.dp, top = 8.dp, end = 8.dp, bottom = 8.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        PulsingDot(diameter = 30.dp)
        Spacer(Modifier.width(10.dp))
        Column(Modifier.weight(1f)) {
            Text(text = L10n.homeNowPlaying, style = MaterialTheme.typography.labelSmall, color = DotColors.TextDim)
            Text(
                text = show.name,
                style = MaterialTheme.typography.titleMedium,
                fontWeight = FontWeight.SemiBold,
                color = DotColors.Text,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
        }
        TextButton(onClick = onStop) {
            Icon(painter = painterResource(R.drawable.ic_stop), contentDescription = null, tint = DotColors.Accent)
            Spacer(Modifier.width(4.dp))
            Text(L10n.commonStop)
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun GroupSheet(
    groups: List<HueGroup>,
    selectedId: String?,
    onPick: (HueGroup) -> Unit,
    onDismiss: () -> Unit,
) {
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
            for (group in groups) {
                val selected = group.id == selectedId
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .clickable(role = Role.Button, onClick = { onPick(group) })
                        .padding(horizontal = 24.dp, vertical = 12.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Column(Modifier.weight(1f)) {
                        Text(
                            text = group.name,
                            style = MaterialTheme.typography.bodyLarge,
                            color = if (selected) DotColors.Accent else DotColors.Text,
                        )
                        Text(
                            text = L10n.commonTwoParts(kindName(group.kind), AppViewModel.lightCount(group.lightIds.size)),
                            style = MaterialTheme.typography.bodySmall,
                            color = DotColors.TextDim,
                        )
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
