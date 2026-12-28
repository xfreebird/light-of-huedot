package com.lightofdot.app.shows

import java.io.ByteArrayOutputStream
import java.nio.ByteBuffer
import java.nio.charset.CharacterCodingException
import java.nio.charset.CodingErrorAction
import java.util.Base64
import java.util.zip.DataFormatException
import java.util.zip.Deflater
import java.util.zip.Inflater
import kotlin.math.abs
import kotlin.math.roundToLong

/**
 * What a show link holds: a name, which may be empty, and steps. Nothing about the person who made it, their
 * bridge, their rooms or their lights.
 */
data class SharedShow(val name: String, val steps: List<TimelineStep>) {

    /** The show as one of the user's own, under [id], and under [fallbackName] when the link gave no name. */
    fun toCustomShow(id: String, fallbackName: String): CustomShow =
        CustomShow(id, name.ifBlank { fallbackName }, steps).sanitized()
}

/**
 * Show links: how a show the user made travels to someone else. The format is the same in every app and is
 * written down in `spec/show-link.md`; the tests read the vectors in `spec/show-link-vectors.json`.
 *
 *     token = "1" + base64url( raw DEFLATE( UTF-8( {"n": name, "s": [[durationMs, fadeMs, [[h, s, b], …]], …]} ) ) )
 *
 * A link is something a stranger wrote. [decode] is the only way from a link to a show: it limits how long
 * the token and what it unpacks to may be, reads the JSON with a reader that takes nothing but JSON, and
 * brings every value into the range the app works with. Nothing here plays anything.
 */
object ShareLink {
    /** What Share produces. The token is in the fragment, which a browser does not send to the server. */
    const val WEB_PREFIX = "https://xfreebird.github.io/light-of-huedot/show/#"

    /** What the web page's button opens. */
    const val APP_PREFIX = "lightofhuedot://import/"

    const val MAX_TOKEN_CHARS = 16_384
    const val MAX_JSON_BYTES = 65_536

    private const val VERSION = '1'
    private val TOKEN = Regex("1[A-Za-z0-9_-]{8,}")

    /** Where a token may follow in a longer text, most telling first. */
    private val MARKERS = listOf(WEB_PREFIX, APP_PREFIX, "/show/#", "import/")

    // region Writing

    /** The token for [show]. Two apps may write different tokens for one show; they read each other's. */
    fun encode(show: CustomShow): String {
        val clean = show.sanitized()
        val raw = compactJson(clean.name, clean.steps).toByteArray(Charsets.UTF_8)
        val squeezer = Deflater(Deflater.BEST_COMPRESSION, true)
        try {
            squeezer.setInput(raw)
            squeezer.finish()
            val packed = ByteArrayOutputStream(raw.size / 2 + 16)
            val buffer = ByteArray(1024)
            while (!squeezer.finished()) {
                packed.write(buffer, 0, squeezer.deflate(buffer))
            }
            return VERSION + Base64.getUrlEncoder().withoutPadding().encodeToString(packed.toByteArray())
        } finally {
            squeezer.end()
        }
    }

    /** The link Share hands out for [show]. */
    fun webLink(show: CustomShow): String = WEB_PREFIX + encode(show)

    /**
     * Whether two shows are the same to someone looking at them: the same name and, as exactly as a link
     * carries them, the same steps.
     */
    fun same(first: CustomShow, second: CustomShow): Boolean {
        val one = first.sanitized()
        val other = second.sanitized()
        return compactJson(one.name, one.steps) == compactJson(other.name, other.steps)
    }

    /** The JSON inside a token: no spaces, whole milliseconds, colours with at most three decimals. */
    internal fun compactJson(name: String, steps: List<TimelineStep>): String {
        val out = StringBuilder(64 + steps.size * 48)
        out.append("{\"n\":")
        quote(out, name)
        out.append(",\"s\":[")
        steps.forEachIndexed { index, step ->
            if (index > 0) out.append(',')
            out.append('[').append(step.durationMs.roundToLong()).append(',').append(step.fadeMs.roundToLong()).append(",[")
            step.colors.forEachIndexed { place, color ->
                if (place > 0) out.append(',')
                out.append('[').append(number(color.hue))
                    .append(',').append(number(color.saturation))
                    .append(',').append(number(color.brightness))
                    .append(']')
            }
            out.append("]]")
        }
        return out.append("]}").toString()
    }

    /** At most three decimals and no zeros at the end: 0.5, 1, 0.083. */
    private fun number(value: Double): String {
        val thousandths = ((if (value.isFinite()) value else 0.0) * 1_000.0).roundToLong()
        val sign = if (thousandths < 0) "-" else ""
        val whole = abs(thousandths) / 1_000
        val part = (abs(thousandths) % 1_000).toString().padStart(3, '0').trimEnd('0')
        return if (part.isEmpty()) "$sign$whole" else "$sign$whole.$part"
    }

    private fun quote(out: StringBuilder, text: String) {
        out.append('"')
        for (char in text) {
            when {
                char == '"' -> out.append("\\\"")
                char == '\\' -> out.append("\\\\")
                char == '\n' -> out.append("\\n")
                char == '\r' -> out.append("\\r")
                char == '\t' -> out.append("\\t")
                char == '\b' -> out.append("\\b")
                char == '\u000C' -> out.append("\\f")
                char < ' ' -> out.append("\\u").append(char.code.toString(16).padStart(4, '0'))
                else -> out.append(char)
            }
        }
        out.append('"')
    }

    // endregion

    // region Reading

    /** The show in [text], which may be a web link, an app link or a bare token with other text around it. */
    fun read(text: String?): SharedShow? = tokenIn(text)?.let { decode(it) }

    /**
     * The token in [text]: what follows `/show/#` or `import/`, or else the whole text when it is nothing
     * but a token. Null when there is none.
     */
    fun tokenIn(text: String?): String? {
        val trimmed = text?.trim() ?: return null
        for (marker in MARKERS) {
            val at = trimmed.indexOf(marker)
            if (at < 0) continue
            TOKEN.matchAt(trimmed, at + marker.length)?.let { return it.value }
        }
        // Padding is allowed at the end of a token, and is not part of it.
        return trimmed.trimEnd('=').takeIf { TOKEN.matches(it) }
    }

    /**
     * The sound a link names beside its show, or null (spec/community-sound.md, section 3). It never refuses:
     * a link whose sound is incomplete or badly written is a link without a sound, and its show is read as
     * before.
     *
     * The parameters open straight after the token, with "&" in a web link and "?" in an app link. They are
     * the characters from there up to the first that is not a small letter, a digit, ".", "-", "=" or "&",
     * without the full stops at their end: a sentence may end after a link. Nothing is decoded and nothing
     * is trimmed, so "%2D" is not a hyphen. A bare token has no parameters.
     */
    fun soundIn(text: String?): CommunitySound? {
        val trimmed = text?.trim() ?: return null
        for (marker in MARKERS) {
            val at = trimmed.indexOf(marker)
            if (at < 0) continue
            val token = TOKEN.matchAt(trimmed, at + marker.length) ?: continue
            val rest = trimmed.substring(token.range.last + 1)
            val opener = if (marker.endsWith("#")) '&' else '?'
            if (rest.isEmpty() || rest[0] != opener) return null
            val parameters = rest.substring(1).takeWhile { it in PARAMETER_CHARS }.trimEnd('.')
            val given = HashMap<String, String>()
            for (piece in parameters.split('&')) {
                val name = piece.substringBefore('=')
                // Any other name is passed over.
                if (name != "sound" && name != "size" && name != "sum") continue
                // Each once.
                if (name in given) return null
                given[name] = piece.substringAfter('=', "")
            }
            return CommunitySound.of(given["sound"], given["size"], given["sum"])
        }
        return null
    }

    private const val PARAMETER_CHARS = "abcdefghijklmnopqrstuvwxyz0123456789.=&-"

    /** The show a token holds, or null when the token is refused. */
    fun decode(token: String): SharedShow? {
        if (token.length > MAX_TOKEN_CHARS || token.isEmpty() || token[0] != VERSION) return null
        val packed = try {
            Base64.getUrlDecoder().decode(token.substring(1).trimEnd('='))
        } catch (e: IllegalArgumentException) {
            return null
        }
        val raw = inflate(packed) ?: return null
        val text = utf8(raw) ?: return null
        val root = try {
            StrictJson(text).read()
        } catch (e: StrictJson.Malformed) {
            return null
        }
        if (root !is Map<*, *>) return null
        val items = root["s"] as? List<*> ?: return null

        val steps = ArrayList<TimelineStep>()
        for (item in items.take(CustomShow.MAX_STEPS)) {
            val parts = item as? List<*> ?: continue
            if (parts.size < 3) continue
            val duration = finite(parts[0]) ?: continue
            val fade = finite(parts[1]) ?: continue
            val colourItems = parts[2] as? List<*> ?: continue
            val colours = ArrayList<StepColor>()
            for (colourItem in colourItems) {
                val values = colourItem as? List<*> ?: continue
                if (values.size < 3) continue
                val hue = finite(values[0]) ?: continue
                val saturation = finite(values[1]) ?: continue
                val brightness = finite(values[2]) ?: continue
                colours += StepColor(hue.coerceIn(0.0, 1.0), saturation.coerceIn(0.0, 1.0), brightness.coerceIn(0.0, 1.0))
                if (colours.size == CustomShow.MAX_COLORS) break
            }
            if (colours.isEmpty()) continue
            val length = duration.coerceIn(CustomShow.MIN_DURATION_MS, CustomShow.MAX_DURATION_MS)
            steps += TimelineStep(length, fade.coerceIn(0.0, length), colours)
        }
        if (steps.isEmpty()) return null

        val name = (root["n"] as? String).orEmpty().trim()
        return SharedShow(firstCharacters(name, CustomShow.MAX_NAME_LENGTH), steps)
    }

    /** Unpacks raw DEFLATE, and gives up as soon as more comes out than a show could ever need. */
    private fun inflate(packed: ByteArray): ByteArray? {
        val opener = Inflater(true)
        try {
            // Without a wrapper the unpacker may want one byte after the end of the data; it is never read as data.
            opener.setInput(packed + 0.toByte())
            val out = ByteArrayOutputStream(minOf(packed.size * 4 + 64, MAX_JSON_BYTES))
            val buffer = ByteArray(4096)
            while (!opener.finished()) {
                val count = opener.inflate(buffer)
                // Nothing more comes: the data ended early, or asks for a dictionary no show link has.
                if (count == 0) break
                if (out.size() + count > MAX_JSON_BYTES) return null
                out.write(buffer, 0, count)
            }
            return out.toByteArray()
        } catch (e: DataFormatException) {
            return null
        } finally {
            opener.end()
        }
    }

    /** The bytes as text, or null when they are not UTF-8. */
    private fun utf8(bytes: ByteArray): String? = try {
        Charsets.UTF_8.newDecoder()
            .onMalformedInput(CodingErrorAction.REPORT)
            .onUnmappableCharacter(CodingErrorAction.REPORT)
            .decode(ByteBuffer.wrap(bytes))
            .toString()
    } catch (e: CharacterCodingException) {
        null
    }

    private fun finite(value: Any?): Double? = (value as? Double)?.takeIf { it.isFinite() }

    /** The first [count] characters of [text], counting an emoji and the like as one. */
    private fun firstCharacters(text: String, count: Int): String =
        if (text.codePointCount(0, text.length) <= count) text else text.substring(0, text.offsetByCodePoints(0, count))

    // endregion
}

/**
 * Reads JSON as RFC 8259 writes it and nothing looser: no comments, no single quotes, no bare words, no
 * trailing commas, one value and then the end. Objects become maps, lists become lists, numbers become
 * doubles. It goes no deeper than [MAX_DEPTH] levels, so a text of nothing but brackets cannot exhaust the
 * stack. The JSON reader that comes with Android forgives much more than this, which is why a link does not
 * go through it.
 */
internal class StrictJson(private val text: String) {

    class Malformed : Exception()

    private var at = 0

    fun read(): Any? {
        skipSpace()
        val value = value(0)
        skipSpace()
        if (at != text.length) throw Malformed()
        return value
    }

    private fun value(depth: Int): Any? {
        if (depth > MAX_DEPTH || at >= text.length) throw Malformed()
        return when (val next = text[at]) {
            '{' -> map(depth)
            '[' -> list(depth)
            '"' -> string()
            't' -> word("true", true)
            'f' -> word("false", false)
            'n' -> word("null", null)
            else -> if (next == '-' || next in '0'..'9') number() else throw Malformed()
        }
    }

    private fun map(depth: Int): Map<String, Any?> {
        val map = LinkedHashMap<String, Any?>()
        at += 1
        skipSpace()
        if (peek() == '}') {
            at += 1
            return map
        }
        while (true) {
            skipSpace()
            if (peek() != '"') throw Malformed()
            val name = string()
            skipSpace()
            if (peek() != ':') throw Malformed()
            at += 1
            skipSpace()
            map[name] = value(depth + 1)
            skipSpace()
            when (peek()) {
                ',' -> at += 1
                '}' -> {
                    at += 1
                    return map
                }
                else -> throw Malformed()
            }
        }
    }

    private fun list(depth: Int): List<Any?> {
        val list = ArrayList<Any?>()
        at += 1
        skipSpace()
        if (peek() == ']') {
            at += 1
            return list
        }
        while (true) {
            skipSpace()
            list += value(depth + 1)
            skipSpace()
            when (peek()) {
                ',' -> at += 1
                ']' -> {
                    at += 1
                    return list
                }
                else -> throw Malformed()
            }
        }
    }

    private fun string(): String {
        val out = StringBuilder()
        at += 1
        while (true) {
            if (at >= text.length) throw Malformed()
            val char = text[at++]
            when {
                char == '"' -> return out.toString()
                char < ' ' -> throw Malformed()
                char != '\\' -> out.append(char)
                else -> {
                    if (at >= text.length) throw Malformed()
                    when (val escaped = text[at++]) {
                        '"', '\\', '/' -> out.append(escaped)
                        'b' -> out.append('\b')
                        'f' -> out.append('\u000C')
                        'n' -> out.append('\n')
                        'r' -> out.append('\r')
                        't' -> out.append('\t')
                        'u' -> {
                            if (at + 4 > text.length) throw Malformed()
                            var code = 0
                            repeat(4) {
                                val digit = Character.digit(text[at++], 16)
                                if (digit < 0) throw Malformed()
                                code = code * 16 + digit
                            }
                            out.append(code.toChar())
                        }
                        else -> throw Malformed()
                    }
                }
            }
        }
    }

    private fun number(): Double {
        val start = at
        if (peek() == '-') at += 1
        when (peek()) {
            '0' -> at += 1
            in '1'..'9' -> digits()
            else -> throw Malformed()
        }
        if (peek() == '.') {
            at += 1
            digits()
        }
        if (peek() == 'e' || peek() == 'E') {
            at += 1
            if (peek() == '+' || peek() == '-') at += 1
            digits()
        }
        return text.substring(start, at).toDoubleOrNull() ?: throw Malformed()
    }

    /** One digit or more. */
    private fun digits() {
        val start = at
        while (peek() in '0'..'9') at += 1
        if (at == start) throw Malformed()
    }

    private fun word(word: String, value: Any?): Any? {
        if (!text.startsWith(word, at)) throw Malformed()
        at += word.length
        return value
    }

    /** The character at the reading position, or NUL at the end of the text. */
    private fun peek(): Char = if (at < text.length) text[at] else '\u0000'

    private fun skipSpace() {
        while (at < text.length && (text[at] == ' ' || text[at] == '\n' || text[at] == '\r' || text[at] == '\t')) at += 1
    }

    private companion object {
        /** A show needs five levels; the rest is room for what a later version may add. */
        const val MAX_DEPTH = 32
    }
}
