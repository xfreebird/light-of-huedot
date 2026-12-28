package com.lightofdot.app.playback

import com.lightofdot.app.hue.GroupKind
import com.lightofdot.app.hue.HueGroup
import com.lightofdot.app.l10n.L10n

/**
 * The three places of demo mode, so that shows in several places can be tried without a bridge
 * (spec/rooms.md): the demo room with six dots, and two more with four and three. They share no dots, and
 * nothing here ever reaches a light.
 */
object DemoPlaces {
    /** The demo room, the place demo mode starts in. */
    const val ROOM_ID = "demo-room"
    const val KITCHEN_ID = "demo-kitchen"
    const val BEDROOM_ID = "demo-bedroom"

    /** Read each time, so that the names follow the language. */
    val all: List<HueGroup>
        get() = listOf(
            place(ROOM_ID, L10n.demoRoom, dots = 6),
            place(KITCHEN_ID, L10n.demoKitchen, dots = 4),
            place(BEDROOM_ID, L10n.demoBedroom, dots = 3),
        )

    private fun place(id: String, name: String, dots: Int) = HueGroup(
        id = id,
        name = name,
        kind = GroupKind.ROOM,
        lightIds = List(dots) { "$id-${it + 1}" },
        groupedLightId = id,
    )
}
