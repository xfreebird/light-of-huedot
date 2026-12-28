import Foundation
import Observation

/// What the UI draws for one dot: where it is heading and how long it takes to get there.
struct DotVisual: Equatable, Identifiable, Sendable {
    let id: Int
    var state: DotState
    var transitionMs: Double
    /// Bumped on every change so views know when to start a new animation.
    var revision = 0
}

/// A frame after the speed and brightness settings are applied, in real milliseconds.
struct RenderedFrame: Equatable, Sendable {
    var dots: [Int: DotCommand] = [:]
    var all: DotCommand?
    var holdMs: Double
}

/// Something that turns rendered frames into light.
@MainActor
protocol ShowOutput: AnyObject {
    func apply(_ frame: RenderedFrame)
}

/// Runs one show: asks the pattern for frames, paces them to what a Hue Bridge can take,
/// and publishes the result for the dot preview and, when attached, for the lights.
@MainActor
@Observable
final class ShowEngine {
    /// The bridge handles about ten light commands a second; the engine stays a little under that.
    static let lightIntervalMs = 125.0
    /// Group commands fan out to every lamp, so the bridge wants at most one a second.
    static let groupIntervalMs = 1_000.0

    let config: ShowConfig
    let count: Int
    /// Whether a frame for all dots goes out as one group command (true in previews and demo mode).
    let groupAvailable: Bool
    var speed: Double
    var brightness: Double
    /// How many lights the bridge drives in all: this show's own and those of the shows that play in
    /// other places. The bridge passes on a fixed number of commands a second whatever the number of
    /// lights, so with twice the lights each one is reached half as often, and the show waits twice as
    /// long between its frames and fades twice as long (spec/rooms.md, section 2). Never taken as less
    /// than the show's own lights.
    @ObservationIgnored var drivenLights: Int
    private(set) var dots: [DotVisual]
    /// The number of the frame now showing, counted from 0. For a custom show this is its step, before wrapping.
    private(set) var frameIndex = 0
    private(set) var isRunning = false
    private(set) var isPaused = false
    /// What the frame now showing was made from, for a show that follows sound; nil for every other show.
    private(set) var heard: SoundReading?

    @ObservationIgnored var output: ShowOutput?
    /// Where a show that follows sound gets what the microphone hears. Without one, as in a preview, the
    /// show follows a made-up tune, so only the show that really plays ever listens.
    @ObservationIgnored var soundSource: (() -> SoundReading)?
    /// Called once, when the show's first frame has gone to its output. What may only follow a show's
    /// first changes waits for this (spec/on-the-bridge.md, section 2).
    @ObservationIgnored var onFirstFrame: (() -> Void)?
    @ObservationIgnored private var pattern: any ShowPattern
    @ObservationIgnored private var context: PatternContext
    @ObservationIgnored private var task: Task<Void, Never>?
    /// The brightness setting the last frame was rendered with.
    @ObservationIgnored private var lastLevel: Double?

    init(
        config: ShowConfig,
        count: Int,
        groupAvailable: Bool = true,
        tuning: ShowTuning = ShowTuning(),
        seed: UInt64 = UInt64.random(in: UInt64.min...UInt64.max)
    ) {
        let dotCount = max(count, 1)
        let tuned = tuning.clamped
        self.config = config
        self.count = dotCount
        self.groupAvailable = groupAvailable
        speed = tuned.speed
        brightness = tuned.brightness
        drivenLights = dotCount
        dots = (0..<dotCount).map {
            DotVisual(id: $0, state: DotState(color: config.base, brightness: 0), transitionMs: 0)
        }
        pattern = makePattern(for: config)
        context = PatternContext(count: dotCount, config: config, random: SeededRandom(seed: seed))
    }

    func start() {
        guard task == nil else { return }
        isRunning = true
        isPaused = false
        task = Task { [weak self] in
            while !Task.isCancelled {
                guard let holdMs = self?.advance() else { return }
                try? await Task.sleep(for: .milliseconds(Int(holdMs.rounded())))
            }
        }
    }

    /// Stops sending frames but keeps the show's position, so `resume()` carries on from here.
    func pause() {
        guard isRunning, !isPaused else { return }
        task?.cancel()
        task = nil
        isPaused = true
    }

    func resume() {
        guard isRunning, isPaused else { return }
        task = nil
        start()
    }

    func stop() {
        task?.cancel()
        task = nil
        isRunning = false
        isPaused = false
    }

    /// Produces and applies the next frame. Returns how long to wait before the one after, in real milliseconds.
    @discardableResult
    func advance() -> Double {
        let level = min(max(brightness, 0), 1)
        context.refresh = lastLevel.map { $0 != level } ?? false
        lastLevel = level
        context.sound = soundSource?() ?? SoundReading.demo(elapsedMs: context.elapsedMs)
        if config.pattern == .sound {
            heard = context.sound
        }
        let frame = pattern.next(&context)

        // This show's part of the bridge's budget: all of it alone, half of it beside a place as large.
        let share = Double(max(drivenLights, count)) / Double(count)
        let floorMs: Double
        if frame.all != nil {
            floorMs = (groupAvailable && count > 1 ? Self.groupIntervalMs : Double(count) * Self.lightIntervalMs) * share
        } else {
            floorMs = Double(frame.dots.count) * Self.lightIntervalMs * share
        }
        let holdMs = max(frame.holdMs, 1)
        // A show that follows sound has no pace of its own: it answers as fast as the lights allow.
        let pace = config.pattern == .sound ? 1 : min(max(speed, ShowTuning.speedRange.lowerBound), ShowTuning.speedRange.upperBound)
        let realHoldMs = max(holdMs / pace, frame.minHoldMs, floorMs)
        let stretch = realHoldMs / holdMs

        func render(_ command: DotCommand) -> DotCommand {
            DotCommand(command.state.color, command.state.brightness * level, transitionMs: command.transitionMs * stretch)
        }

        var rendered = RenderedFrame(holdMs: realHoldMs)
        if let all = frame.all {
            let command = render(all)
            rendered.all = command
            for index in dots.indices {
                show(command, at: index)
            }
        }
        for (index, command) in frame.dots where dots.indices.contains(index) {
            let renderedCommand = render(command)
            rendered.dots[index] = renderedCommand
            show(renderedCommand, at: index)
        }
        output?.apply(rendered)
        if let onFirstFrame {
            self.onFirstFrame = nil
            onFirstFrame()
        }

        frameIndex = context.step
        context.step += 1
        context.elapsedMs += frame.holdMs
        return realHoldMs
    }

    private func show(_ command: DotCommand, at index: Int) {
        dots[index].state = command.state
        dots[index].transitionMs = command.transitionMs
        dots[index].revision += 1
    }
}
