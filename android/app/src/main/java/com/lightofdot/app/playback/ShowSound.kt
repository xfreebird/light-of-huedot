package com.lightofdot.app.playback

import android.content.Context
import android.graphics.Bitmap
import android.media.MediaMetadata
import android.media.session.MediaSession
import android.media.session.PlaybackState
import android.net.Uri
import android.os.SystemClock
import androidx.annotation.OptIn
import androidx.media3.common.AudioAttributes
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player
import androidx.media3.common.util.UnstableApi
import androidx.media3.exoplayer.ExoPlayer
import com.lightofdot.app.R
import com.lightofdot.app.shows.ShowConfig
import kotlinx.coroutines.CancellableContinuation
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
import java.io.File
import kotlin.coroutines.resume

/**
 * Plays the sound of a show (spec/show-sound.md): one file, in a loop without a gap, for as long as the show
 * plays. It is told which sound is to be heard with [follow] and does the rest: it fades in and out over half
 * a second, waits while the show is paused and carries on from where it was, and changes the volume at once.
 *
 * It behaves as a player of music does on Android:
 * - it plays as media and asks for the device's sound when it starts. Another app that starts to play takes
 *   the sound away for good: the sound stops, the show carries on, and [state] says so. A call takes it for a
 *   moment, and the sound comes back by itself afterwards. Headphones pulled out stop it too.
 * - it has a media session, which is what puts the sound's controls on the lock screen and beside the
 *   notification, lets a headset's button pause it, and gives the system's choice of speakers something to
 *   act on. Pause there pauses the show the sound belongs to; the session only passes that on ([Controls]).
 *
 * The view model owns it, as it owns the show. The service keeps both alive off screen, and is a media
 * playback service for as long as there is a sound. Everything here runs on the main thread.
 */
@OptIn(UnstableApi::class)
class ShowSound(
    context: Context,
    private val controls: Controls,
    /** Draws the picture of a show for the player's controls, away from the main thread. */
    private val picture: suspend (ShowConfig) -> Bitmap,
) {

    /** What the controls of the sound ask for. The view model does it, and the sound follows the show. */
    interface Controls {
        fun pause()
        fun carryOn()
        fun stopAll()
    }

    /** What the session says about the sound: the show's name, where it plays, what Stop is called, and the show. */
    data class About(val title: String, val text: String, val stopLabel: String, val show: ShowConfig? = null)

    private val context = context.applicationContext
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private var player: ExoPlayer? = null
    private var session: MediaSession? = null

    private var cue: SoundCue? = null
    private var about: About? = null

    /** The key of the cue whose file the player holds. */
    private var loaded: String? = null

    /** How loud the player is right now, 0..1; it moves in steps while the sound fades. */
    private var gain = 0f

    /** True once the sound has faded in: from then on a change of volume acts at once. */
    private var steady = false
    private var work: Job? = null
    private var takenOver = false
    private var held = false
    private val failed = HashSet<String>()

    /** What the session was last told, so that it is told again only when something changed. */
    private var told: Triple<About, Boolean, Bitmap?>? = null

    /** The picture of the show the session was last asked about, once it has been drawn. */
    private var art: Pair<ShowConfig, Bitmap>? = null
    private var drawing: Pair<ShowConfig, Job>? = null

    private val current = MutableStateFlow(SoundState())

    /** How the sound is doing, for the screens. */
    val state: StateFlow<SoundState> = current.asStateFlow()

    /** Whether the sound of the cue is to be heard right now, rather than waiting for its show or for the device. */
    val sounding: Boolean get() = cue?.playing == true && !takenOver && !held

    /** Whether the device's sound is this app's to use: nothing has taken it, for good or for a moment. */
    val free: Boolean get() = !takenOver && !held

    /**
     * Says which sound is to be heard, or none. The same key carries on, with whatever changed (playing or
     * waiting, the volume); another key fades the sound before it out and starts this one from the beginning.
     */
    fun follow(next: SoundCue?, about: About? = null) {
        val before = cue
        cue = next
        this.about = about
        if (next == null && before == null && loaded == null) return
        if (next != before) reach()
        tellSession()
        publish()
    }

    /**
     * The person asked for the sound again, by starting a show or pressing play on its controls: it asks for
     * the device's sound once more.
     */
    fun wake() {
        if (!takenOver) return
        takenOver = false
        if (cue != null) reach()
        tellSession()
        publish()
    }

    /** The sound of [showId] is another file now, or the show is to be tried again: it is no longer known as broken. */
    fun forgive(showId: String) {
        if (failed.remove(showId)) publish()
    }

    /** Fades out whatever plays and lets go of the player and the session. */
    fun close() {
        cue = null
        work?.cancel()
        work = scope.launch {
            try {
                fadeTo(0f)
            } finally {
                player?.release()
                player = null
                session?.release()
                session = null
                ShowRemote.mediaSession = null
                scope.cancel()
            }
        }
    }

    /** Brings the player to what [cue] asks for, from wherever it is. A newer call takes over from an older one. */
    private fun reach() {
        work?.cancel()
        work = scope.launch { converge() }
    }

    private suspend fun converge() {
        val want = cue
        if (loaded != null && loaded != want?.key) {
            // One sound at a time: the one before fades out first.
            fadeTo(0f)
            player?.run {
                stop()
                clearMediaItems()
            }
            loaded = null
            steady = false
        }
        if (want == null) return
        val exo = player ?: newPlayer().also { player = it }
        if (loaded == null) {
            setGain(0f)
            exo.setMediaItem(MediaItem.fromUri(Uri.parse(want.uri)))
            exo.repeatMode = Player.REPEAT_MODE_ONE
            exo.prepare()
            loaded = want.key
            publish()
        }
        val target = want.volume.toFloat().coerceIn(0f, 1f)
        if (want.playing && !takenOver) {
            // Asks for the device's sound; when that is refused the listener below hears of it.
            if (!exo.playWhenReady) exo.play()
            if (steady) {
                setGain(target)
            } else {
                fadeTo(target, full = target)
                steady = true
            }
        } else {
            steady = false
            fadeTo(0f, full = target)
            exo.pause()
        }
    }

    /** Moves the loudness to [to] in small steps. How long that takes is a matter of the clock, not of the steps. */
    private suspend fun fadeTo(to: Float, full: Float = gain) {
        val from = gain
        val total = SoundRules.fadeMs(from, to, maxOf(full, from))
        val started = SystemClock.elapsedRealtime()
        while (true) {
            val elapsed = SystemClock.elapsedRealtime() - started
            if (elapsed >= total) break
            setGain(SoundRules.level(from, to, elapsed, total))
            delay(SoundRules.FADE_STEP_MS)
        }
        setGain(to)
    }

    private fun setGain(value: Float) {
        gain = value
        player?.volume = value
    }

    private fun newPlayer(): ExoPlayer {
        val exo = ExoPlayer.Builder(context)
            .setAudioAttributes(
                AudioAttributes.Builder().setUsage(C.USAGE_MEDIA).setContentType(C.AUDIO_CONTENT_TYPE_MUSIC).build(),
                true,
            )
            .setHandleAudioBecomingNoisy(true)
            .build()
        exo.addListener(listener)
        return exo
    }

    private val listener = object : Player.Listener {
        override fun onPlayWhenReadyChanged(playWhenReady: Boolean, reason: Int) {
            val taken = reason == Player.PLAY_WHEN_READY_CHANGE_REASON_AUDIO_FOCUS_LOSS ||
                reason == Player.PLAY_WHEN_READY_CHANGE_REASON_AUDIO_BECOMING_NOISY ||
                reason == Player.PLAY_WHEN_READY_CHANGE_REASON_SUPPRESSED_TOO_LONG
            if (playWhenReady || !taken) return
            // Another app plays now, or the headphones are out. The show carries on; the sound waits to be asked for.
            takenOver = true
            steady = false
            work?.cancel()
            setGain(0f)
            tellSession()
            publish()
        }

        override fun onPlaybackSuppressionReasonChanged(playbackSuppressionReason: Int) {
            // A call: the player holds the sound and carries on by itself afterwards.
            held = playbackSuppressionReason != Player.PLAYBACK_SUPPRESSION_REASON_NONE
            tellSession()
            publish()
        }

        override fun onPlayerError(error: PlaybackException) {
            // The copy is gone or damaged. The show plays on without it, and its screen says so.
            cue?.let { failed += it.showId }
            work?.cancel()
            player?.run {
                stop()
                clearMediaItems()
            }
            loaded = null
            steady = false
            publish()
        }
    }

    private fun publish() {
        current.value = SoundState(
            showId = cue?.showId?.takeIf { loaded != null },
            takenOver = takenOver,
            held = held,
            failed = failed.toSet(),
        )
    }

    // region The media session

    private val callback = object : MediaSession.Callback() {
        override fun onPlay() = controls.carryOn()
        override fun onPause() = controls.pause()
        override fun onStop() = controls.stopAll()
        override fun onCustomAction(action: String, extras: android.os.Bundle?) {
            if (action == ACTION_STOP) controls.stopAll()
        }
    }

    /**
     * Tells the system what is to be heard, so its controls show the show's name and the right button. There
     * is a session only while a show with a sound plays.
     */
    private fun tellSession() {
        val want = cue
        val words = about
        if (want == null || words == null) {
            session?.isActive = false
            told = null
            return
        }
        val playing = sounding
        val art = words.show?.let { artOf(it) }
        val news = Triple(words, playing, art)
        if (told == news) return
        told = news
        val media = session ?: MediaSession(context, SESSION_TAG).also {
            it.setCallback(callback)
            session = it
            ShowRemote.mediaSession = it.sessionToken
        }
        media.setMetadata(
            MediaMetadata.Builder()
                .putString(MediaMetadata.METADATA_KEY_TITLE, words.title)
                .putString(MediaMetadata.METADATA_KEY_ARTIST, words.text)
                // A loop has no end, so there is no length and no bar to drag.
                .putLong(MediaMetadata.METADATA_KEY_DURATION, -1L)
                .apply { if (art != null) putBitmap(MediaMetadata.METADATA_KEY_ALBUM_ART, art) }
                .build(),
        )
        media.setPlaybackState(
            PlaybackState.Builder()
                .setActions(
                    PlaybackState.ACTION_PLAY or PlaybackState.ACTION_PAUSE or
                        PlaybackState.ACTION_PLAY_PAUSE or PlaybackState.ACTION_STOP,
                )
                .addCustomAction(PlaybackState.CustomAction.Builder(ACTION_STOP, words.stopLabel, R.drawable.ic_stop).build())
                .setState(
                    if (playing) PlaybackState.STATE_PLAYING else PlaybackState.STATE_PAUSED,
                    PlaybackState.PLAYBACK_POSITION_UNKNOWN,
                    if (playing) 1f else 0f,
                )
                .build(),
        )
        media.isActive = true
    }

    /**
     * The picture of [show] for the controls, or null while it is still being drawn: the session says the
     * rest at once, and is told again when the picture is there.
     */
    private fun artOf(show: ShowConfig): Bitmap? {
        art?.let { (of, bitmap) -> if (of == show) return bitmap }
        if (drawing?.first == show) return null
        drawing?.second?.cancel()
        // Posted, not at once: whoever asked is in the middle of telling the session.
        drawing = show to scope.launch(Dispatchers.Main) {
            art = show to picture(show)
            drawing = null
            tellSession()
        }
        return null
    }

    // endregion

    companion object {
        private const val SESSION_TAG = "LightOfHuedotSound"
        private const val ACTION_STOP = "com.lightofdot.app.media.STOP"
        private const val PROBE_MS = 15_000L

        /**
         * Whether this device can play [file]: it is opened and read up to its first sound, silently. This is
         * how a file is tried before it becomes a show's sound, so that one the platform cannot play is
         * refused when it is picked and not when the show starts.
         */
        suspend fun canPlay(context: Context, file: File): Boolean = withContext(Dispatchers.Main.immediate) {
            val probe = ExoPlayer.Builder(context.applicationContext).build()
            try {
                withTimeoutOrNull(PROBE_MS) {
                    suspendCancellableCoroutine { answer -> probe.tryOut(file, answer) }
                } ?: false
            } finally {
                probe.release()
            }
        }

        private fun ExoPlayer.tryOut(file: File, answer: CancellableContinuation<Boolean>) {
            addListener(
                object : Player.Listener {
                    override fun onPlaybackStateChanged(playbackState: Int) {
                        if (!answer.isActive) return
                        when (playbackState) {
                            Player.STATE_READY -> answer.resume(
                                currentTracks.groups.any { it.type == C.TRACK_TYPE_AUDIO && it.isSupported },
                            )
                            Player.STATE_ENDED -> answer.resume(false)
                            else -> Unit
                        }
                    }

                    override fun onPlayerError(error: PlaybackException) {
                        if (answer.isActive) answer.resume(false)
                    }
                },
            )
            volume = 0f
            setMediaItem(MediaItem.fromUri(Uri.fromFile(file)))
            prepare()
        }
    }
}
