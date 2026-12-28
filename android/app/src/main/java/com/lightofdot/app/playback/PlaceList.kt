package com.lightofdot.app.playback

import com.lightofdot.app.hue.GroupKind
import com.lightofdot.app.hue.HueGroup
import com.lightofdot.app.l10n.L10n
import java.util.Locale

/** One paired bridge and the places it has now. A bridge that cannot be reached has none. */
data class BridgePlaces(
    val id: String,
    /** The name the bridge gives itself. */
    val name: String,
    val places: List<HueGroup>,
)

/**
 * The places of every paired bridge as one list, and what each of them is called (spec/bridges.md, sections
 * 1 and 2).
 *
 * With one bridge nothing names the bridge, and its places are called what the bridge calls them. With
 * several:
 * - the places are listed bridge by bridge, the bridges in the order they were paired, each under its name;
 * - two bridges of the same name are told apart by the last six characters of their ids;
 * - the place for all the lights of a bridge is named after the bridge;
 * - a place that is named by itself has its bridge's name added only when another bridge has a place of
 *   that name.
 */
class PlaceList(bridges: List<BridgePlaces>) {

    /** A bridge as it is listed: its name as it is written, and its places as they are called. */
    data class Section(val bridgeId: String, val name: String, val places: List<HueGroup>)

    /** Whether there is more than one bridge, which is when a bridge is named at all. */
    val several: Boolean = bridges.size > 1

    /** The bridges in the order they were paired. */
    val sections: List<Section>

    /** Every place, bridge by bridge. */
    val all: List<HueGroup>

    init {
        val names = bridgeNames(bridges.map { it.id to it.name })
        sections = bridges.map { bridge ->
            val name = names.getValue(bridge.id)
            Section(
                bridgeId = bridge.id,
                name = name,
                places = bridge.places.map { place ->
                    val theirs = if (place.bridgeId == bridge.id) place else place.copy(bridgeId = bridge.id)
                    // No one bridge of several is the whole home: the place for all its lights has its name.
                    if (several && theirs.kind == GroupKind.HOME) theirs.copy(name = name) else theirs
                },
            )
        }
        all = sections.flatMap { it.places }
    }

    /** The name of a bridge as it is written, or null with one bridge, which nothing names. */
    fun bridgeName(bridgeId: String): String? =
        if (several) sections.firstOrNull { it.bridgeId == bridgeId }?.name else null

    /** The place a key ([HueGroup.key]) stands for, or null when no bridge has it now. */
    fun place(key: String?): HueGroup? = all.firstOrNull { it.key == key }

    /**
     * What a place is called where it stands by itself: on the chip that says where shows play, in what is
     * playing, on the notification, in an answer.
     */
    fun nameAlone(place: HueGroup): String {
        // What it is called in the list as it is now: a show may have started when there were more bridges,
        // or fewer. One can also still be playing in a place whose bridge has stopped answering and lists none.
        val listed = place(place.key)?.name
        val bridge = bridgeName(place.bridgeId) ?: return listed ?: place.name
        val name = listed ?: if (place.kind == GroupKind.HOME) bridge else place.name
        val elsewhere = sections.any { section ->
            section.bridgeId != place.bridgeId && section.places.any { it.name.equals(name, ignoreCase = true) }
        }
        return if (elsewhere) L10n.placeOnBridge(name, bridge) else name
    }

    /**
     * The place the screens act on: the one that was chosen, or, when no bridge has that one now, the first
     * place of the first bridge that has any.
     */
    fun current(chosenKey: String?): HueGroup? = place(chosenKey) ?: first()

    /**
     * The first place of the first bridge that has one. A room comes before the place for all the lights of
     * the bridge, as it does when a bridge has just been paired: nobody should light a whole home by pressing
     * Play in a place they did not choose.
     */
    fun first(): HueGroup? {
        val places = sections.firstOrNull { it.places.isNotEmpty() }?.places ?: return null
        return places.firstOrNull { it.kind == GroupKind.ROOM } ?: places.first()
    }

    /**
     * The places as assistants and shortcuts are told about them. [formerBridgeId] is the bridge the app was
     * paired with while it knew one only: its places still answer to the identifiers of that time.
     */
    fun infos(currentKey: String?, formerBridgeId: String? = null, countIn: (HueGroup) -> Int): List<PlaceInfo> =
        all.map { place ->
            PlaceInfo(
                id = place.key,
                name = place.name,
                kind = place.kind,
                lightCount = countIn(place),
                current = place.key == currentKey,
                bridgeId = place.bridgeId,
                bridgeName = bridgeName(place.bridgeId),
                nameAlone = nameAlone(place),
                formerId = place.id.takeIf { formerBridgeId != null && place.bridgeId == formerBridgeId },
            )
        }

    companion object {
        /**
         * What each bridge is called, by its id. Few people rename a bridge, so two often have the same name:
         * each of those is written with the last six characters of its id after it, in capitals.
         */
        fun bridgeNames(bridges: List<Pair<String, String>>): Map<String, String> {
            val times = bridges.groupingBy { sameName(it.second) }.eachCount()
            return bridges.associate { (id, name) ->
                val shared = times.getValue(sameName(name)) > 1
                id to if (shared) L10n.commonTwoParts(name, id.takeLast(ID_TAIL).uppercase(Locale.ROOT)) else name
            }
        }

        private fun sameName(name: String): String = name.trim().lowercase(Locale.ROOT)

        private const val ID_TAIL = 6
    }
}
