package com.lightofdot.app.data

import android.content.Context
import com.lightofdot.app.core.Appearance
import com.lightofdot.app.hue.PairedBridge
import com.lightofdot.app.l10n.L10n
import com.lightofdot.app.shows.CustomShow
import com.lightofdot.app.shows.CustomShowJson
import com.lightofdot.app.shows.ShowTuning

/**
 * Everything the app remembers that is not secret: which bridge it is paired with, where shows run, how each
 * show is tuned, the shows the user made, and the two settings. The bridge key itself lives in [SecretStore].
 */
class Storage(context: Context) {

    private val prefs = context.applicationContext.getSharedPreferences(FILE, Context.MODE_PRIVATE)

    fun loadBridge(): PairedBridge? {
        val id = prefs.getString(BRIDGE_ID, null) ?: return null
        val host = prefs.getString(BRIDGE_HOST, null) ?: return null
        val fingerprint = prefs.getString(BRIDGE_FINGERPRINT, null) ?: return null
        return PairedBridge(
            id = id,
            host = host,
            name = prefs.getString(BRIDGE_NAME, null) ?: L10n.hueBridge,
            fingerprint = fingerprint,
        )
    }

    fun saveBridge(bridge: PairedBridge) {
        prefs.edit()
            .putString(BRIDGE_ID, bridge.id)
            .putString(BRIDGE_HOST, bridge.host)
            .putString(BRIDGE_NAME, bridge.name)
            .putString(BRIDGE_FINGERPRINT, bridge.fingerprint)
            .apply()
    }

    fun clearBridge() {
        prefs.edit()
            .remove(BRIDGE_ID)
            .remove(BRIDGE_HOST)
            .remove(BRIDGE_NAME)
            .remove(BRIDGE_FINGERPRINT)
            .remove(SELECTED_GROUP)
            .apply()
    }

    var selectedGroupId: String?
        get() = prefs.getString(SELECTED_GROUP, null)
        set(value) {
            prefs.edit().putString(SELECTED_GROUP, value).apply()
        }

    var demo: Boolean
        get() = prefs.getBoolean(DEMO, false)
        set(value) {
            prefs.edit().putBoolean(DEMO, value).apply()
        }

    var restoreOnStop: Boolean
        get() = prefs.getBoolean(RESTORE_ON_STOP, true)
        set(value) {
            prefs.edit().putBoolean(RESTORE_ON_STOP, value).apply()
        }

    var keepAwake: Boolean
        get() = prefs.getBoolean(KEEP_AWAKE, true)
        set(value) {
            prefs.edit().putBoolean(KEEP_AWAKE, value).apply()
        }

    /** Light, dark, or as the device is. Kept as the plain word. */
    var appearance: Appearance
        get() = Appearance.fromKey(prefs.getString(APPEARANCE, null))
        set(value) {
            prefs.edit().putString(APPEARANCE, value.key).apply()
        }

    /** True once the user has been asked whether the app may show notifications; it asks only once. */
    var askedToNotify: Boolean
        get() = prefs.getBoolean(ASKED_TO_NOTIFY, false)
        set(value) {
            prefs.edit().putBoolean(ASKED_TO_NOTIFY, value).apply()
        }

    /** The ids of the shows played most recently, newest first: the ones offered under the app's icon. */
    var recentShowIds: List<String>
        get() = prefs.getString(RECENT_SHOWS, null)?.split(SEPARATOR)?.filter { it.isNotEmpty() } ?: emptyList()
        set(value) {
            prefs.edit().putString(RECENT_SHOWS, value.joinToString(SEPARATOR)).apply()
        }

    fun loadTuning(showId: String): ShowTuning? {
        if (!prefs.contains(SPEED + showId) && !prefs.contains(BRIGHTNESS + showId)) return null
        return ShowTuning(
            speed = prefs.getFloat(SPEED + showId, ShowTuning.DEFAULT_SPEED.toFloat()).toDouble()
                .coerceIn(ShowTuning.MIN_SPEED, ShowTuning.MAX_SPEED),
            brightness = prefs.getFloat(BRIGHTNESS + showId, ShowTuning.DEFAULT_BRIGHTNESS.toFloat()).toDouble()
                .coerceIn(ShowTuning.MIN_BRIGHTNESS, ShowTuning.MAX_BRIGHTNESS),
        )
    }

    fun saveTuning(showId: String, tuning: ShowTuning) {
        prefs.edit()
            .putFloat(SPEED + showId, tuning.speed.toFloat())
            .putFloat(BRIGHTNESS + showId, tuning.brightness.toFloat())
            .apply()
    }

    fun removeTuning(showId: String) {
        prefs.edit().remove(SPEED + showId).remove(BRIGHTNESS + showId).apply()
    }

    /** The shows made in the editor, oldest first. */
    fun loadCustomShows(): List<CustomShow> = CustomShowJson.decode(prefs.getString(CUSTOM_SHOWS, null))

    fun saveCustomShows(shows: List<CustomShow>) {
        prefs.edit().putString(CUSTOM_SHOWS, CustomShowJson.encode(shows)).apply()
    }

    private companion object {
        const val FILE = "light_of_dot"
        const val CUSTOM_SHOWS = "customShows"
        const val BRIDGE_ID = "bridge.id"
        const val BRIDGE_HOST = "bridge.host"
        const val BRIDGE_NAME = "bridge.name"
        const val BRIDGE_FINGERPRINT = "bridge.fingerprint"
        const val SELECTED_GROUP = "target.group"
        const val DEMO = "demo"
        const val RESTORE_ON_STOP = "settings.restoreOnStop"
        const val KEEP_AWAKE = "settings.keepAwake"
        const val APPEARANCE = "settings.appearance"
        const val ASKED_TO_NOTIFY = "asked.notifications"
        const val RECENT_SHOWS = "recentShows"
        const val SEPARATOR = "\n"
        const val SPEED = "tuning.speed."
        const val BRIGHTNESS = "tuning.brightness."
    }
}
