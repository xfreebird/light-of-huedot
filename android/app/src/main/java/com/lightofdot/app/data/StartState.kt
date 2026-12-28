package com.lightofdot.app.data

import com.lightofdot.app.hue.PairedBridge

/** A bridge the device is paired with, and its key when the device can still read it. */
data class KnownBridge(val bridge: PairedBridge, val key: String?)

/** What the app starts as, decided from what it finds stored. */
sealed interface StartState {

    /** Demo mode was on: the shows play on screen. */
    data object Demo : StartState

    /**
     * Paired, with the key of at least one bridge at hand: straight to the shows. [bridges] are all of them,
     * in the order they were paired; one whose key is gone is listed as wanting to be paired again.
     */
    data class Ready(val bridges: List<KnownBridge>) : StartState

    /**
     * There is no bridge the app can talk to, so it starts at the screen that finds one. That is a new
     * install, and also a phone that got the app's data from a backup or from another phone: the shows and
     * the settings came along, the bridges and their keys did not, and the person pairs again.
     */
    data object Connect : StartState

    companion object {
        /**
         * [bridges] are the bridges remembered on this device, each with its key, which is null when it can
         * no longer be read. Remembered bridges without a single key are of no use: the app starts at Connect.
         */
        fun from(demo: Boolean, bridges: List<KnownBridge>): StartState = when {
            demo -> Demo
            bridges.any { it.key != null } -> Ready(bridges)
            else -> Connect
        }
    }
}
