package com.lightofdot.app.core

/**
 * The app's keyboard shortcuts (spec/keyboard.md), each with Control and one key. The key is the system's
 * key code, written out here so that nothing of the system is needed to say which is which.
 *
 * The contract has a fifth, Control with F for the search field of a screen that has one. No screen of this
 * app has a search field, so it is not here.
 */
enum class Shortcut(val keyCode: Int) {
    /** Control with the comma: Settings. */
    SETTINGS(55),

    /** Control with N: a new show of one's own. */
    NEW_SHOW(42),

    /** Control with Return: play the show on screen, or stop it if it plays here. */
    PLAY_OR_STOP(66),

    /** Control with the full stop: stop every show. */
    STOP_ALL(56);

    companion object {
        /** Return on the number pad is Return. */
        private const val NUMPAD_ENTER = 160

        /**
         * The shortcut a key is, held with the modifiers given, or null. Control alone makes a shortcut: a key
         * without it types, and with Shift, Alt or the system's key beside it, it is somebody else's.
         */
        fun of(keyCode: Int, control: Boolean, shift: Boolean = false, alt: Boolean = false, meta: Boolean = false): Shortcut? {
            if (!control || shift || alt || meta) return null
            val key = if (keyCode == NUMPAD_ENTER) PLAY_OR_STOP.keyCode else keyCode
            return entries.firstOrNull { it.keyCode == key }
        }
    }
}

/** What stands on the screen, as far as a shortcut needs to know it. */
enum class OnScreen {
    /** The home screen, or a show's screen. */
    SHOWS,

    /** The editor of a show of one's own, with what was changed there and is not saved yet. */
    EDITOR,

    /** Settings. */
    SETTINGS,

    /** Finding and pairing a bridge. */
    BRIDGE,
}

/** Where a shortcut may act. The screens are those open one over the other, the one on top last. */
object ShortcutRules {
    /**
     * Settings opens over the shows and over the editor, which keeps what was changed in it. It does not
     * open a second time, and not over the search for a bridge that Settings itself opened.
     */
    fun opensSettings(open: List<OnScreen>): Boolean = OnScreen.SETTINGS !in open && OnScreen.BRIDGE !in open

    /**
     * A new show starts from the shows and from Settings. Not from the editor: the show being made there
     * would be lost without a question. And not while a bridge is being found.
     */
    fun startsNewShow(open: List<OnScreen>): Boolean = OnScreen.EDITOR !in open && OnScreen.BRIDGE !in open
}

/**
 * Where the keyboard was on each screen that lies under the one on top, so that it is there again when that
 * screen comes back (spec/keyboard.md: the focus is never lost). A screen is known by how deep it lies: 0 is
 * the home screen. What has the focus is known by a name the screen gives it.
 */
class FocusMemory {
    private val kept = HashMap<Int, String>()
    private var returning: Int? = null
    private var opening: Int? = null
    private var depth = 0

    /** The screens changed: [now] is how many lie over the home screen. */
    fun follow(now: Int) {
        if (now == depth) return
        if (now > depth) {
            // A new screen: whatever was remembered for one this deep belonged to another.
            kept.keys.removeAll { it >= now }
            opening = now
            returning = null
        } else {
            kept.keys.removeAll { it > now }
            returning = now
            opening = null
        }
        depth = now
    }

    /** The control called [name] on the screen [depth] deep has the focus. */
    fun keep(depth: Int, name: String) {
        kept[depth] = name
    }

    /**
     * Whether the control called [name] is to take the focus now, because its screen has just come back and
     * it had it before. True once: after that the focus goes where the person moves it.
     */
    fun takesItBack(depth: Int, name: String): Boolean {
        if (returning != depth || kept[depth] != name) return false
        returning = null
        return true
    }

    /** Whether the screen [depth] deep has just opened, so that its first control takes the focus. True once. */
    fun justOpened(depth: Int): Boolean {
        if (opening != depth) return false
        opening = null
        return true
    }
}
