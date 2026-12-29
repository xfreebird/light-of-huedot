package com.lightofdot.app.shows

import com.lightofdot.app.sound.SoundReading
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.launch
import kotlin.math.roundToInt
import kotlin.math.roundToLong
import kotlin.random.Random

/** What the screen draws for one dot: where it is heading and how long the move takes in real time. */
data class DotVisual(val state: DotState, val transitionMs: Int)

/** A frame after speed, brightness and bridge pacing have been applied: transitions are real milliseconds. */
data class RenderedFrame(val dots: Map<Int, DotCommand> = emptyMap(), val all: DotCommand? = null)

/** How long a frame really lasts, and by how much its transitions are stretched to match. */
data class FrameTiming(val realHoldMs: Double, val stretch: Double)

/**
 * What the bridge is being asked to do by all the shows that play at one time: how many [lights] they drive
 * between them, and how many of them reach their lights with a room command ([groups]). A show paces itself
 * by these and not only by its own lights, because the bridge's budget is one for all places (spec/rooms.md).
 */
data class ShowLoad(val lights: Int, val groups: Int)

/**
 * Runs one show: asks the pattern for frames, paces them, and hands them to the lights and the screen.
 *
 * With no [output] the engine only drives the on-screen dots, which is how previews and demo mode work.
 * [groupAvailable] says whether "every dot at once" can go out as a single room command; it decides how long
 * such a frame has to last so the bridge is never sent more than it can handle.
 */
class ShowEngine(
    val config: ShowConfig,
    count: Int,
    val groupAvailable: Boolean,
    private val output: ((RenderedFrame) -> Unit)? = null,
    random: Random = Random.Default,
) {
    val count: Int = count.coerceAtLeast(1)

    /**
     * Everything that plays at this moment, this show included. While it is null the show paces itself as
     * the only one, which is what a preview does.
     */
    @Volatile
    var load: ShowLoad? = null

    /** Playback speed, 0.25×–2×. Can be changed while the show runs. */
    @Volatile
    var speed: Double = ShowTuning.DEFAULT_SPEED
        set(value) {
            field = value.coerceIn(ShowTuning.MIN_SPEED, ShowTuning.MAX_SPEED)
        }

    /** Overall brightness, 0.1–1. Can be changed while the show runs. */
    @Volatile
    var brightness: Double = ShowTuning.DEFAULT_BRIGHTNESS
        set(value) {
            field = value.coerceIn(ShowTuning.MIN_BRIGHTNESS, ShowTuning.MAX_BRIGHTNESS)
        }

    /**
     * Where the Live Sound show hears from: the microphone while the show really plays. With none, as in
     * previews, the show follows a made-up sound instead, so a preview never opens the microphone.
     */
    @Volatile
    var soundSource: (() -> SoundReading)? = null

    private val pattern = patternFor(config.pattern)
    private val context = PatternContext(count = this.count, config = config, random = random)
    private val visuals = MutableStateFlow(List(this.count) { DotVisual(DotState(config.base, 0.0), 0) })
    private val paused = MutableStateFlow(false)
    private val frameNumber = MutableStateFlow(0)
    private var job: Job? = null
    private var uncommittedHoldMs = 0.0

    /** The brightness setting the last frame went out with; null before the first frame. */
    private var lastLevel: Double? = null

    /** One entry per dot, updated on every frame. */
    val dots: StateFlow<List<DotVisual>> = visuals.asStateFlow()

    /**
     * The number of the frame most recently applied, counting from 0. For a show made in the editor this,
     * modulo its number of steps, is the step now showing.
     */
    val frame: StateFlow<Int> = frameNumber.asStateFlow()

    val isRunning: Boolean get() = job?.isActive == true

    /** True between [pause] and [resume]. */
    val isPaused: Boolean get() = paused.value

    fun start(scope: CoroutineScope) {
        if (isRunning) return
        job = scope.launch { play() }
    }

    fun stop() {
        job?.cancel()
        job = null
    }

    /** Stops sending new frames until [resume]; the lights keep whatever they last received. */
    fun pause() {
        paused.value = true
    }

    fun resume() {
        paused.value = false
    }

    /** Plays until the calling coroutine is cancelled. */
    suspend fun play() {
        while (true) {
            paused.first { !it }
            val holdMs = advance()
            delay(holdMs.roundToLong().coerceAtLeast(1L))
            commit()
        }
    }

    /** Produces the next frame and applies it; returns how long to wait, in real milliseconds. */
    internal fun advance(): Double {
        val level = brightness.coerceIn(0.0, 1.0)
        val before = lastLevel
        context.refresh = before != null && before != level
        lastLevel = level
        context.sound = soundSource?.invoke() ?: SoundReading.demo(context.elapsedMs)
        val frame = pattern.next(context)
        // A show that follows sound has no pace of its own: it answers as fast as the lights allow.
        val pace = timing(frame, count, groupAvailable, if (config.listens) 1.0 else speed, load)

        fun render(command: DotCommand) = DotCommand(
            state = DotState(command.state.color, (command.state.brightness * level).coerceIn(0.0, 1.0)),
            transitionMs = command.transitionMs * pace.stretch,
        )

        val rendered = RenderedFrame(
            dots = frame.dots.filterKeys { it in 0 until count }.mapValues { render(it.value) },
            all = frame.all?.let { render(it) },
        )
        output?.invoke(rendered)
        publish(rendered)
        frameNumber.value = context.step
        uncommittedHoldMs = frame.holdMs
        return pace.realHoldMs
    }

    /** Moves show time forward by the frame that has just been held. */
    internal fun commit() {
        context.step += 1
        context.elapsedMs += uncommittedHoldMs
        uncommittedHoldMs = 0.0
    }

    private fun publish(frame: RenderedFrame) {
        val next = visuals.value.toMutableList()
        frame.all?.let { command ->
            val visual = command.toVisual()
            for (index in next.indices) next[index] = visual
        }
        for ((index, command) in frame.dots) {
            if (index in next.indices) next[index] = command.toVisual()
        }
        visuals.value = next
    }

    private fun DotCommand.toVisual() = DotVisual(state, transitionMs.roundToInt().coerceAtLeast(0))

    companion object {
        /** The bridge takes about ten light commands a second; the engine budgets one per 125 ms. */
        const val LIGHT_INTERVAL_MS = 125.0

        /** Room-wide commands are heavier: at most one a second. */
        const val GROUP_INTERVAL_MS = 1_000.0

        /**
         * A frame lasts at least as long as its commands take to send, never less than its own lower bound,
         * and otherwise its hold divided by the speed. Transitions are stretched by the same factor.
         *
         * With shows in several places ([load]) the bridge reaches each light less often: its one command
         * every 125 ms goes round all the lights that are driven, and its one room command a second round all
         * the places that use one. So a light command counts for as many as there are lights in all places
         * for each light of this one: twice the lights, twice as long.
         */
        fun timing(
            frame: ShowFrame,
            count: Int,
            groupAvailable: Boolean,
            speed: Double,
            load: ShowLoad? = null,
        ): FrameTiming {
            val holdMs = frame.holdMs.coerceAtLeast(1.0)
            val lightMs = LIGHT_INTERVAL_MS * maxOf(load?.lights ?: count, count) / count.coerceAtLeast(1)
            val floorMs = if (frame.all != null) {
                if (groupAvailable && count > 1) {
                    GROUP_INTERVAL_MS * maxOf(load?.groups ?: 1, 1)
                } else {
                    count * lightMs
                }
            } else {
                frame.dots.size * lightMs
            }
            val realHoldMs = maxOf(holdMs / speed, frame.minHoldMs, floorMs)
            return FrameTiming(realHoldMs = realHoldMs, stretch = realHoldMs / holdMs)
        }
    }
}
