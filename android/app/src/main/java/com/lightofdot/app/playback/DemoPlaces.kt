package com.lightofdot.app.playback

import com.lightofdot.app.hue.GroupKind
import com.lightofdot.app.hue.HueGroup
import com.lightofdot.app.l10n.L10n

/**
 * The three places of demo mode, so that shows in several places can be tried without a bridge
 * (spec/rooms.md): the demo room with six dots, and two more with four and three. They share no dots, and
 * nothing here ever reaches a light.
 *
 * Demo mode is one bridge that is not there, which is what a person sees. For checks and pictures it can be
 * started with two (spec/bridges.md, section 6): the first then has the demo room and the place with four
 * dots, the second the place with three.
 */
object DemoPlaces {
    /** The demo room, the place demo mode starts in. */
    const val ROOM_ID = "demo-room"
    const val KITCHEN_ID = "demo-kitchen"
    const val BEDROOM_ID = "demo-bedroom"

    /** The demo bridge, and the second one of a demo with two. */
    const val BRIDGE_ID = "demo"
    const val SECOND_BRIDGE_ID = "demo-2"

    /** The most bridges demo mode can be started with. */
    const val MAX_BRIDGES = 2

    /** Read each time, so that the names follow the language. */
    val all: List<HueGroup>
        get() = bridges(1).single().places

    /** Demo mode's bridges with their places: one bridge with all three, or two that share them out. */
    fun bridges(count: Int): List<BridgePlaces> {
        val room = place(BRIDGE_ID, ROOM_ID, L10n.demoRoom, dots = 6)
        val kitchen = place(BRIDGE_ID, KITCHEN_ID, L10n.demoKitchen, dots = 4)
        if (count < MAX_BRIDGES) {
            val bedroom = place(BRIDGE_ID, BEDROOM_ID, L10n.demoBedroom, dots = 3)
            return listOf(BridgePlaces(BRIDGE_ID, L10n.demoBridgeFirst, listOf(room, kitchen, bedroom)))
        }
        val bedroom = place(SECOND_BRIDGE_ID, BEDROOM_ID, L10n.demoBedroom, dots = 3)
        return listOf(
            BridgePlaces(BRIDGE_ID, L10n.demoBridgeFirst, listOf(room, kitchen)),
            BridgePlaces(SECOND_BRIDGE_ID, L10n.demoBridgeSecond, listOf(bedroom)),
        )
    }

    private fun place(bridgeId: String, id: String, name: String, dots: Int) = HueGroup(
        id = id,
        name = name,
        kind = GroupKind.ROOM,
        lightIds = List(dots) { "$id-${it + 1}" },
        groupedLightId = id,
        bridgeId = bridgeId,
    )
}
