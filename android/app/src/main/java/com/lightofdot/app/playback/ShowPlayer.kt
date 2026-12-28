package com.lightofdot.app.playback

import com.lightofdot.app.hue.GroupKind
import com.lightofdot.app.shows.ShowConfig

/** How an attempt to play a show ended. */
sealed interface PlayOutcome {
    data object Started : PlayOutcome

    /** Nothing was started: a show can only be started, and Live Sound can only run, with the app on screen. */
    data object NeedsAppOnScreen : PlayOutcome

    /** Nothing was started: the show listens, and the user has not allowed the microphone yet. */
    data object NeedsMicrophone : PlayOutcome

    /** Nothing was started: the app has no Hue Bridge yet and is not in demo mode. */
    data object NotSetUp : PlayOutcome

    /** Nothing was started: the place that was named is not one the bridge has. No other place is used instead. */
    data object NoSuchPlace : PlayOutcome

    /** Nothing was started: several bridges have a place of the name that was given, and it is not said which. */
    data object PlaceOnSeveralBridges : PlayOutcome

    /** Nothing was started. [reason] is what the app would show the user, when it has something to show. */
    data class Failed(val reason: String?) : PlayOutcome
}

/** A room or a zone of a bridge, or all the lights of one, as assistants and shortcuts are told about it. */
data class PlaceInfo(
    /** What identifies the place among the places of every bridge: the bridge's id with its id on that bridge. */
    val id: String,
    /** The name as it is listed. With several bridges, the place for all the lights of one has that bridge's name. */
    val name: String,
    val kind: GroupKind,
    val lightCount: Int,
    /** True for the place the app's screens act on, which is where a show plays when no place is named. */
    val current: Boolean,
    val bridgeId: String = "",
    /** The name of the bridge the place is on, or null with one bridge, which nothing names. */
    val bridgeName: String? = null,
    /** The name where the place stands by itself: with its bridge's when another bridge has a place of that name. */
    val nameAlone: String = name,
    /** The identifier the place had while the app knew one bridge only, on the bridge it was paired with then. */
    val formerId: String? = null,
)

/** What a request meant by the place it named. */
sealed interface PlaceFound {
    data class One(val place: PlaceInfo) : PlaceFound

    /** Several bridges have a place of that name, and the bridge of the current place is not one of them. */
    data object OnSeveralBridges : PlaceFound

    data object None : PlaceFound
}

/**
 * The place a request means by [asked] (spec/bridges.md, section 5).
 *
 * An identifier means that place on that bridge; one kept from before the app knew several bridges means the
 * place on the bridge of that time. A name is looked for on every bridge, in any letter case: when one
 * bridge has it, that is the place; when several have it, it is the one on the bridge of the current place,
 * if that bridge has it, and otherwise the request cannot be answered. Nothing ever falls back to another
 * place.
 */
fun List<PlaceInfo>.find(asked: String): PlaceFound {
    val wanted = asked.trim()
    (firstOrNull { it.id == wanted } ?: firstOrNull { it.formerId == wanted })?.let { return PlaceFound.One(it) }
    // A place written with its bridge, which is how it is named where several bridges have one of its name.
    singleOrNull { it.nameAlone != it.name && it.nameAlone.equals(wanted, ignoreCase = true) }
        ?.let { return PlaceFound.One(it) }
    val named = filter { it.name.equals(wanted, ignoreCase = true) }
    if (named.isEmpty()) return PlaceFound.None
    if (named.map { it.bridgeId }.distinct().size == 1) return PlaceFound.One(named.first())
    val here = firstOrNull { it.current }?.bridgeId
    return named.firstOrNull { it.bridgeId == here }?.let { PlaceFound.One(it) } ?: PlaceFound.OnSeveralBridges
}

/** The one place meant by [place], or null when there is none or it cannot be told which. */
fun List<PlaceInfo>.named(place: String): PlaceInfo? = (find(place) as? PlaceFound.One)?.place

/**
 * What the notification, the launcher shortcuts and assistants can do with shows. The app's view model is the
 * one that really plays; [StoredShows] answers while none of the app's screens exists.
 *
 * A request acts on the current place unless it names one, by its identifier or by its name (spec/rooms.md,
 * spec/bridges.md). A place that is named and is not there is refused, and so is a name that several bridges
 * have when it cannot be told which is meant: nothing is done in another place instead.
 */
interface ShowPlayer {
    /** Every show there is: the built-in ones, then the user's own. */
    val shows: List<ShowConfig>

    /** Where a show can play. Empty while the app has no screen: the bridge has not been asked yet. */
    val places: List<PlaceInfo>

    /** The places that are playing, each with its show, in the order they were started. */
    val playing: List<NowPlaying>

    /** The brightness setting of a show, 0.1..1. */
    fun brightnessOf(showId: String): Double

    /** Changes the brightness setting of a show, at once wherever it is playing, and remembers it. */
    fun changeBrightness(showId: String, brightness: Double)

    /**
     * Starts the show [showId], which must be one of [shows], in the place [place] or, without one, in the
     * current place, and reports how that went.
     */
    suspend fun play(showId: String, place: String? = null): PlayOutcome

    /**
     * Stops the show of the place [place] or, without one, every show, as the Stop button does. Returns how
     * many shows were stopped, or null when [place] names a place that is not there or that cannot be told
     * from one of the same name on another bridge.
     */
    fun stop(place: String? = null): Int?
}
