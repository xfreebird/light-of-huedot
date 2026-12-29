package com.lightofdot.app.ui

import androidx.compose.animation.core.EaseOut
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.tween
import androidx.compose.foundation.LocalIndication
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.collectIsFocusedAsState
import androidx.compose.foundation.interaction.collectIsHoveredAsState
import androidx.compose.foundation.interaction.collectIsPressedAsState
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
import androidx.compose.foundation.layout.heightIn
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
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.lerp
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.zIndex
import com.lightofdot.app.AppViewModel
import com.lightofdot.app.R
import com.lightofdot.app.Screen
import com.lightofdot.app.l10n.L10n
import com.lightofdot.app.shows.ShowCatalog
import com.lightofdot.app.shows.ShowConfig

/**
 * The built-in shows and the user's own, where they will play, and what is playing now, in every place that
 * is. [grid] is how far the cards are scrolled; it is kept by whoever shows this screen, so that coming back
 * from a show finds the cards where they were left.
 */
@Composable
fun HomeScreen(vm: AppViewModel, grid: LazyGridState) {
    var choosingGroup by rememberSaveable { mutableStateOf(false) }
    var addingFromLink by rememberSaveable { mutableStateOf(false) }
    val ownShows = vm.customShows.map { it.toConfig() }

    // The layout follows the window, not the device, so split-screen and resized windows get the right one too.
    BoxWithConstraints(Modifier.fillMaxSize()) {
        val columns = homeColumnsFor(maxWidth.value)
        // In a low window the heading scrolls away with the cards, so they are not squeezed into a strip.
        val short = maxHeight < ShortWindowHeight

        Column(Modifier.fillMaxSize()) {
            if (!short) {
                HomeTop(vm = vm, onChoose = { choosingGroup = true }, edge = 16.dp)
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
                        HomeTop(vm = vm, onChoose = { choosingGroup = true }, edge = 0.dp)
                    }
                }
                items(ShowCatalog.all, key = { it.id }) { show ->
                    ShowCard(
                        show = show,
                        playing = vm.isPlaying(show.id),
                        onClick = { vm.open(Screen.Show(show.id)) },
                    )
                }
                item(key = "your-shows", span = { GridItemSpan(maxLineSpan) }) {
                    YourShowsHeader(empty = ownShows.isEmpty())
                }
                items(ownShows, key = { it.id }) { show ->
                    ShowCard(
                        show = show,
                        playing = vm.isPlaying(show.id),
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

            if (vm.anythingPlays) {
                // Across a wide window the bar would be a long empty strip, so it stays compact and centred.
                Box(Modifier.fillMaxWidth(), contentAlignment = Alignment.Center) {
                    NowPlayingPanel(vm = vm, modifier = Modifier.widthIn(max = ContentMaxWidth))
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

    if (choosingGroup) PlaceSheet(vm = vm, onDismiss = { choosingGroup = false })
}

/**
 * The app's name, the way to Settings, where shows play, and what is wrong if something is. [edge] is the room
 * to leave at the sides: none when the grid around it already keeps its own.
 */
@Composable
private fun HomeTop(vm: AppViewModel, onChoose: () -> Unit, edge: Dp) {
    Column(Modifier.fillMaxWidth()) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .padding(start = edge + 4.dp, end = if (edge > 8.dp) edge - 8.dp else 0.dp, top = 8.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Wordmark(modifier = Modifier.weight(1f))
            IconButton(onClick = { vm.open(Screen.Settings) }, modifier = Modifier.keepsFocus("settings")) {
                Icon(
                    painter = painterResource(R.drawable.ic_settings),
                    contentDescription = L10n.settingsTitle,
                    tint = DotColors.Text,
                )
            }
        }

        // Says where shows will play; opens the place picker when there is a choice.
        PlaceChip(
            vm = vm,
            onChoose = onChoose,
            modifier = Modifier.padding(start = edge + 4.dp, top = 8.dp, end = edge + 4.dp),
        )

        // What is wrong, and the way out. With several bridges the message names the one it is about.
        val trouble = vm.trouble
        if (trouble != null) {
            val bridgeToPair = trouble.bridgeId?.takeIf { trouble.pairAgain }
            ErrorBanner(
                message = trouble.message,
                action = when {
                    bridgeToPair != null -> L10n.homePairAgain
                    vm.refreshing -> L10n.homeTrying
                    else -> L10n.commonTryAgain
                },
                enabled = bridgeToPair != null || !vm.refreshing,
                onAction = { if (bridgeToPair != null) vm.pairAgain(bridgeToPair) else vm.refresh() },
                modifier = Modifier.padding(start = edge, top = 12.dp, end = edge),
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

/**
 * A show's tile. Under a mouse, a trackpad or a pen that hovers it rises a little and lights up, and it
 * sinks while it is pressed there (spec/tiles.md, [TileLook]); a finger changes nothing about it. Hovering
 * starts nothing.
 */
@Composable
private fun ShowCard(show: ShowConfig, playing: Boolean, onClick: () -> Unit) {
    val shape = RoundedCornerShape(20.dp)
    val interactions = remember { MutableInteractionSource() }
    val hovered by interactions.collectIsHoveredAsState()
    val pressed by interactions.collectIsPressedAsState()
    val focused by interactions.collectIsFocusedAsState()
    val look = TileLook.of(hovered, pressed, focused, animations = rememberAnimationsEnabled())
    val change = tween<Float>(TileLook.CHANGE_MS, easing = EaseOut)
    val scale by animateFloatAsState(look.scale, change, label = "tile size")
    val light by animateFloatAsState(if (look.lit) TileLook.EDGE_MIX else 0f, change, label = "tile edge")
    val lift by animateFloatAsState(if (look.raised) 1f else 0f, change, label = "tile shadow")
    val edge = lerp(if (playing) DotColors.Accent else DotColors.Outline, DotColors.Text, light)
    Column(
        modifier = Modifier
            .fillMaxWidth()
            // A tile that has grown lies over its neighbours.
            .zIndex(if (look.scale > 1f || look.raised) 1f else 0f)
            .graphicsLayer {
                scaleX = scale
                scaleY = scale
                shadowElevation = RAISED_SHADOW.toPx() * lift
                this.shape = shape
                clip = true
            }
            .background(DotColors.Surface)
            .border(1.5.dp, edge, shape)
            .keepsFocus("show:${show.id}")
            .clickable(
                interactionSource = interactions,
                indication = LocalIndication.current,
                onClickLabel = L10n.homeOpenShow(show.name),
                role = Role.Button,
                onClick = onClick,
            ),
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

/** How deep the shadow of a tile under a pointer is. A tile at rest has none. */
private val RAISED_SHADOW = 14.dp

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
            .keepsFocus("action:$title")
            .focusEdge(shape)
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

/**
 * What is playing, at the foot of the home screen. With one show in the current place it is the one bar it
 * always was. With shows in several places, or one playing somewhere else than the current place, each place
 * has a bar that says where, with its own Stop, and above them is "Stop all".
 */
@Composable
private fun NowPlayingPanel(vm: AppViewModel, modifier: Modifier = Modifier) {
    // What the app plays and what a bridge carries on by itself, in the order the shows were started.
    val rows = (
        vm.sessions.map { PlayingRow(it.place.key, vm.nameOf(it.place), it.config, it.startedAtMs, paused = it.pausedByUser) } +
            vm.carried.mapNotNull { place ->
                vm.showFor(place.showId)?.let { PlayingRow(place.key, place.placeName, it, place.startedAtMs, onBridge = true) }
            }
        ).sortedBy { it.startedAtMs }
    val plain = rows.size == 1 && rows[0].placeKey == vm.currentPlace?.key
    Column(
        modifier = modifier
            .fillMaxWidth()
            .padding(start = 16.dp, end = 16.dp, bottom = 12.dp)
            .clip(RoundedCornerShape(20.dp))
            .background(DotColors.SurfaceHigh),
    ) {
        if (rows.size > 1) {
            Row(
                modifier = Modifier.fillMaxWidth().padding(start = 16.dp, top = 4.dp, end = 8.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Text(
                    text = L10n.playingInPlaces(rows.size),
                    style = MaterialTheme.typography.labelLarge,
                    color = DotColors.TextDim,
                    modifier = Modifier.weight(1f).semantics { heading() },
                )
                TextButton(onClick = { vm.stopAll() }) { Text(L10n.playingStopAll) }
            }
        }
        // More places than fit scroll inside the panel, so the cards above keep their room.
        Column(Modifier.heightIn(max = 190.dp).verticalScroll(rememberScrollState())) {
            for (row in rows) {
                key(row.placeKey) {
                    // Where Playing or Paused would stand, a place its bridge carries on says so.
                    val state = when {
                        row.onBridge -> L10n.commonOnTheBridge
                        row.paused -> L10n.commonPaused
                        else -> null
                    }
                    NowPlayingRow(
                        show = row.show,
                        label = when {
                            plain -> state ?: L10n.homeNowPlaying
                            state != null -> L10n.commonTwoParts(row.place, state)
                            else -> row.place
                        },
                        paused = row.paused,
                        stopLabel = L10n.playingStopIn(row.show.name, row.place),
                        onOpen = {
                            // The show's screen acts on the current place, so the place it plays in becomes that.
                            vm.choosePlace(row.placeKey)
                            vm.open(Screen.Show(row.show.id))
                        },
                        onStop = { vm.stopShow(row.placeKey) },
                    )
                }
            }
        }
    }
}

/** One place with a show: played by the app, paused by the person, or carried on by its bridge. */
private class PlayingRow(
    val placeKey: String,
    val place: String,
    val show: ShowConfig,
    val startedAtMs: Long,
    val paused: Boolean = false,
    val onBridge: Boolean = false,
)

@Composable
private fun NowPlayingRow(
    show: ShowConfig,
    label: String,
    paused: Boolean,
    stopLabel: String,
    onOpen: () -> Unit,
    onStop: () -> Unit,
) {
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .keepsFocus("playing:$label")
            .focusEdge(RoundedCornerShape(20.dp))
            .clickable(onClickLabel = L10n.homeOpenShow(show.name), role = Role.Button, onClick = onOpen)
            .padding(start = 12.dp, top = 8.dp, end = 8.dp, bottom = 8.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        PulsingDot(diameter = 30.dp, active = !paused)
        Spacer(Modifier.width(10.dp))
        Column(Modifier.weight(1f)) {
            Text(
                text = label,
                style = MaterialTheme.typography.labelSmall,
                color = DotColors.TextDim,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
            Text(
                text = show.name,
                style = MaterialTheme.typography.titleMedium,
                fontWeight = FontWeight.SemiBold,
                color = DotColors.Text,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
        }
        TextButton(onClick = onStop, modifier = Modifier.semantics { contentDescription = stopLabel }) {
            Icon(painter = painterResource(R.drawable.ic_stop), contentDescription = null, tint = DotColors.Accent)
            Spacer(Modifier.width(4.dp))
            Text(L10n.commonStop)
        }
    }
}
