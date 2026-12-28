package com.lightofdot.app.data

import com.lightofdot.app.hue.PairedBridge

/** What the app starts as, decided from what it finds stored. */
sealed interface StartState {

    /** Demo mode was on: the shows play on screen. */
    data object Demo : StartState

    /** Paired, with the key at hand: straight to the shows. */
    data class Ready(val bridge: PairedBridge, val key: String) : StartState

    /**
     * There is no bridge the app can talk to, so it starts at the screen that finds one. That is a new
     * install, and also a phone that got the app's data from a backup or from another phone: the shows and
     * the settings came along, the bridge key did not, and the person pairs again.
     */
    data object Connect : StartState

    companion object {
        /**
         * [bridge] is the bridge remembered on this device and [key] its key, null when there is none or it
         * can no longer be read. A remembered bridge without its key is of no use: the app starts at Connect.
         */
        fun from(demo: Boolean, bridge: PairedBridge?, key: String?): StartState = when {
            demo -> Demo
            bridge != null && key != null -> Ready(bridge, key)
            else -> Connect
        }
    }
}
