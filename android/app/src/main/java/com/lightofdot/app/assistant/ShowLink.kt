package com.lightofdot.app.assistant

import java.net.URI
import java.net.URISyntaxException

/**
 * The link to a show's screen: `lightofhuedot://show/<id>`. It is the same in the iOS app.
 *
 * A link only ever opens the screen. It never starts the show, because a link can come from anywhere (a web
 * page, a message, another app) and some shows flash.
 */
object ShowLink {
    const val SCHEME = "lightofhuedot"
    const val HOST = "show"

    /** `lightofhuedot://import/<token>` carries a show someone shared. What is in it is read by `ShareLink`. */
    const val IMPORT_HOST = "import"

    fun forShow(showId: String): String = URI(SCHEME, HOST, "/$showId", null).toASCIIString()

    /**
     * The link the app hands to itself to play a show: the show's link and, when the request names one, the
     * place to play in as `?place=`. Only the app's own shortcut activity reads the place; a link that comes
     * from outside opens the show's screen and nothing more.
     */
    fun forPlaying(showId: String, place: String?): String =
        URI(SCHEME, HOST, "/$showId", place?.takeIf { it.isNotBlank() }?.let { "$PLACE=$it" }, null).toASCIIString()

    /** The place named in a link made by [forPlaying], or null. */
    fun place(link: String?): String? {
        if (link == null) return null
        val query = try {
            URI(link).query
        } catch (e: URISyntaxException) {
            null
        } ?: return null
        // The place is the only thing a query holds, so a name with "&" in it is still read whole.
        return query.takeIf { it.startsWith("$PLACE=") }?.removePrefix("$PLACE=")?.takeIf { it.isNotBlank() }
    }

    private const val PLACE = "place"

    /** Whether [link] is one that carries a shared show. It says nothing about whether the show can be read. */
    fun carriesShow(link: String?): Boolean {
        val scheme = link?.substringBefore("://", "") ?: return false
        val host = link.substringAfter("://", "").substringBefore('/')
        return SCHEME.equals(scheme, ignoreCase = true) && IMPORT_HOST.equals(host, ignoreCase = true)
    }

    /** The show id in [link], or null when it is not a link to a show. */
    fun showId(link: String?): String? {
        if (link == null) return null
        val uri = try {
            URI(link)
        } catch (e: URISyntaxException) {
            return null
        }
        if (!SCHEME.equals(uri.scheme, ignoreCase = true) || !HOST.equals(uri.host, ignoreCase = true)) return null
        val id = uri.path?.removePrefix("/")?.removeSuffix("/") ?: return null
        return id.takeIf { it.isNotEmpty() && '/' !in it }
    }
}
