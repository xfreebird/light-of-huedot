package com.lightofdot.app.ui

/**
 * How a show's tile on the home screen looks at one moment (spec/tiles.md). Under a pointer (a mouse, a
 * trackpad, a pen that hovers) it rises a little and lights up, and sinks while it is pressed. A finger
 * changes nothing: it never hovers. With animations removed in the system's settings the tile neither grows
 * nor sinks, and its lighter edge alone says where the pointer is. Keyboard focus shows that same edge.
 *
 * It says how a tile looks and nothing else: being under a pointer starts no show, no sound and no request
 * to a bridge.
 */
data class TileLook(
    /** The tile's size, 1 being its own. */
    val scale: Float,
    /** Whether its edge is the lighter one. */
    val lit: Boolean,
    /** Whether its shadow is the deeper one. */
    val raised: Boolean,
) {
    companion object {
        /** The size of a tile under a pointer, and of one that is pressed there. */
        const val OVER = 1.03f
        const val PRESSED = 0.98f

        /** How long the change takes, easing out, in either direction. */
        const val CHANGE_MS = 150

        /** How far the edge goes from its own colour towards the colour of the text. */
        const val EDGE_MIX = 0.5f

        val AtRest = TileLook(scale = 1f, lit = false, raised = false)

        /**
         * The look of a tile that a pointer is over ([hovered]), that is held down ([pressed]) or that the
         * keyboard is on ([focused]). [animations] is false when the system has them removed.
         */
        fun of(hovered: Boolean, pressed: Boolean, focused: Boolean, animations: Boolean): TileLook {
            // A press without a pointer over the tile is a finger's, which is as it always was.
            val held = hovered && pressed
            return TileLook(
                scale = when {
                    !animations -> 1f
                    held -> PRESSED
                    hovered -> OVER
                    else -> 1f
                },
                lit = hovered || focused,
                raised = hovered && !held && animations,
            )
        }
    }
}
