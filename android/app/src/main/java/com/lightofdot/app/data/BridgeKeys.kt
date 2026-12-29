package com.lightofdot.app.data

/** Where small secrets are kept. [SecretStore] is the one that keeps them, sealed, on a device. */
interface Secrets {
    /** Returns false when the value could not be stored. */
    fun put(name: String, value: String): Boolean

    fun get(name: String): String?

    fun remove(name: String)
}

/**
 * The key of each paired bridge, in the device's secure store under the bridge's id (spec/bridges.md,
 * section 1). A key never leaves the device and is in no backup.
 *
 * A version that knew one bridge kept its key under one name. [formerBridgeId] is that bridge: its key is
 * moved under the bridge's id the first time it is read, so nobody pairs again because of the update.
 */
class BridgeKeys(private val secrets: Secrets, private val formerBridgeId: String?) {

    /** The key of a bridge, or null when there is none or the device can no longer read it. */
    fun get(bridgeId: String): String? {
        secrets.get(nameFor(bridgeId))?.let { return it }
        if (bridgeId != formerBridgeId) return null
        val old = secrets.get(FORMER_NAME) ?: return null
        // The old copy goes only once the new one is written; until then it is read where it is.
        if (secrets.put(nameFor(bridgeId), old)) secrets.remove(FORMER_NAME)
        return old
    }

    /** Returns false when the device could not store the key. */
    fun put(bridgeId: String, key: String): Boolean {
        if (!secrets.put(nameFor(bridgeId), key)) return false
        if (bridgeId == formerBridgeId) secrets.remove(FORMER_NAME)
        return true
    }

    fun remove(bridgeId: String) {
        secrets.remove(nameFor(bridgeId))
        if (bridgeId == formerBridgeId) secrets.remove(FORMER_NAME)
    }

    companion object {
        /** The one name the key had while the app knew one bridge. */
        const val FORMER_NAME = "bridge.appKey"

        fun nameFor(bridgeId: String): String = "$FORMER_NAME.$bridgeId"
    }
}
