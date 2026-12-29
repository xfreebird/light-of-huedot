using System.Diagnostics;
using LightOfHuedot.Core;
using Microsoft.UI.Dispatching;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Shapes;
using Windows.Foundation;

namespace LightOfHuedot.App.Ui;

/// <summary>
/// A glowing dot. Its level is how much light it gives, 0..1: the core brightens from a dark stub to the
/// colour and a soft halo grows around it. The same drawing as in the other apps.
/// </summary>
internal sealed class Dot : Grid
{
    private readonly RadialGradientBrush _halo;
    private readonly SolidColorBrush _core = new();
    private Windows.UI.Color _glow;

    public Dot(double diameter)
    {
        Width = diameter;
        Height = diameter;
        IsHitTestVisible = false;
        _halo = new RadialGradientBrush
        {
            Center = new Point(0.5, 0.5),
            GradientOrigin = new Point(0.5, 0.5),
            RadiusX = 0.5,
            RadiusY = 0.5,
        };
        _halo.GradientStops.Add(new GradientStop { Offset = 0.0, Color = Microsoft.UI.Colors.Transparent });
        _halo.GradientStops.Add(new GradientStop { Offset = 1.0, Color = Microsoft.UI.Colors.Transparent });
        Children.Add(new Ellipse { Fill = _halo });
        Children.Add(new Ellipse
        {
            Width = diameter / 2,
            Height = diameter / 2,
            Fill = _core,
            HorizontalAlignment = HorizontalAlignment.Center,
            VerticalAlignment = VerticalAlignment.Center,
        });
        Show(Rgb.White, 0.0);
    }

    public void Show(Rgb color, double level)
    {
        var light = Math.Clamp(level, 0.0, 1.0);
        // The brush redraws when a stop is replaced, not when a stop's colour is changed in place.
        var glow = Look.Color(color, 0.6 * light);
        if (glow != _glow)
        {
            _glow = glow;
            _halo.GradientStops[0] = new GradientStop { Offset = 0.0, Color = glow };
        }
        _core.Color = Look.Color(Rgb.Lerp(ThemePalette.DotOff, color, 0.15 + 0.85 * light));
    }
}

/// <summary>
/// One dot per light, in order, wrapped into centred rows on the dark stage. Dots shrink as their number
/// grows so a whole house still fits. Each dot glides to a new colour and brightness over the command's own
/// duration, as the lamp does; the stage redraws only while a dot is on its way.
/// </summary>
internal sealed class DotStage : Grid
{
    /// <summary>Transitions longer than this are drawn as this long; lamps can take minutes, a screen should not.</summary>
    private const double MaxAnimationMs = 20_000;

    private sealed class Glide
    {
        public required Dot Dot;
        public Rgb FromColor;
        public double FromLevel;
        public Rgb ToColor;
        public double ToLevel;
        public double StartMs;
        public double DurationMs;
        public bool Moving;
        public Rgb Color;
        public double Level;
    }

    private readonly StackPanel _rows = new() { HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center };
    private readonly List<Glide> _dots = [];
    private readonly Stopwatch _clock = Stopwatch.StartNew();
    private readonly DispatcherQueueTimer _timer;
    private ShowEngine? _engine;
    private double _scale = 1.0;
    private double _laidOutWidth = -1;
    private int _laidOutCount = -1;
    private double _laidOutScale;

    /// <summary>True from the moment the stage is taken off the screen until it is put there again.</summary>
    private bool _away;

    public DotStage(double padding = 20, double radius = 28)
    {
        Background = Look.Brush(Look.Palette.Stage);
        CornerRadius = new CornerRadius(radius);
        Padding = new Thickness(padding);
        MinHeight = 120;
        Children.Add(_rows);
        _timer = DispatcherQueue.GetForCurrentThread().CreateTimer();
        _timer.Interval = TimeSpan.FromMilliseconds(33);
        _timer.Tick += (_, _) => Step();
        SizeChanged += (_, _) => LayOut();
        Loaded += (_, _) => Return();
        Unloaded += (_, _) => Rest();
    }

    /// <summary>How much larger than usual the dots are drawn, where there is room to spare.</summary>
    public double DotScale
    {
        get => _scale;
        set
        {
            if (Math.Abs(_scale - value) < 1e-6) return;
            _scale = value;
            LayOut();
        }
    }

    /// <summary>What Narrator says the stage shows.</summary>
    public string Description
    {
        set => AutomationProperties.SetName(this, value);
    }

    /// <summary>Shows the dots of <paramref name="engine"/> from now on, frame by frame; null stops following.</summary>
    public void Follow(ShowEngine? engine)
    {
        if (ReferenceEquals(_engine, engine)) return;
        if (_engine is not null) _engine.FrameApplied -= OnFrame;
        _engine = engine;
        if (engine is null) return;
        if (!_away) engine.FrameApplied += OnFrame;
        Set(engine.Dots, glide: false);
    }

    /// <summary>Off the screen the stage draws nothing and hears no frames, but it remembers which show it follows.</summary>
    private void Rest()
    {
        // A dialog moves its content while it opens, and Unloaded for the old place arrives after Loaded for the
        // new one. The stage is on the screen then, and no other Loaded follows.
        if (_away || IsLoaded) return;
        _away = true;
        _timer.Stop();
        if (_engine is { } engine) engine.FrameApplied -= OnFrame;
    }

    /// <summary>On the screen again, the stage goes on from the show's present frame.</summary>
    private void Return()
    {
        if (!_away) return;
        _away = false;
        if (_engine is { } engine)
        {
            engine.FrameApplied += OnFrame;
            Set(engine.Dots, glide: true);
        }
        if (_dots.Any(dot => dot.Moving)) _timer.Start();
    }

    private void OnFrame()
    {
        if (_engine is { } engine) Set(engine.Dots, glide: true);
    }

    /// <summary>The dots of one step of a show, as they look once they have reached its colours.</summary>
    public static DotVisual[] Still(TimelineStep step, int count)
    {
        var still = new DotVisual[count];
        for (var index = 0; index < count; index++)
        {
            var shown = step.Colors[index % step.Colors.Count];
            still[index] = new DotVisual(new DotState(shown.Rgb, shown.Brightness), 300);
        }
        return still;
    }

    /// <summary>Shows <paramref name="dots"/>; with <paramref name="glide"/> each dot travels there over its own time.</summary>
    public void Set(IReadOnlyList<DotVisual> dots, bool glide)
    {
        if (dots.Count != _dots.Count)
        {
            _dots.Clear();
            for (var index = 0; index < dots.Count; index++) _dots.Add(new Glide { Dot = new Dot(1) });
            _laidOutCount = -1;
            LayOut();
            glide = false;
        }
        var now = _clock.Elapsed.TotalMilliseconds;
        var moving = false;
        for (var index = 0; index < dots.Count; index++)
        {
            var target = dots[index];
            var dot = _dots[index];
            var level = Math.Clamp(target.State.Brightness, 0.0, 1.0);
            if (dot.ToColor == target.State.Color && Math.Abs(dot.ToLevel - level) < 1e-6 && (dot.Moving || !glide))
            {
                moving |= dot.Moving;
                if (!glide && !dot.Moving) Place(dot, target.State.Color, level);
                continue;
            }
            dot.FromColor = dot.Color;
            dot.FromLevel = dot.Level;
            dot.ToColor = target.State.Color;
            dot.ToLevel = level;
            dot.StartMs = now;
            dot.DurationMs = glide ? Math.Clamp(target.TransitionMs, 0, MaxAnimationMs) : 0;
            dot.Moving = dot.DurationMs > 0;
            if (!dot.Moving) Place(dot, dot.ToColor, dot.ToLevel);
            moving |= dot.Moving;
        }
        if (moving && !_away && !_timer.IsRunning) _timer.Start();
    }

    private void Step()
    {
        var now = _clock.Elapsed.TotalMilliseconds;
        var moving = false;
        foreach (var dot in _dots)
        {
            if (!dot.Moving) continue;
            var part = Math.Clamp((now - dot.StartMs) / dot.DurationMs, 0.0, 1.0);
            Place(dot, Rgb.Lerp(dot.FromColor, dot.ToColor, part), dot.FromLevel + (dot.ToLevel - dot.FromLevel) * part);
            dot.Moving = part < 1.0;
            moving |= dot.Moving;
        }
        if (!moving) _timer.Stop();
    }

    private static void Place(Glide dot, Rgb color, double level)
    {
        dot.Color = color;
        dot.Level = level;
        dot.Dot.Show(color, level);
    }

    private void LayOut()
    {
        var count = _dots.Count;
        var width = ActualWidth - Padding.Left - Padding.Right;
        if (count == 0)
        {
            _rows.Children.Clear();
            _laidOutCount = 0;
            return;
        }
        if (width <= 0) width = 320;
        if (count == _laidOutCount && Math.Abs(width - _laidOutWidth) < 0.5 && Math.Abs(_scale - _laidOutScale) < 1e-6) return;
        _laidOutCount = count;
        _laidOutWidth = width;
        _laidOutScale = _scale;

        var diameter = (count <= 6 ? 76.0 : count <= 12 ? 60.0 : count <= 24 ? 44.0 : 32.0) * _scale;
        var gap = diameter / 6;
        var fit = Math.Max(1, (int)((width + gap) / (diameter + gap)));
        var rows = Math.Max(1, (int)Math.Ceiling(count / (double)fit));
        var perRow = Math.Max(1, (int)Math.Ceiling(count / (double)rows));

        _rows.Children.Clear();
        _rows.Spacing = gap;
        StackPanel? row = null;
        for (var index = 0; index < count; index++)
        {
            if (index % perRow == 0)
            {
                row = new StackPanel { Orientation = Orientation.Horizontal, Spacing = gap, HorizontalAlignment = HorizontalAlignment.Center };
                _rows.Children.Add(row);
            }
            var old = _dots[index];
            var dot = new Dot(diameter);
            dot.Show(old.Color, old.Level);
            old.Dot = dot;
            row!.Children.Add(dot);
        }
    }
}

/// <summary>The tint as a dot that breathes slowly; shown while the app waits for something.</summary>
internal sealed class PulsingDot : Grid
{
    private readonly Dot _dot;
    private readonly DispatcherQueueTimer _timer;
    private readonly Stopwatch _clock = Stopwatch.StartNew();
    private bool _active = true;

    public PulsingDot(double diameter)
    {
        _dot = new Dot(diameter);
        Children.Add(_dot);
        _timer = DispatcherQueue.GetForCurrentThread().CreateTimer();
        _timer.Interval = TimeSpan.FromMilliseconds(50);
        _timer.Tick += (_, _) => Draw();
        Loaded += (_, _) => Apply();
        Unloaded += (_, _) => _timer.Stop();
        Draw();
    }

    public bool Active
    {
        get => _active;
        set
        {
            if (_active == value) return;
            _active = value;
            Apply();
        }
    }

    private void Apply()
    {
        if (_active && Animations.Enabled) _timer.Start();
        else _timer.Stop();
        Draw();
    }

    private void Draw()
    {
        // Up and down between 0.3 and 1 in 1.1 seconds each way.
        var round = _clock.Elapsed.TotalMilliseconds / 1_100.0 % 2.0;
        var part = round <= 1.0 ? round : 2.0 - round;
        _dot.Show(Look.Palette.Accent, _active && Animations.Enabled ? 0.3 + 0.7 * part : 0.35);
    }
}

/// <summary>Whether Windows is set to show animations at all (Settings, Accessibility, Visual effects).</summary>
internal static class Animations
{
    private static readonly Lazy<Windows.UI.ViewManagement.UISettings> Settings = new(() => new Windows.UI.ViewManagement.UISettings());

    public static bool Enabled
    {
        get
        {
            try
            {
                return Settings.Value.AnimationsEnabled;
            }
            catch (Exception)
            {
                return true;
            }
        }
    }
}
