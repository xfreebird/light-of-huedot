package com.lightofdot.app

import android.app.Application
import com.lightofdot.app.l10n.L10n

/**
 * Runs before anything else in the process, whichever way it was started: the launcher, a link, the
 * notification, a shortcut or an assistant. It hands the app's texts to [L10n].
 */
class LightOfHuedotApplication : Application() {
    override fun onCreate() {
        super.onCreate()
        L10n.resources = resources
    }
}
