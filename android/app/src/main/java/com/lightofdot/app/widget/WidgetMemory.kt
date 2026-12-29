package com.lightofdot.app.widget

import android.content.Context
import android.content.SharedPreferences
import org.json.JSONArray
import org.json.JSONException
import org.json.JSONObject

/**
 * What the widgets remember: the choice made for each of them, and the places as the app last knew them, so
 * that a widget can be set up while the app does not run. The places are kept by name and by the keys that
 * say which place is meant; nothing here is a secret or an address of a bridge (spec/widgets.md, section 4).
 *
 * What plays is never kept here. Without the app only a bridge can be playing, and what this device handed to
 * a bridge is remembered elsewhere; anything else written down would be untrue once the app has been ended.
 *
 * It is a file of its own and in no backup: the widgets of a home screen are this device's.
 */
class WidgetMemory(private val file: SharedPreferences) {

    constructor(context: Context) : this(context.applicationContext.getSharedPreferences(FILE, Context.MODE_PRIVATE))

    fun choice(widgetId: Int): WidgetChoice = WidgetChoice(
        showIds = file.getString(SHOWS + widgetId, null)?.split(SEPARATOR) ?: emptyList(),
        placeKey = file.getString(PLACE + widgetId, null),
    )

    fun choose(widgetId: Int, choice: WidgetChoice) {
        file.edit()
            .putString(SHOWS + widgetId, choice.showIds.joinToString(SEPARATOR))
            .putString(PLACE + widgetId, choice.placeKey)
            .apply()
    }

    fun forget(widgetIds: IntArray) {
        val edit = file.edit()
        for (id in widgetIds) edit.remove(SHOWS + id).remove(PLACE + id)
        edit.apply()
    }

    /** The places of the paired bridges, or of demo mode, when the app last knew them. */
    val places: List<WidgetPlace>
        get() {
            val items = try {
                JSONArray(file.getString(PLACES, null) ?: return emptyList())
            } catch (e: JSONException) {
                return emptyList()
            }
            return (0 until items.length()).mapNotNull { index ->
                val item = items.optJSONObject(index) ?: return@mapNotNull null
                val key = item.optString(KEY).takeIf { it.isNotEmpty() } ?: return@mapNotNull null
                WidgetPlace(key = key, name = item.optString(NAME), bridge = item.optString(BRIDGE).takeIf { it.isNotEmpty() })
            }
        }

    /** The place that was chosen in the app then. */
    val currentPlace: String? get() = file.getString(CURRENT, null)

    fun keepPlaces(places: List<WidgetPlace>, current: String?) {
        if (places == this.places && current == currentPlace) return
        val items = JSONArray()
        for (place in places) {
            val item = JSONObject().put(KEY, place.key).put(NAME, place.name)
            place.bridge?.let { item.put(BRIDGE, it) }
            items.put(item)
        }
        file.edit().putString(PLACES, items.toString()).putString(CURRENT, current).apply()
    }

    companion object {
        const val FILE = "light_of_dot_widgets"
        private const val SHOWS = "shows."
        private const val PLACE = "place."
        private const val PLACES = "places"
        private const val CURRENT = "places.current"
        private const val KEY = "key"
        private const val NAME = "name"
        private const val BRIDGE = "bridge"
        private const val SEPARATOR = "\n"
    }
}
