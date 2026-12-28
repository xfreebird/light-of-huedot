package com.lightofdot.app

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.lightofdot.app.hue.HueApi
import com.lightofdot.app.hue.HueGroup
import com.lightofdot.app.hue.HueLight
import com.lightofdot.app.hue.PairedBridge
import com.lightofdot.app.l10n.L10n

/** How a paired bridge is doing (spec/bridges.md, section 3). */
enum class BridgeState {
    /** It is being asked for the first time since the app started; nothing is known yet. */
    ASKING,

    /** It answers, and its lights and places are known. */
    REACHABLE,

    /** It does not answer. Trying again is the way out. */
    UNREACHABLE,

    /** It no longer accepts the app's key, or the key is gone. Pairing again is the way out. */
    NEEDS_PAIRING,
}

/**
 * One paired bridge while the app runs. Each bridge is by itself: it has its own connection, and what is
 * known about it (whether it answers, its lights, its places) is known for it alone. [key] is null when the
 * device can no longer read the bridge's key.
 */
class BridgeLink(bridge: PairedBridge, val key: String?) {
    /** Its address can change, and so can the name it gives itself. */
    var bridge by mutableStateOf(bridge)
    var lights by mutableStateOf<List<HueLight>>(emptyList())

    /** Its places, each marked as this bridge's. */
    var groups by mutableStateOf<List<HueGroup>>(emptyList())
    var state by mutableStateOf(if (key == null) BridgeState.NEEDS_PAIRING else BridgeState.ASKING)

    /** What is wrong with it, in words for the person, or null. */
    var problem by mutableStateOf(if (key == null) L10n.hueErrorNotAccepted else null)
    var refreshing by mutableStateOf(false)

    /** The bridge's own connection. Its queue of commands is one of [com.lightofdot.app.hue.BridgeQueues]. */
    internal var api: HueApi? = null

    val id: String get() = bridge.id
}

/** A paired bridge as Settings lists it. [host] is null for a bridge of demo mode, which is not there. */
data class BridgeStatus(
    val id: String,
    /** Its name as it is written: with the end of its id when another bridge has the same name. */
    val name: String,
    val host: String?,
    val state: BridgeState,
    val problem: String?,
    /** How many of its lights can play a show; in demo mode, its dots. */
    val lightCount: Int,
    val refreshing: Boolean,
)

/** What is wrong, for the home screen: a message, and whether pairing a bridge again is the way out. */
data class Trouble(val message: String, val bridgeId: String?, val pairAgain: Boolean)
