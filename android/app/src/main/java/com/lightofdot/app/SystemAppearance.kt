package com.lightofdot.app

import android.app.UiModeManager
import android.content.Context
import android.os.Build
import com.lightofdot.app.core.Appearance

/**
 * Tells the system which appearance was chosen in Settings. The app draws its own screens in that appearance
 * either way; what the system needs it for is the screen it shows by itself while the app starts, and the
 * sheets and dialogs that ask the system whether it is dark. The system remembers the answer for the app, so
 * the next start is right from the first moment.
 *
 * Android 12 and later have this. On earlier versions the start-up screen follows the device.
 */
object SystemAppearance {
    fun tell(context: Context, appearance: Appearance) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S) return
        val manager = context.getSystemService(UiModeManager::class.java) ?: return
        manager.setApplicationNightMode(
            when (appearance) {
                // Nothing of the app's own: as the device is.
                Appearance.SYSTEM -> UiModeManager.MODE_NIGHT_AUTO
                Appearance.LIGHT -> UiModeManager.MODE_NIGHT_NO
                Appearance.DARK -> UiModeManager.MODE_NIGHT_YES
            },
        )
    }
}
