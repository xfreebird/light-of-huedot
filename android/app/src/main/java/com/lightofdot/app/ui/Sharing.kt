package com.lightofdot.app.ui

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import com.lightofdot.app.l10n.L10n
import com.lightofdot.app.shows.CustomShow
import com.lightofdot.app.shows.ShareLink

/** What goes out when a show is shared: one line that says what it is, and under it the link. */
fun shareText(show: CustomShow): String {
    val clean = show.sanitized()
    return L10n.shareMessage(clean.name) + "\n" + ShareLink.webLink(clean)
}

/**
 * Hands [show] to the system's share sheet, as text. The link holds the show's name and steps and nothing
 * else: nothing about the person, the bridge, the rooms or the lights.
 */
fun shareShow(context: Context, show: CustomShow) {
    val send = Intent(Intent.ACTION_SEND)
        .setType("text/plain")
        .putExtra(Intent.EXTRA_TEXT, shareText(show))
    val chooser = Intent.createChooser(send, null)
    if (context !is Activity) chooser.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
    try {
        context.startActivity(chooser)
    } catch (e: ActivityNotFoundException) {
        // No app on this device takes text; there is nothing to hand it to.
    }
}
