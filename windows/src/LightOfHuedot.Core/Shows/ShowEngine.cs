namespace LightOfHuedot.Core;

/// <summary>What the screen draws for one dot: where it is heading and how long the move takes in real time.</summary>
public readonly record struct DotVisual(DotState State, int TransitionMs);

/// <summary>A frame after speed, brightness and bridge pacing have been applied: transitions are real milliseconds.</summary>
public sealed class RenderedFrame
{
    public IReadOnlyDictionary<int, DotCommand> Dots { get; init; } = ShowFrame.NoDots;
    public DotCommand? All { get; init; }
}

/// <summary>How long a frame really lasts, and by how much its transitions are stretched to match.</summary>
public readonly record struct FrameTiming(double RealHoldMs, double Stretch);

/// <summary>
/// How much a bridge has to do for all the shows that play on it: the lights of every place that is sending,
/// and how many of those places send room commands. A show paces itself by these and not only by its own
/// lights, because the bridge's budget is one for all its places (spec/rooms.md, section 2).
/// </summary>
public readonly record struct ShowLoad(int Lights, int Groups);

/// <summary>
/// Runs one show: asks the pattern for frames, paces them, and hands them to the lights and the screen.
///
/// With no <c>output</c> the engine only drives the on-screen dots, which is how previews and demo mode work.
/// <c>groupAvailable</c> says whether "every dot at once" can go out as a single room command; it decides how
/// long such a frame has to last so the bridge is never sent more than it can handle.
/// </summary>
public sealed class ShowEngine
{
    /// <summary>The bridge takes about ten light commands a second; the engine budgets one per 125 ms.</summary>
    public const double LightIntervalMs = 125.0;

    /// <summary>Room-wide commands are heavier: at most one a second.</summary>
    public const double GroupIntervalMs = 1_000.0;

    private readonly Action<RenderedFrame>? _output;
    private readonly IShowPattern _pattern;
    private readonly PatternContext _context;
    private DotVisual[] _visuals;
    private double _speed = ShowTuning.DefaultSpeed;
    private double _brightness = ShowTuning.DefaultBrightness;
    private double _uncommittedHoldMs;

    /// <summary>The brightness setting the last frame went out with; null before the first frame.</summary>
    private double? _lastLevel;

    private IScheduler? _scheduler;
    private IDisposable? _timer;
    private bool _running;
    private bool _paused;
    private bool _waitingForResume;

    public ShowEngine(
        ShowConfig config,
        int count,
        bool groupAvailable,
        Action<RenderedFrame>? output = null,
        Random? random = null)
    {
        Config = config;
        Count = Math.Max(1, count);
        GroupAvailable = groupAvailable;
        _output = output;
        _pattern = Patterns.For(config.Pattern);
        _context = new PatternContext(Count, config, random ?? Random.Shared);
        _visuals = new DotVisual[Count];
        Array.Fill(_visuals, new DotVisual(new DotState(config.Base, 0.0), 0));
    }

    public ShowConfig Config { get; }

    public int Count { get; }

    /// <summary>Whether "every dot at once" goes out as one room command.</summary>
    public bool GroupAvailable { get; }

    /// <summary>
    /// What the show's bridge has to do for every show that plays on it, this one included. Null while this
    /// show is the only one, or plays on the screen only: then it paces itself by its own lights.
    /// </summary>
    public ShowLoad? Load { get; set; }

    /// <summary>Playback speed, 0.25×–2×. Can be changed while the show runs.</summary>
    public double Speed
    {
        get => _speed;
        set => _speed = Math.Clamp(value, ShowTuning.MinSpeed, ShowTuning.MaxSpeed);
    }

    /// <summary>Overall brightness, 0.1–1. Can be changed while the show runs.</summary>
    public double Brightness
    {
        get => _brightness;
        set => _brightness = Math.Clamp(value, ShowTuning.MinBrightness, ShowTuning.MaxBrightness);
    }

    /// <summary>
    /// Where the Live Sound show hears from: the microphone while the show really plays. With none, as in
    /// previews, the show follows a made-up sound instead, so a preview never opens the microphone.
    /// </summary>
    public Func<SoundReading>? SoundSource { get; set; }

    /// <summary>One entry per dot, replaced on every frame.</summary>
    public IReadOnlyList<DotVisual> Dots => _visuals;

    /// <summary>
    /// The number of the frame most recently applied, counting from 0. For a show made in the editor this,
    /// modulo its number of steps, is the step now showing.
    /// </summary>
    public int Frame { get; private set; }

    /// <summary>Raised after every frame, once <see cref="Dots"/> and <see cref="Frame"/> have their new values.</summary>
    public event Action? FrameApplied;

    public bool IsRunning => _running;

    /// <summary>True once the first frame has been applied.</summary>
    public bool HasBegun => _lastLevel is not null;

    /// <summary>True between <see cref="Pause"/> and <see cref="Resume"/>.</summary>
    public bool IsPaused => _paused;

    /// <summary>Plays until <see cref="Stop"/>, on <paramref name="scheduler"/>'s clock and thread.</summary>
    public void Start(IScheduler scheduler)
    {
        if (_running) return;
        _scheduler = scheduler;
        _running = true;
        Tick();
    }

    public void Stop()
    {
        _running = false;
        _waitingForResume = false;
        _timer?.Dispose();
        _timer = null;
    }

    /// <summary>Stops sending new frames until <see cref="Resume"/>; the lights keep whatever they last received.</summary>
    public void Pause() => _paused = true;

    public void Resume()
    {
        _paused = false;
        if (_running && _waitingForResume)
        {
            _waitingForResume = false;
            Tick();
        }
    }

    private void Tick()
    {
        if (!_running || _scheduler is null) return;
        if (_paused)
        {
            _waitingForResume = true;
            return;
        }
        var holdMs = Advance();
        _timer = _scheduler.After(Math.Max(1L, Numbers.RoundToLong(holdMs)), () =>
        {
            if (!_running) return;
            Commit();
            Tick();
        });
    }

    /// <summary>Produces the next frame and applies it; returns how long to wait, in real milliseconds.</summary>
    public double Advance()
    {
        var level = Math.Clamp(_brightness, 0.0, 1.0);
        var before = _lastLevel;
        _context.Refresh = before is { } last && last != level;
        _lastLevel = level;
        _context.Sound = SoundSource?.Invoke() ?? SoundReading.Demo(_context.ElapsedMs);
        var frame = _pattern.Next(_context);
        // A show that follows sound has no pace of its own: it answers as fast as the lights allow.
        var pace = Timing(frame, Count, GroupAvailable, Config.Listens ? 1.0 : _speed, Load);

        DotCommand Render(DotCommand command) => new(
            new DotState(command.State.Color, Math.Clamp(command.State.Brightness * level, 0.0, 1.0)),
            command.TransitionMs * pace.Stretch);

        var dots = new OrderedDictionary<int, DotCommand>();
        foreach (var (index, command) in frame.Dots)
        {
            if (index >= 0 && index < Count) dots[index] = Render(command);
        }
        var rendered = new RenderedFrame
        {
            Dots = dots,
            All = frame.All is { } all ? Render(all) : null,
        };
        _output?.Invoke(rendered);
        Publish(rendered);
        Frame = _context.Step;
        _uncommittedHoldMs = frame.HoldMs;
        FrameApplied?.Invoke();
        return pace.RealHoldMs;
    }

    /// <summary>Moves show time forward by the frame that has just been held.</summary>
    public void Commit()
    {
        _context.Step += 1;
        _context.ElapsedMs += _uncommittedHoldMs;
        _uncommittedHoldMs = 0.0;
    }

    private void Publish(RenderedFrame frame)
    {
        var next = (DotVisual[])_visuals.Clone();
        if (frame.All is { } all)
        {
            Array.Fill(next, ToVisual(all));
        }
        foreach (var (index, command) in frame.Dots)
        {
            if (index >= 0 && index < next.Length) next[index] = ToVisual(command);
        }
        _visuals = next;
    }

    private static DotVisual ToVisual(DotCommand command) =>
        new(command.State, Math.Max(0, Numbers.RoundToInt(command.TransitionMs)));

    /// <summary>
    /// A frame lasts at least as long as its commands take to send, never less than its own lower bound,
    /// and otherwise its hold divided by the speed. Transitions are stretched by the same factor. With
    /// <paramref name="load"/> the bridge is shared: each light is reached as often as all the driven lights
    /// allow, and a room command as often as all the places that send one.
    /// </summary>
    public static FrameTiming Timing(ShowFrame frame, int count, bool groupAvailable, double speed, ShowLoad? load = null)
    {
        var holdMs = Math.Max(frame.HoldMs, 1.0);
        var lightMs = LightIntervalMs * Math.Max(load?.Lights ?? count, count) / Math.Max(count, 1);
        double floorMs;
        if (frame.All is not null)
        {
            floorMs = groupAvailable && count > 1 ? GroupIntervalMs * Math.Max(load?.Groups ?? 1, 1) : count * lightMs;
        }
        else
        {
            floorMs = frame.Dots.Count * lightMs;
        }
        var realHoldMs = Math.Max(Math.Max(holdMs / speed, frame.MinHoldMs), floorMs);
        return new FrameTiming(realHoldMs, realHoldMs / holdMs);
    }
}
