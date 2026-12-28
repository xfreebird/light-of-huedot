package com.lightofdot.app

import android.content.SharedPreferences

/** Preferences held in memory, for tests of what the app stores where. */
class FakePreferences(initial: Map<String, Any> = emptyMap()) : SharedPreferences {

    val values = HashMap<String, Any>(initial)

    override fun getAll(): MutableMap<String, *> = HashMap(values)
    override fun getString(key: String?, defValue: String?): String? = values[key] as? String ?: defValue
    override fun getStringSet(key: String?, defValues: MutableSet<String>?): MutableSet<String>? = defValues
    override fun getInt(key: String?, defValue: Int): Int = values[key] as? Int ?: defValue
    override fun getLong(key: String?, defValue: Long): Long = values[key] as? Long ?: defValue
    override fun getFloat(key: String?, defValue: Float): Float = values[key] as? Float ?: defValue
    override fun getBoolean(key: String?, defValue: Boolean): Boolean = values[key] as? Boolean ?: defValue
    override fun contains(key: String?): Boolean = values.containsKey(key)
    override fun edit(): SharedPreferences.Editor = Changes()
    override fun registerOnSharedPreferenceChangeListener(listener: SharedPreferences.OnSharedPreferenceChangeListener?) = Unit
    override fun unregisterOnSharedPreferenceChangeListener(listener: SharedPreferences.OnSharedPreferenceChangeListener?) = Unit

    /** Changes take effect when committed or applied, the later of two changes to one key winning. */
    private inner class Changes : SharedPreferences.Editor {
        private val changed = LinkedHashMap<String, Any?>()
        private var clearFirst = false

        private fun set(key: String?, value: Any?) = apply { changed[key!!] = value }

        override fun putString(key: String?, value: String?) = set(key, value)
        override fun putStringSet(key: String?, values: MutableSet<String>?) = set(key, values)
        override fun putInt(key: String?, value: Int) = set(key, value)
        override fun putLong(key: String?, value: Long) = set(key, value)
        override fun putFloat(key: String?, value: Float) = set(key, value)
        override fun putBoolean(key: String?, value: Boolean) = set(key, value)
        override fun remove(key: String?) = set(key, null)
        override fun clear() = apply { clearFirst = true }

        override fun commit(): Boolean {
            if (clearFirst) values.clear()
            for ((key, value) in changed) {
                if (value == null) values.remove(key) else values[key] = value
            }
            return true
        }

        override fun apply() {
            commit()
        }
    }
}
