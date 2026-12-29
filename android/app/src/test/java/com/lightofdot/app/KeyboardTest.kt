package com.lightofdot.app

import android.view.KeyEvent
import com.lightofdot.app.core.FocusMemory
import com.lightofdot.app.core.OnScreen
import com.lightofdot.app.core.Shortcut
import com.lightofdot.app.core.ShortcutRules
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/** The app with a keyboard alone (spec/keyboard.md): what can be said about it without a device. */
class KeyboardTest {

    // region Shortcuts

    @Test
    fun theShortcutsAreTheContractsWithControl() {
        assertEquals(Shortcut.SETTINGS, Shortcut.of(KeyEvent.KEYCODE_COMMA, control = true))
        assertEquals(Shortcut.NEW_SHOW, Shortcut.of(KeyEvent.KEYCODE_N, control = true))
        assertEquals(Shortcut.PLAY_OR_STOP, Shortcut.of(KeyEvent.KEYCODE_ENTER, control = true))
        assertEquals(Shortcut.PLAY_OR_STOP, Shortcut.of(KeyEvent.KEYCODE_NUMPAD_ENTER, control = true))
        assertEquals(Shortcut.STOP_ALL, Shortcut.of(KeyEvent.KEYCODE_PERIOD, control = true))
        // The four of the contract's table that this app has, each on a key of its own.
        assertEquals(4, Shortcut.entries.size)
        assertEquals(4, Shortcut.entries.map { it.keyCode }.toSet().size)
        // No screen has a search field, so Control with F is nobody's.
        assertNull(Shortcut.of(KeyEvent.KEYCODE_F, control = true))
    }

    @Test
    fun theContractListsTheseShortcuts() {
        val contract = File(RepoFiles.root, "spec/keyboard.md").readText()
        for (line in listOf(
            "| Command or Control + , | Settings |",
            "| Command or Control + N | A new show of one's own |",
            "| Command or Control + Return | Play the show on screen, or stop it if it plays here |",
            "| Command or Control + . | Stop every show |",
            "| Command or Control + F | The search field, where a screen has one |",
        )) {
            assertTrue(line, contract.contains(line))
        }
        assertEquals("the table has five shortcuts", 5, contract.lines().count { it.startsWith("| Command or Control + ") })
    }

    @Test
    fun aKeyWithoutControlIsNoShortcutSoTypingTypes() {
        for (shortcut in Shortcut.entries) {
            assertNull(Shortcut.of(shortcut.keyCode, control = false))
            // With another modifier beside Control it is somebody else's.
            assertNull(Shortcut.of(shortcut.keyCode, control = true, shift = true))
            assertNull(Shortcut.of(shortcut.keyCode, control = true, alt = true))
            assertNull(Shortcut.of(shortcut.keyCode, control = true, meta = true))
            assertNull(Shortcut.of(shortcut.keyCode, control = false, meta = true))
        }
        assertNull(Shortcut.of(KeyEvent.KEYCODE_A, control = true))
        assertNull(Shortcut.of(KeyEvent.KEYCODE_ESCAPE, control = true))
    }

    @Test
    fun settingsOpensOnceAndNotOverTheSearchForABridge() {
        assertTrue(ShortcutRules.opensSettings(emptyList()))
        assertTrue(ShortcutRules.opensSettings(listOf(OnScreen.SHOWS)))
        // Over the editor too: the show being made is still there when Settings closes.
        assertTrue(ShortcutRules.opensSettings(listOf(OnScreen.SHOWS, OnScreen.EDITOR)))
        assertFalse(ShortcutRules.opensSettings(listOf(OnScreen.SETTINGS)))
        assertFalse(ShortcutRules.opensSettings(listOf(OnScreen.SETTINGS, OnScreen.BRIDGE)))
        assertFalse(ShortcutRules.opensSettings(listOf(OnScreen.EDITOR, OnScreen.SETTINGS)))
    }

    @Test
    fun aNewShowNeverReplacesTheOneBeingMade() {
        assertTrue(ShortcutRules.startsNewShow(emptyList()))
        assertTrue(ShortcutRules.startsNewShow(listOf(OnScreen.SHOWS)))
        assertTrue(ShortcutRules.startsNewShow(listOf(OnScreen.SETTINGS)))
        assertFalse(ShortcutRules.startsNewShow(listOf(OnScreen.EDITOR)))
        // Not from Settings that was opened over the editor either.
        assertFalse(ShortcutRules.startsNewShow(listOf(OnScreen.SHOWS, OnScreen.EDITOR, OnScreen.SETTINGS)))
        assertFalse(ShortcutRules.startsNewShow(listOf(OnScreen.SETTINGS, OnScreen.BRIDGE)))
    }

    // endregion

    // region The focus comes back

    @Test
    fun theFocusIsBackWhereItWasWhenAScreenCloses() {
        val memory = FocusMemory()
        memory.keep(0, "show:aurora")
        memory.follow(1)
        // The screen that opened starts at its first control, once.
        assertTrue(memory.justOpened(1))
        assertFalse(memory.justOpened(1))
        assertFalse(memory.takesItBack(0, "show:aurora"))

        memory.follow(0)

        assertFalse(memory.takesItBack(0, "show:sunset"))
        assertTrue(memory.takesItBack(0, "show:aurora"))
        // Once: after that the focus goes where the person moves it, also when the tile is drawn again.
        assertFalse(memory.takesItBack(0, "show:aurora"))
        assertFalse(memory.justOpened(0))
    }

    @Test
    fun eachScreenUnderTheTopOneKeepsItsOwnPlace() {
        val memory = FocusMemory()
        memory.keep(0, "show:custom-1")
        memory.follow(1)
        memory.justOpened(1)
        memory.keep(1, "edit")
        memory.follow(2)

        memory.follow(1)
        assertTrue(memory.takesItBack(1, "edit"))
        memory.follow(0)
        assertTrue(memory.takesItBack(0, "show:custom-1"))
    }

    @Test
    fun aNewScreenDoesNotInheritThePlaceOfTheOneThatWasThere() {
        val memory = FocusMemory()
        memory.follow(1)
        memory.keep(1, "edit")
        memory.follow(0)
        memory.follow(1)

        // Another show's screen: nothing on it had the focus before.
        assertTrue(memory.justOpened(1))
        memory.follow(2)
        memory.follow(1)
        assertFalse(memory.takesItBack(1, "edit"))
    }

    @Test
    fun nothingTakesTheFocusWhileTheScreensStayAsTheyAre() {
        val memory = FocusMemory()
        memory.keep(0, "settings")
        memory.follow(0)

        assertFalse(memory.takesItBack(0, "settings"))
        assertFalse(memory.justOpened(0))
    }

    // endregion

    // region The focus is seen

    @Test
    fun theScreensUseTheAppsButtonsWhichShowTheFocus() {
        // Material's own show the focus as a faint layer of colour. The app's are in ui/Buttons.kt.
        val ui = RepoFiles.androidMain("java/com/lightofdot/app/ui")
        val own = Regex("""^import androidx\.compose\.material3\.(Button|TextButton|OutlinedButton|IconButton|Switch)$""")
        for (file in ui.listFiles()!!.filter { it.extension == "kt" }) {
            val direct = file.readLines().filter { own.matches(it) }
            assertTrue("${file.name} uses Material's own: $direct", direct.isEmpty())
        }
        val buttons = File(ui, "Buttons.kt").readText()
        for (name in listOf("Button", "TextButton", "OutlinedButton", "IconButton", "Switch")) {
            assertTrue(name, buttons.contains("\nfun $name("))
        }
    }

    // endregion
}
