import Foundation

/// Builds the pattern that drives `config`.
func makePattern(for config: ShowConfig) -> any ShowPattern {
    switch config.pattern {
    case .wave: return WavePattern()
    case .flicker: return FlickerPattern()
    case .lightning: return LightningPattern()
    case .chase: return ChasePattern()
    case .beat: return BeatPattern()
    case .sparkle: return SparklePattern()
    case .lava: return LavaPattern()
    case .breathe: return BreathePattern()
    case .timeline: return TimelinePattern()
    case .sound: return SoundPattern()
    }
}

/// Picks a random dot, avoiding `last` when there is more than one dot.
func pickDot(count: Int, avoiding last: Int, random: inout SeededRandom) -> Int {
    guard count > 1 else { return 0 }
    var index = random.int(count)
    if index == last {
        index = (index + 1 + random.int(count - 1)) % count
    }
    return index
}

/// A palette that travels across the dots. One dot is retargeted per step, and each gets a
/// transition as long as the time until its next visit, so the lamps themselves do the blending.
struct WavePattern: ShowPattern {
    mutating func next(_ context: inout PatternContext) -> ShowFrame {
        let config = context.config
        if context.step == 0 {
            let opening = DotCommand(Palette.sample(config.palette, at: 0), config.midBrightness, transitionMs: 800)
            return ShowFrame(all: opening, holdMs: 900)
        }
        let count = Double(context.count)
        let index = (context.step - 1) % context.count
        let revisit = count * config.stepMs
        let time = context.elapsedMs + revisit
        let offset = Double(index) / count
        let color = Palette.sample(config.palette, at: time / config.cycleMs + config.spread * offset)
        let swell = 0.5 + 0.5 * sin(2 * Double.pi * (time / config.swellMs + offset))
        let brightness = config.minBrightness + (config.maxBrightness - config.minBrightness) * swell
        return ShowFrame(dots: [index: DotCommand(color, brightness, transitionMs: revisit)], holdMs: config.stepMs)
    }
}

/// Fire: mostly bright, with quick random dips, one dot at a time.
struct FlickerPattern: ShowPattern {
    private var last = -1
    private var colors: [Int: RGB] = [:]

    mutating func next(_ context: inout PatternContext) -> ShowFrame {
        let config = context.config
        if context.step == 0 {
            return ShowFrame(all: DotCommand(config.opening, config.midBrightness, transitionMs: 600), holdMs: 700)
        }
        let index = pickDot(count: context.count, avoiding: last, random: &context.random)
        last = index
        let dip = context.random.unit()
        let brightness = config.maxBrightness - (config.maxBrightness - config.minBrightness) * dip * dip
        var color = colors[index] ?? config.opening
        if context.random.unit() < 0.4 {
            color = Palette.sample(config.palette, at: context.random.unit())
        }
        colors[index] = color
        let transition = 120 + context.random.unit() * 280
        let hold = config.stepMs * (0.6 + context.random.unit() * 0.9)
        return ShowFrame(dots: [index: DotCommand(color, brightness, transitionMs: transition)], holdMs: hold)
    }
}

/// A dim sky with slow drifts and occasional strikes on a few dots, or on all of them.
struct LightningPattern: ShowPattern {
    private var queue: [ShowFrame] = []

    mutating func next(_ context: inout PatternContext) -> ShowFrame {
        let config = context.config
        if context.step == 0 {
            return ShowFrame(all: DotCommand(config.base, config.baseBrightness, transitionMs: 1_200), holdMs: 1_500)
        }
        if queue.isEmpty {
            generate(&context)
        }
        return queue.removeFirst()
    }

    private mutating func generate(_ context: inout PatternContext) {
        let config = context.config
        if context.random.unit() < 0.55 {
            let index = context.random.int(context.count)
            let level = config.baseBrightness * (0.7 + context.random.unit() * 0.6)
            let hold = 1_200 + context.random.unit() * 2_200
            queue.append(ShowFrame(dots: [index: DotCommand(config.base, level, transitionMs: 1_800)], holdMs: hold))
            return
        }

        let everything = context.count > 1 && context.random.unit() < 0.2
        var targets: [Int] = []
        if !everything {
            let wanted = 1 + context.random.int(min(3, context.count))
            var pool = Array(0..<context.count)
            for _ in 0..<wanted where !pool.isEmpty {
                targets.append(pool.remove(at: context.random.int(pool.count)))
            }
        }
        func frame(_ command: DotCommand, holdMs: Double, minHoldMs: Double) -> ShowFrame {
            if everything {
                return ShowFrame(all: command, holdMs: holdMs, minHoldMs: minHoldMs)
            }
            var dots: [Int: DotCommand] = [:]
            for target in targets {
                dots[target] = command
            }
            return ShowFrame(dots: dots, holdMs: holdMs, minHoldMs: minHoldMs)
        }

        let flash = config.paletteColor(context.random.int(config.palette.count))
        let settle = 500 + context.random.unit() * 500
        queue.append(frame(DotCommand(flash, config.maxBrightness, transitionMs: 0), holdMs: 110, minHoldMs: 90))
        queue.append(frame(DotCommand(config.base, config.baseBrightness, transitionMs: settle), holdMs: 450, minHoldMs: 320))
        if context.random.unit() < 0.4 {
            let rest = 900 + context.random.unit() * 1_500
            queue.append(frame(DotCommand(flash, config.maxBrightness * 0.6, transitionMs: 0), holdMs: 90, minHoldMs: 90))
            queue.append(frame(DotCommand(config.base, config.baseBrightness, transitionMs: 700), holdMs: rest, minHoldMs: 320))
        }
    }
}

/// One bright dot bouncing end to end, leaving a fading tail.
struct ChasePattern: ShowPattern {
    private var previous: Int?

    mutating func next(_ context: inout PatternContext) -> ShowFrame {
        let config = context.config
        if context.step == 0 {
            return ShowFrame(all: DotCommand(config.base, config.baseBrightness, transitionMs: 700), holdMs: 800)
        }
        let n = context.step - 1
        if context.count == 1 {
            let command = n % 2 == 0
                ? DotCommand(Palette.sample(config.palette, at: Double(n) / 6), config.maxBrightness, transitionMs: config.stepMs * 0.4)
                : DotCommand(config.base, config.baseBrightness, transitionMs: config.stepMs * 0.8)
            return ShowFrame(dots: [0: command], holdMs: config.stepMs)
        }
        let period = 2 * (context.count - 1)
        let position = n % period
        let head = position < context.count ? position : period - position
        let color = Palette.sample(config.palette, at: Double(n) / (Double(context.count) * 6))
        var dots = [head: DotCommand(color, config.maxBrightness, transitionMs: config.stepMs * 0.35)]
        if let previous, previous != head {
            dots[previous] = DotCommand(config.base, config.baseBrightness, transitionMs: config.stepMs * 2.5)
        }
        previous = head
        return ShowFrame(dots: dots, holdMs: config.stepMs)
    }
}

/// Colour jumps on a steady beat. At most four dots change per beat so the bridge can keep up.
struct BeatPattern: ShowPattern {
    mutating func next(_ context: inout PatternContext) -> ShowFrame {
        let config = context.config
        if context.step == 0 {
            return ShowFrame(all: DotCommand(config.opening, config.minBrightness, transitionMs: 300), holdMs: 500)
        }
        let n = context.step - 1
        let groupCount = (context.count + 3) / 4
        let level = n % 4 == 0
            ? config.maxBrightness
            : config.minBrightness + (config.maxBrightness - config.minBrightness) * 0.6
        var dots: [Int: DotCommand] = [:]
        for index in 0..<context.count where index % groupCount == n % groupCount {
            dots[index] = DotCommand(config.paletteColor(n + index), level, transitionMs: 60)
        }
        return ShowFrame(dots: dots, holdMs: config.stepMs, minHoldMs: 350)
    }
}

/// A dark base where single dots flare up and fade back.
struct SparklePattern: ShowPattern {
    private var lit: [Int] = []
    private var last = -1

    mutating func next(_ context: inout PatternContext) -> ShowFrame {
        let config = context.config
        if context.step == 0 {
            return ShowFrame(all: DotCommand(config.base, config.baseBrightness, transitionMs: 900), holdMs: 1_000)
        }
        if lit.isEmpty {
            let target = pickDot(count: context.count, avoiding: last, random: &context.random)
            last = target
            lit = [target]
            if config.burst, context.count >= 4, context.random.unit() < 0.35 {
                lit.append((target + 1) % context.count)
            }
            let color = config.paletteColor(context.random.int(config.palette.count))
            let span = config.maxBrightness - config.minBrightness
            let level = config.minBrightness + span * (0.6 + 0.4 * context.random.unit())
            let command = DotCommand(color, level, transitionMs: config.attackMs)
            var dots: [Int: DotCommand] = [:]
            for index in lit {
                dots[index] = command
            }
            return ShowFrame(dots: dots, holdMs: config.attackMs + 120, minHoldMs: 150)
        }
        let command = DotCommand(config.base, config.baseBrightness, transitionMs: config.decayMs)
        var dots: [Int: DotCommand] = [:]
        for index in lit {
            dots[index] = command
        }
        lit = []
        return ShowFrame(dots: dots, holdMs: config.stepMs * (0.5 + context.random.unit()), minHoldMs: 200)
    }
}

/// Each dot wanders slowly through the palette on its own.
struct LavaPattern: ShowPattern {
    private var order: [Int] = []

    mutating func next(_ context: inout PatternContext) -> ShowFrame {
        let config = context.config
        if context.step == 0 {
            return ShowFrame(all: DotCommand(config.opening, config.midBrightness, transitionMs: 1_000), holdMs: 1_100)
        }
        if order.isEmpty {
            order = Array(0..<context.count)
            order.shuffle(using: &context.random)
        }
        let index = order.removeLast()
        let color = Palette.sample(config.palette, at: context.random.unit())
        let level = config.minBrightness + (config.maxBrightness - config.minBrightness) * context.random.unit()
        let drift = Double(context.count) * config.stepMs * (0.8 + 0.6 * context.random.unit())
        let transition = min(max(drift, 1_500), 12_000)
        return ShowFrame(dots: [index: DotCommand(color, level, transitionMs: transition)], holdMs: config.stepMs)
    }
}

/// The whole room breathes in and out, stepping through the palette one breath at a time.
struct BreathePattern: ShowPattern {
    private var breath = 0
    private var inhaling = true

    mutating func next(_ context: inout PatternContext) -> ShowFrame {
        let config = context.config
        let color = config.paletteColor(breath)
        if inhaling {
            inhaling = false
            return ShowFrame(all: DotCommand(color, config.maxBrightness, transitionMs: config.stepMs), holdMs: config.stepMs + 300)
        }
        inhaling = true
        breath += 1
        let exhale = config.stepMs * 1.5
        return ShowFrame(all: DotCommand(color, config.minBrightness, transitionMs: exhale), holdMs: exhale + 300)
    }
}

/// A show made in the editor: its steps play in order and repeat. There is no separate opening frame, and
/// only the dots whose colour differs from the step before are sent again.
struct TimelinePattern: ShowPattern {
    /// The colour each dot was last sent, or nil before its first.
    private var shown: [StepColor?] = []

    mutating func next(_ context: inout PatternContext) -> ShowFrame {
        let steps = context.config.timeline
        guard !steps.isEmpty else {
            return ShowFrame(all: DotCommand(context.config.base, 0.5, transitionMs: 800), holdMs: 1_000)
        }
        if shown.count != context.count || context.refresh {
            shown = Array(repeating: nil, count: context.count)
        }
        let step = steps[context.step % steps.count]
        let minHoldMs = step.isAbrupt ? 350.0 : 0
        guard let first = step.colors.first else {
            return ShowFrame(holdMs: step.durationMs, minHoldMs: minHoldMs)
        }

        if step.colors.count == 1 {
            if shown.allSatisfy({ $0 == first }) {
                return ShowFrame(holdMs: step.durationMs, minHoldMs: minHoldMs)
            }
            shown = Array(repeating: first, count: context.count)
            let command = DotCommand(first.rgb, first.brightness, transitionMs: step.fadeMs)
            return ShowFrame(all: command, holdMs: step.durationMs, minHoldMs: minHoldMs)
        }

        var dots: [Int: DotCommand] = [:]
        for index in 0..<context.count {
            let color = step.colors[index % step.colors.count]
            if shown[index] != color {
                dots[index] = DotCommand(color.rgb, color.brightness, transitionMs: step.fadeMs)
                shown[index] = color
            }
        }
        return ShowFrame(dots: dots, holdMs: step.durationMs, minHoldMs: minHoldMs)
    }
}
