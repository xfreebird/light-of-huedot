package com.lightofdot.app.widget

import com.lightofdot.app.l10n.L10n
import com.lightofdot.app.playback.NotificationContent
import com.lightofdot.app.playback.NowPlaying
import com.lightofdot.app.playback.PlayingStatus
import com.lightofdot.app.shows.ShowConfig

/** The two widgets of spec/widgets.md, and the shows each has until the person chooses. */
enum class WidgetKind(val defaults: List<String>) {
    SHOW(listOf("campfire")),
    SHOWS(listOf("campfire", "sunset", "ocean", "aurora")),
}

/**
 * What the person chose for one widget: a show for each of its tiles, by id, and the place as its key. No
 * place means the one chosen in the app, whichever that is when a button is pressed. Where no show is named
 * the widget has its own default.
 */
data class WidgetChoice(val showIds: List<String> = emptyList(), val placeKey: String? = null)

/** A place as the widgets know it. [bridge] is the name of its bridge where several are paired. */
data class WidgetPlace(val key: String, val name: String, val bridge: String? = null)

/**
 * Everything the widgets know (spec/widgets.md, section 4): whether there is a bridge or demo mode to play
 * on, the shows, the places by name, the place chosen in the app, and what plays where.
 */
data class WidgetFacts(
    val ready: Boolean,
    val shows: List<ShowConfig>,
    val places: List<WidgetPlace>,
    val currentPlace: String?,
    val playing: List<NowPlaying>,
)

/** One show on a widget. */
data class WidgetTile(
    val show: ShowConfig,
    /** Where its button starts it: the key of a place, or null for the one chosen in the app. */
    val placeKey: String?,
    /** The show as it plays in that place, or null while it does not. Then the button is Stop. */
    val playing: NowPlaying?,
)

/** What a widget says, worked out apart from how it is drawn so that it can be checked without a device. */
data class WidgetContent(
    /** There is no bridge yet and demo mode is off: the widget asks to open the app, and has nothing else. */
    val connectFirst: Boolean,
    val tiles: List<WidgetTile>,
    /** The line over the four shows: what plays and where, or that nothing does. */
    val headline: String,
    /** The button beside that line, "Stop" or "Stop all", or null while nothing plays. It stops every show. */
    val stopLabel: String?,
) {
    companion object {
        fun of(kind: WidgetKind, choice: WidgetChoice, facts: WidgetFacts): WidgetContent {
            val place = choice.placeKey ?: facts.currentPlace
            val tiles = showsOf(kind, choice, facts.shows).map { show ->
                WidgetTile(
                    show = show,
                    placeKey = choice.placeKey,
                    playing = facts.playing.lastOrNull { it.showId == show.id && it.placeId == place },
                )
            }
            val notification = facts.playing.takeIf { it.isNotEmpty() }?.let { NotificationContent.of(PlayingStatus(it)) }
            return WidgetContent(
                connectFirst = !facts.ready,
                tiles = tiles,
                headline = headline(facts.playing),
                stopLabel = notification?.stopLabel,
            )
        }

        /**
         * The shows on a widget. One that was deleted, or was never chosen, leaves the widget's own default in
         * its place. Live Sound is not there: only the app on the screen may use the microphone.
         */
        fun showsOf(kind: WidgetKind, choice: WidgetChoice, shows: List<ShowConfig>): List<ShowConfig> {
            val offered = offered(shows).associateBy { it.id }
            return kind.defaults.mapIndexedNotNull { index, default ->
                choice.showIds.getOrNull(index)?.let { offered[it] } ?: offered[default]
            }
        }

        /** The shows a widget can have: the built-in ones and the person's own, without the one that listens. */
        fun offered(shows: List<ShowConfig>): List<ShowConfig> = shows.filter { !it.listens }

        /** The show started last and its place, with the number of the other places that play. */
        private fun headline(playing: List<NowPlaying>): String {
            val latest = playing.lastOrNull() ?: return L10n.widgetNothingPlaying
            val others = playing.size - 1
            val where = if (others > 0) L10n.playingPlaceAndOthers(latest.where, others) else latest.where
            return L10n.commonTwoParts(latest.showName, where)
        }
    }
}

/** How a widget is laid out in the room the home screen gives it, in dp. */
data class WidgetLayout(
    /** "A show" in a row, for a widget one cell high; otherwise its picture stands over its name. */
    val inARow: Boolean,
    /** How many of the four shows there is room for side by side. */
    val tiles: Int,
    /** Whether a tile of the four has its name under the picture. A screen reader says it in any case. */
    val names: Boolean,
) {
    companion object {
        /** One cell of a phone is 110 dp high or less, two are 150 or more. */
        private const val ROW_BELOW_DP = 130
        private const val TILE_DP = 62
        private const val NAMES_FROM_DP = 144

        fun of(widthDp: Int, heightDp: Int) = WidgetLayout(
            inARow = heightDp < ROW_BELOW_DP,
            tiles = (widthDp / TILE_DP).coerceIn(2, WidgetKind.SHOWS.defaults.size),
            names = heightDp >= NAMES_FROM_DP,
        )
    }
}
