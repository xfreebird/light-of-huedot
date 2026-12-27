namespace LightOfHuedot.Core;

/// <summary>What one dot (one light) should look like: a colour and a brightness from 0 (off) to 1.</summary>
public readonly record struct DotState(Rgb Color, double Brightness);

/// <summary>Move a dot to <c>State</c>, taking <c>TransitionMs</c> to get there.</summary>
public readonly record struct DotCommand(DotState State, double TransitionMs);

/// <summary>
/// One step of a show. Either single dots change (<see cref="Dots"/>, keyed by dot index, in the order they are
/// to be sent) or every dot gets the same command (<see cref="All"/>). <see cref="HoldMs"/> is how long to wait
/// before the next frame at speed 1×; <see cref="MinHoldMs"/> is a real-time lower bound that speed cannot
/// shorten, which keeps abrupt flashes below three per second.
/// </summary>
public sealed class ShowFrame
{
    public static readonly IReadOnlyDictionary<int, DotCommand> NoDots = new OrderedDictionary<int, DotCommand>();

    public IReadOnlyDictionary<int, DotCommand> Dots { get; init; } = NoDots;
    public DotCommand? All { get; init; }
    public required double HoldMs { get; init; }
    public double MinHoldMs { get; init; }
}

/// <summary>What a pattern knows when it is asked for the next frame. The engine advances <see cref="Step"/> and <see cref="ElapsedMs"/>.</summary>
public sealed class PatternContext(int count, ShowConfig config, Random random)
{
    public int Count { get; } = count;
    public ShowConfig Config { get; } = config;
    public Random Random { get; } = random;
    public int Step { get; set; }
    public double ElapsedMs { get; set; }

    /// <summary>
    /// The brightness setting changed since the last frame, so the dots no longer show what was sent. A pattern
    /// that leaves unchanged dots alone must send them all again.
    /// </summary>
    public bool Refresh { get; set; }

    /// <summary>What is being heard right now; the engine sets it before every frame. Only <see cref="SoundPattern"/> reads it.</summary>
    public SoundReading Sound { get; set; } = SoundReading.Silent;
}

public interface IShowPattern
{
    ShowFrame Next(PatternContext ctx);
}

public static class Patterns
{
    public static IShowPattern For(PatternKind kind) => kind switch
    {
        PatternKind.Wave => new WavePattern(),
        PatternKind.Flicker => new FlickerPattern(),
        PatternKind.Lightning => new LightningPattern(),
        PatternKind.Chase => new ChasePattern(),
        PatternKind.Beat => new BeatPattern(),
        PatternKind.Sparkle => new SparklePattern(),
        PatternKind.Lava => new LavaPattern(),
        PatternKind.Breathe => new BreathePattern(),
        PatternKind.Timeline => new TimelinePattern(),
        PatternKind.Sound => new SoundPattern(),
        _ => throw new ArgumentOutOfRangeException(nameof(kind)),
    };

    /// <summary>A random dot index that differs from <paramref name="previous"/> whenever there is more than one dot.</summary>
    public static int PickDifferent(Random random, int count, int? previous)
    {
        if (count <= 1) return 0;
        if (previous is not { } last || last < 0 || last >= count) return random.Next(count);
        var pick = random.Next(count - 1);
        return pick >= last ? pick + 1 : pick;
    }

    /// <summary>The numbers 0 to <paramref name="count"/> - 1 in a random order.</summary>
    internal static List<int> Shuffled(Random random, int count)
    {
        var order = Enumerable.Range(0, count).ToList();
        for (var i = order.Count - 1; i > 0; i--)
        {
            var j = random.Next(i + 1);
            (order[i], order[j]) = (order[j], order[i]);
        }
        return order;
    }

    internal static ShowFrame Intro(DotState state, double transitionMs, double holdMs) =>
        new() { All = new DotCommand(state, transitionMs), HoldMs = holdMs };

    internal static IReadOnlyDictionary<int, DotCommand> One(int index, DotCommand command) =>
        new OrderedDictionary<int, DotCommand> { [index] = command };

    internal static IReadOnlyDictionary<int, DotCommand> Same(IEnumerable<int> indices, DotCommand command)
    {
        var dots = new OrderedDictionary<int, DotCommand>();
        foreach (var index in indices) dots[index] = command;
        return dots;
    }
}

/// <summary>
/// The palette travels across the dots. One dot is updated per step, in turn, and is sent where the wave
/// will be when its turn comes round again, so the lamps glide instead of stepping.
/// </summary>
public sealed class WavePattern : IShowPattern
{
    public ShowFrame Next(PatternContext ctx)
    {
        var c = ctx.Config;
        if (ctx.Step == 0)
        {
            var opening = new DotState(DotColor.SamplePalette(c.Palette, 0.0), (c.MinBrightness + c.MaxBrightness) / 2);
            return Patterns.Intro(opening, transitionMs: 800.0, holdMs: 900.0);
        }
        var index = (ctx.Step - 1) % ctx.Count;
        var revisitMs = ctx.Count * c.StepMs;
        var t = ctx.ElapsedMs + revisitMs;
        var place = (double)index / ctx.Count;
        var color = DotColor.SamplePalette(c.Palette, t / c.CycleMs + c.Spread * place);
        var swell = 0.5 + 0.5 * Math.Sin(2 * Math.PI * (t / c.SwellMs + place));
        var brightness = c.MinBrightness + (c.MaxBrightness - c.MinBrightness) * swell;
        return new ShowFrame
        {
            Dots = Patterns.One(index, new DotCommand(new DotState(color, brightness), revisitMs)),
            HoldMs = c.StepMs,
        };
    }
}

/// <summary>Random dots dip and recover, mostly bright with the odd deep dip, like a fire.</summary>
public sealed class FlickerPattern : IShowPattern
{
    private int? _last;
    private Rgb[] _colors = [];

    public ShowFrame Next(PatternContext ctx)
    {
        var c = ctx.Config;
        if (ctx.Step == 0 || _colors.Length != ctx.Count)
        {
            _colors = new Rgb[ctx.Count];
            Array.Fill(_colors, c.Palette[0]);
        }
        if (ctx.Step == 0)
        {
            _last = null;
            var opening = new DotState(c.Palette[0], (c.MinBrightness + c.MaxBrightness) / 2);
            return Patterns.Intro(opening, transitionMs: 600.0, holdMs: 700.0);
        }
        var random = ctx.Random;
        var index = Patterns.PickDifferent(random, ctx.Count, _last);
        _last = index;
        var dip = random.NextDouble();
        var brightness = c.MaxBrightness - (c.MaxBrightness - c.MinBrightness) * dip * dip;
        var color = random.NextDouble() < 0.4 ? DotColor.SamplePalette(c.Palette, random.NextDouble()) : _colors[index];
        _colors[index] = color;
        var transition = 120.0 + random.NextDouble() * 280.0;
        return new ShowFrame
        {
            Dots = Patterns.One(index, new DotCommand(new DotState(color, brightness), transition)),
            HoldMs = c.StepMs * (0.6 + random.NextDouble() * 0.9),
        };
    }
}

/// <summary>A dim storm sky with slow drifts, broken by strikes: a hard flash, a fade, sometimes a second flicker.</summary>
public sealed class LightningPattern : IShowPattern
{
    public const double FlashHoldMs = 110.0;
    public const double FlashMinHoldMs = 90.0;
    public const double FadeMinHoldMs = 320.0;

    private readonly Queue<ShowFrame> _pending = new();

    public ShowFrame Next(PatternContext ctx)
    {
        var c = ctx.Config;
        if (ctx.Step == 0)
        {
            _pending.Clear();
            return Patterns.Intro(new DotState(c.Base, c.BaseBrightness), transitionMs: 1_200.0, holdMs: 1_500.0);
        }
        if (_pending.Count == 0) Generate(ctx);
        return _pending.Dequeue();
    }

    private void Generate(PatternContext ctx)
    {
        var c = ctx.Config;
        var random = ctx.Random;
        var rest = new DotState(c.Base, c.BaseBrightness);

        if (random.NextDouble() < 0.55)
        {
            var index = random.Next(ctx.Count);
            var drift = new DotState(c.Base, c.BaseBrightness * (0.7 + random.NextDouble() * 0.6));
            _pending.Enqueue(new ShowFrame
            {
                Dots = Patterns.One(index, new DotCommand(drift, 1_800.0)),
                HoldMs = 1_200.0 + random.NextDouble() * 2_200.0,
            });
            return;
        }

        var everywhere = ctx.Count > 1 && random.NextDouble() < 0.2;
        var struck = 1 + random.Next(Math.Min(3, ctx.Count));
        var targets = Patterns.Shuffled(random, ctx.Count).Take(struck).ToList();
        var flashColor = c.Palette[random.Next(c.Palette.Count)];

        ShowFrame Frame(DotState state, double transitionMs, double holdMs, double minHoldMs)
        {
            var command = new DotCommand(state, transitionMs);
            return everywhere
                ? new ShowFrame { All = command, HoldMs = holdMs, MinHoldMs = minHoldMs }
                : new ShowFrame { Dots = Patterns.Same(targets, command), HoldMs = holdMs, MinHoldMs = minHoldMs };
        }

        _pending.Enqueue(Frame(new DotState(flashColor, c.MaxBrightness), 0.0, FlashHoldMs, FlashMinHoldMs));
        _pending.Enqueue(Frame(rest, 500.0 + random.NextDouble() * 500.0, 450.0, FadeMinHoldMs));
        if (random.NextDouble() < 0.4)
        {
            _pending.Enqueue(Frame(new DotState(flashColor, 0.6 * c.MaxBrightness), 0.0, 90.0, FlashMinHoldMs));
            _pending.Enqueue(Frame(rest, 700.0, 900.0 + random.NextDouble() * 1_500.0, FadeMinHoldMs));
        }
    }
}

/// <summary>One bright dot runs to the far end and back; the dot it leaves fades slowly, which draws the tail.</summary>
public sealed class ChasePattern : IShowPattern
{
    private int? _previousHead;

    public ShowFrame Next(PatternContext ctx)
    {
        var c = ctx.Config;
        var rest = new DotState(c.Base, c.BaseBrightness);
        if (ctx.Step == 0)
        {
            _previousHead = null;
            return Patterns.Intro(rest, transitionMs: 700.0, holdMs: 800.0);
        }
        var n = ctx.Step - 1;
        if (ctx.Count == 1)
        {
            var command = n % 2 == 0
                ? new DotCommand(new DotState(DotColor.SamplePalette(c.Palette, n / 6.0), c.MaxBrightness), c.StepMs * 0.4)
                : new DotCommand(rest, c.StepMs * 0.8);
            return new ShowFrame { Dots = Patterns.One(0, command), HoldMs = c.StepMs };
        }
        var period = 2 * (ctx.Count - 1);
        var p = n % period;
        var head = p < ctx.Count ? p : period - p;
        var headColor = DotColor.SamplePalette(c.Palette, n / (ctx.Count * 6.0));
        var dots = new OrderedDictionary<int, DotCommand>
        {
            [head] = new DotCommand(new DotState(headColor, c.MaxBrightness), c.StepMs * 0.35),
        };
        if (_previousHead is { } previous && previous != head)
        {
            dots[previous] = new DotCommand(rest, c.StepMs * 2.5);
        }
        _previousHead = head;
        return new ShowFrame { Dots = dots, HoldMs = c.StepMs };
    }
}

/// <summary>On every beat a different interleaved set of at most four dots jumps to the next palette colour.</summary>
public sealed class BeatPattern : IShowPattern
{
    public const double MinHoldMs = 350.0;

    public ShowFrame Next(PatternContext ctx)
    {
        var c = ctx.Config;
        if (ctx.Step == 0)
        {
            return Patterns.Intro(new DotState(c.Palette[0], c.MinBrightness), transitionMs: 300.0, holdMs: 500.0);
        }
        var n = ctx.Step - 1;
        var groupCount = Math.Max(1, (int)Math.Ceiling(ctx.Count / 4.0));
        var brightness = n % 4 == 0 ? c.MaxBrightness : c.MinBrightness + (c.MaxBrightness - c.MinBrightness) * 0.6;
        var dots = new OrderedDictionary<int, DotCommand>();
        for (var index = 0; index < ctx.Count; index++)
        {
            if (index % groupCount != n % groupCount) continue;
            var color = c.Palette[(n + index) % c.Palette.Count];
            dots[index] = new DotCommand(new DotState(color, brightness), 60.0);
        }
        return new ShowFrame { Dots = dots, HoldMs = c.StepMs, MinHoldMs = MinHoldMs };
    }
}

/// <summary>Single dots light up out of a dark room and fade back; with <see cref="ShowConfig.Burst"/>, sometimes two at once.</summary>
public sealed class SparklePattern : IShowPattern
{
    public const double IgniteMinHoldMs = 150.0;
    public const double FadeMinHoldMs = 200.0;

    private bool _lit;
    private int? _lastTarget;
    private List<int> _targets = [];

    public ShowFrame Next(PatternContext ctx)
    {
        var c = ctx.Config;
        var random = ctx.Random;
        var rest = new DotState(c.Base, c.BaseBrightness);
        if (ctx.Step == 0)
        {
            _lit = false;
            _lastTarget = null;
            _targets = [];
            return Patterns.Intro(rest, transitionMs: 900.0, holdMs: 1_000.0);
        }
        if (!_lit)
        {
            var target = Patterns.PickDifferent(random, ctx.Count, _lastTarget);
            _lastTarget = target;
            _targets = c.Burst && ctx.Count >= 4 && random.NextDouble() < 0.35
                ? [target, (target + 1) % ctx.Count]
                : [target];
            var color = c.Palette[random.Next(c.Palette.Count)];
            var brightness = c.MinBrightness + (c.MaxBrightness - c.MinBrightness) * (0.6 + 0.4 * random.NextDouble());
            _lit = true;
            return new ShowFrame
            {
                Dots = Patterns.Same(_targets, new DotCommand(new DotState(color, brightness), c.AttackMs)),
                HoldMs = c.AttackMs + 120.0,
                MinHoldMs = IgniteMinHoldMs,
            };
        }
        _lit = false;
        return new ShowFrame
        {
            Dots = Patterns.Same(_targets, new DotCommand(rest, c.DecayMs)),
            HoldMs = c.StepMs * (0.5 + random.NextDouble()),
            MinHoldMs = FadeMinHoldMs,
        };
    }
}

/// <summary>Each dot wanders to a new random blend of the palette, very slowly, in a shuffled order.</summary>
public sealed class LavaPattern : IShowPattern
{
    private List<int> _order = [];
    private int _position;

    public ShowFrame Next(PatternContext ctx)
    {
        var c = ctx.Config;
        var random = ctx.Random;
        if (ctx.Step == 0)
        {
            _order = [];
            _position = 0;
            var opening = new DotState(c.Palette[0], (c.MinBrightness + c.MaxBrightness) / 2);
            return Patterns.Intro(opening, transitionMs: 1_000.0, holdMs: 1_100.0);
        }
        if (_order.Count != ctx.Count || _position >= ctx.Count)
        {
            _order = Patterns.Shuffled(random, ctx.Count);
            _position = 0;
        }
        var index = _order[_position];
        _position += 1;
        var color = DotColor.SamplePalette(c.Palette, random.NextDouble());
        var brightness = c.MinBrightness + (c.MaxBrightness - c.MinBrightness) * random.NextDouble();
        var transition = Math.Clamp(ctx.Count * c.StepMs * (0.8 + 0.6 * random.NextDouble()), 1_500.0, 12_000.0);
        return new ShowFrame
        {
            Dots = Patterns.One(index, new DotCommand(new DotState(color, brightness), transition)),
            HoldMs = c.StepMs,
        };
    }
}

/// <summary>Every dot swells and fades together: a slow inhale, a slower exhale, then the next palette colour.</summary>
public sealed class BreathePattern : IShowPattern
{
    private int _breath;
    private bool _exhaling;

    public ShowFrame Next(PatternContext ctx)
    {
        var c = ctx.Config;
        if (ctx.Step == 0)
        {
            _breath = 0;
            _exhaling = false;
        }
        var color = c.Palette[_breath % c.Palette.Count];
        if (!_exhaling)
        {
            _exhaling = true;
            return new ShowFrame
            {
                All = new DotCommand(new DotState(color, c.MaxBrightness), c.StepMs),
                HoldMs = c.StepMs + 300.0,
            };
        }
        _exhaling = false;
        _breath += 1;
        return new ShowFrame
        {
            All = new DotCommand(new DotState(color, c.MinBrightness), c.StepMs * 1.5),
            HoldMs = c.StepMs * 1.5 + 300.0,
        };
    }
}

/// <summary>
/// Plays the steps of a show made in the editor, one after the other, and starts again after the last. Each
/// step fades the lights to its colours and holds them. A step with one colour goes to every light at once;
/// with several, the colours repeat along the lights. Only lights whose colour actually changes are sent a
/// command, so a step that moves two lights costs two commands however many lights there are. After a change
/// of the brightness setting every light is sent again, because none of them shows what it was sent any more.
/// </summary>
public sealed class TimelinePattern : IShowPattern
{
    /// <summary>A fade shorter than this reads as a jump, so the step is kept long enough not to strobe.</summary>
    public const double AbruptFadeMs = 150.0;
    public const double MinHoldMs = 350.0;

    /// <summary>The colour each dot was last sent, or null before its first command.</summary>
    private StepColor?[] _shown = [];

    public ShowFrame Next(PatternContext ctx)
    {
        var c = ctx.Config;
        if (ctx.Step == 0 || _shown.Length != ctx.Count || ctx.Refresh) _shown = new StepColor?[ctx.Count];
        var steps = c.Timeline;
        if (steps.Count == 0)
        {
            return new ShowFrame { All = new DotCommand(new DotState(c.Base, 0.5), 800.0), HoldMs = 1_000.0 };
        }
        var step = steps[ctx.Step % steps.Count];
        var minHoldMs = step.FadeMs < AbruptFadeMs ? MinHoldMs : 0.0;
        var colors = step.Colors;
        if (colors.Count == 0) return new ShowFrame { HoldMs = step.DurationMs, MinHoldMs = minHoldMs };

        if (colors.Count == 1)
        {
            var color = colors[0];
            if (_shown.All(shown => shown == color))
            {
                // Every light already shows this: nothing to send, only time to pass.
                return new ShowFrame { HoldMs = step.DurationMs, MinHoldMs = minHoldMs };
            }
            Array.Fill(_shown, color);
            return new ShowFrame
            {
                All = new DotCommand(new DotState(color.Rgb, color.Brightness), step.FadeMs),
                HoldMs = step.DurationMs,
                MinHoldMs = minHoldMs,
            };
        }

        var dots = new OrderedDictionary<int, DotCommand>();
        for (var index = 0; index < ctx.Count; index++)
        {
            var color = colors[index % colors.Count];
            if (_shown[index] == color) continue;
            _shown[index] = color;
            dots[index] = new DotCommand(new DotState(color.Rgb, color.Brightness), step.FadeMs);
        }
        return new ShowFrame { Dots = dots, HoldMs = step.DurationMs, MinHoldMs = minHoldMs };
    }
}

/// <summary>
/// The lights follow what is heard: the note sets the colour, the loudness the brightness. One dot is updated
/// per step, in turn, which is as fast as the bridge passes commands on. A dot brightens quickly and dims
/// slowly, so the room answers a sound at once and does not flicker between words.
/// </summary>
public sealed class SoundPattern : IShowPattern
{
    public const double RiseMs = 120.0;

    /// <summary>
    /// A light gets a new target at most this often, so one or two lights on their own still change less
    /// than three times a second, however fast the sound is.
    /// </summary>
    public const double RevisitMs = 350.0;
    public const double FallMs = 350.0;
    public const double QuietFadeMs = 600.0;
    public const double QuietSaturation = 0.6;

    /// <summary>A sound with no clear note, such as a clap or a hiss, shows as a pale colour.</summary>
    public const double NoiseSaturation = 0.3;

    /// <summary>The colour of the last clear note. Sounds without a note, and silence, keep it.</summary>
    private double _lastHue;

    /// <summary>The brightness each dot was last sent, which decides whether its next change is a rise or a fall.</summary>
    private double[] _shown = [];

    public ShowFrame Next(PatternContext ctx)
    {
        var c = ctx.Config;
        if (ctx.Step == 0 || _shown.Length != ctx.Count) _shown = new double[ctx.Count];
        if (ctx.Step == 0)
        {
            _lastHue = 0.0;
            return Patterns.Intro(new DotState(c.Palette[0], c.BaseBrightness), transitionMs: 600.0, holdMs: 700.0);
        }
        var index = (ctx.Step - 1) % ctx.Count;
        var heard = ctx.Sound;
        DotCommand command;
        if (heard.Level <= 0.0)
        {
            command = new DotCommand(new DotState(DotColor.Hsv(_lastHue, QuietSaturation, 1.0), c.BaseBrightness), QuietFadeMs);
        }
        else
        {
            double saturation;
            if (heard.PitchHz is { } pitch)
            {
                _lastHue = SoundReading.HueOf(pitch);
                saturation = 0.55 + 0.45 * heard.Clarity;
            }
            else
            {
                saturation = NoiseSaturation;
            }
            var brightness = c.MinBrightness + (c.MaxBrightness - c.MinBrightness) * Math.Pow(heard.Level, 0.6);
            var transition = brightness > _shown[index] ? RiseMs : FallMs;
            command = new DotCommand(new DotState(DotColor.Hsv(_lastHue, saturation, 1.0), brightness), transition);
        }
        _shown[index] = command.State.Brightness;
        return new ShowFrame { Dots = Patterns.One(index, command), HoldMs = c.StepMs, MinHoldMs = RevisitMs / ctx.Count };
    }
}
