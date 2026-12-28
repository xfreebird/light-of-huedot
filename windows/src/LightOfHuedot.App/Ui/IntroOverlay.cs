using System.Diagnostics;
using LightOfHuedot.Core;
using Microsoft.UI.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Windows.Foundation;
using Color = Windows.UI.Color;
using Ellipse = Microsoft.UI.Xaml.Shapes.Ellipse;
using XamlPath = Microsoft.UI.Xaml.Shapes.Path;

namespace LightOfHuedot.App.Ui;

/// <summary>
/// The icon's scene coming together, with the app's name under it, over everything else in the window
/// (spec/intro.md). It plays once, then fades and says that it is over. A click or a key ends it early.
///
/// The scene is drawn with what XAML has: ellipses with radial gradients, two outlines for the ring, and a
/// transform for everything that moves. Light that should add to what is under it is laid over it instead;
/// on the dark field the two look much the same.
/// </summary>
internal sealed class IntroOverlay
{
    /// <summary>The field the intro plays on, whatever the app's appearance.</summary>
    public static readonly Color Field = Color.FromArgb(255, 8, 9, 18);

    /// <summary>The glow breathes up to this much past its full strength; the halo is built that strong.</summary>
    private const double GlowHeadroom = 1.06;

    /// <summary>The light around a small sphere is this much fainter while it is behind the big one.</summary>
    private const double FarGlow = 0.68;

    private const int FarOrbs = 10;
    private const int SphereLayer = 20;
    private const int NearRing = 30;
    private const int NearOrbs = 40;
    private const int NameLayer = 50;

    private readonly ContentControl _view;
    private readonly Canvas _canvas = new();
    private readonly IntroMotion _motion;
    private readonly double? _heldAt;
    private readonly Action _finished;
    private readonly Stopwatch _clock = new();
    // The most of the intro one frame may use up, in seconds, and where the intro is on its own time.
    private const double LongestStep = 0.1;
    private double _at;
    private double _last;
    private readonly List<OrbView> _orbs = [];
    private bool _watching;
    private bool _skipped;
    private bool _over;
    private double? _leavingSince;

    private Point _middle;
    private double _side;
    private double _unit;
    private Ellipse? _halo;
    private XamlPath? _ringFar;
    private XamlPath? _ringNear;
    private Canvas? _sphere;
    private ScaleTransform? _sphereScale;
    private TextBlock? _name;
    private double _nameTop;

    private sealed class OrbView(IntroMotion.Orb orb, Canvas root, Ellipse glow, CompositeTransform place)
    {
        public IntroMotion.Orb Orb { get; } = orb;
        public Canvas Root { get; } = root;
        public Ellipse Glow { get; } = glow;
        public CompositeTransform Place { get; } = place;
        public int Layer { get; set; } = -1;
    }

    /// <param name="heldAt">For looking at one moment: the intro stays at that many seconds and never ends.</param>
    /// <param name="calm">True when animations are switched off in Windows: the scene fades in at rest.</param>
    /// <param name="finished">Called once, when the intro has faded away.</param>
    public IntroOverlay(double? heldAt, bool calm, Action finished)
    {
        _heldAt = heldAt;
        _finished = finished;
        _motion = new IntroMotion(calm);

        var field = new Grid { Background = new SolidColorBrush(Field) };
        field.Children.Add(_canvas);
        _view = new ContentControl
        {
            Content = field,
            IsTabStop = true,
            UseSystemFocusVisuals = false,
            HorizontalAlignment = HorizontalAlignment.Stretch,
            VerticalAlignment = VerticalAlignment.Stretch,
            HorizontalContentAlignment = HorizontalAlignment.Stretch,
            VerticalContentAlignment = VerticalAlignment.Stretch,
        };
        AutomationProperties.SetName(_view, L10n.AppName);

        field.SizeChanged += (_, change) => Build(change.NewSize);
        // A click ends the intro and does not reach the screen under it.
        field.PointerPressed += (_, pressed) =>
        {
            Skip();
            pressed.Handled = true;
        };
        field.Tapped += (_, tapped) => tapped.Handled = true;
        _view.Loaded += (_, _) =>
        {
            // The keys go to the intro for as long as it is up; the window listens for them.
            _view.Focus(FocusState.Programmatic);
            Watch();
        };
        _view.Unloaded += (_, _) => Unwatch();
    }

    public FrameworkElement View => _view;

    /// <summary>True when the intro is held at one moment and stays.</summary>
    public bool Held => _heldAt is not null;

    /// <summary>Ends the intro now: the fade-out starts. A click, a key, or a show link that came in.</summary>
    public void Skip()
    {
        if (!Held) _skipped = true;
    }

    private void Watch()
    {
        if (_watching || _over || Held) return;
        _watching = true;
        CompositionTarget.Rendering += OnFrame;
    }

    private void Unwatch()
    {
        if (!_watching) return;
        _watching = false;
        CompositionTarget.Rendering -= OnFrame;
    }

    private void OnFrame(object? sender, object frame)
    {
        if (_over) return;
        // The intro begins with the first picture the window shows, not with the app's start. A frame that
        // took long (a cold start, a busy computer) counts as one slow frame: the scene is then seen forming
        // a little slower, instead of being found finished.
        if (!_clock.IsRunning) _clock.Start();
        var now = _clock.Elapsed.TotalSeconds;
        _at += Math.Min(now - _last, LongestStep);
        _last = now;
        var t = _at;
        if (_leavingSince is not { } since)
        {
            // The first screen is ready from the start: it was built before the window came up.
            if (t >= _motion.Length || _skipped) _leavingSince = t;
        }
        else if (t - since >= _motion.Leave)
        {
            _over = true;
            Unwatch();
            _finished();
            return;
        }
        Draw(t);
        _view.Opacity = _leavingSince is { } left ? 1 - IntroMotion.Smooth((t - left) / _motion.Leave) : 1;
    }

    // region The scene

    private static Color Rgba(int r, int g, int b, double alpha = 1.0) =>
        Color.FromArgb((byte)Math.Round(Math.Clamp(alpha, 0, 1) * 255), (byte)r, (byte)g, (byte)b);

    private static RadialGradientBrush Radial(params (double At, Color Colour)[] stops)
    {
        var brush = new RadialGradientBrush();
        foreach (var (at, colour) in stops) brush.GradientStops.Add(new GradientStop { Offset = at, Color = colour });
        return brush;
    }

    private static Ellipse Disc(double x, double y, double radiusX, double radiusY, Brush fill)
    {
        var disc = new Ellipse { Width = radiusX * 2, Height = radiusY * 2, Fill = fill, IsHitTestVisible = false };
        Canvas.SetLeft(disc, x - radiusX);
        Canvas.SetTop(disc, y - radiusY);
        return disc;
    }

    private void Add(UIElement element, int layer)
    {
        Canvas.SetZIndex(element, layer);
        _canvas.Children.Add(element);
    }

    /// <summary>Lays the scene out for a window of this size. What moves is then only moved, never rebuilt.</summary>
    private void Build(Size size)
    {
        var (width, height) = (size.Width, size.Height);
        if (width <= 0 || height <= 0) return;
        _canvas.Children.Clear();
        _orbs.Clear();
        _canvas.Clip = new RectangleGeometry { Rect = new Rect(0, 0, width, height) };

        _side = Math.Clamp(Math.Min(width, height) * 0.80, 200, 440);
        _middle = new Point(width / 2, height / 2 - _side * 0.06);
        _unit = _side * IntroMotion.StageScale;

        // The field: near black, with a little indigo in the middle.
        var reach = Math.Max(width, height) * 0.78;
        Add(Disc(_middle.X, _middle.Y, reach, reach, Radial((0, Rgba(34, 36, 84)), (0.5, Rgba(17, 19, 42)), (1, Field))), 0);

        // The big sphere's light.
        _halo = Disc(_middle.X, _middle.Y, _unit * 0.47, _unit * 0.47, Radial(
            (0, Rgba(255, 168, 60, 0.66 * GlowHeadroom)), (0.46, Rgba(255, 150, 48, 0.42 * GlowHeadroom)),
            (0.72, Rgba(255, 128, 40, 0.10 * GlowHeadroom)), (1, Rgba(255, 120, 30, 0))));
        Add(_halo, 1);

        _ringFar = Ring(near: false);
        Add(_ringFar, 2);

        _sphere = new Canvas { IsHitTestVisible = false };
        _sphereScale = new ScaleTransform();
        _sphere.RenderTransform = _sphereScale;
        Canvas.SetLeft(_sphere, _middle.X);
        Canvas.SetTop(_sphere, _middle.Y);
        Ball(_sphere, _unit * IntroMotion.SphereRadius, shine: 1.0, edge: Rgba(255, 214, 170, 0.34),
            (0, Rgba(255, 253, 240)), (0.16, Rgba(255, 240, 178)), (0.46, Rgba(255, 200, 84)),
            (0.76, Rgba(250, 148, 40)), (0.93, Rgba(214, 100, 24)), (1, Rgba(160, 66, 18)));
        Add(_sphere, SphereLayer);

        _ringNear = Ring(near: true);
        Add(_ringNear, NearRing);

        foreach (var orb in IntroMotion.Orbs)
        {
            var radius = orb.Radius * _unit;
            var colour = orb.Colour;
            var (r, g, b) = ((int)Math.Round(colour.R * 255), (int)Math.Round(colour.G * 255), (int)Math.Round(colour.B * 255));
            var root = new Canvas { IsHitTestVisible = false };
            var place = new CompositeTransform();
            root.RenderTransform = place;
            var glow = Disc(0, 0, radius * 3.6, radius * 3.6, Radial((0, Rgba(r, g, b, 0.50)), (0.4, Rgba(r, g, b, 0.18)), (1, Rgba(r, g, b, 0))));
            root.Children.Add(glow);
            Ball(root, radius, shine: 0.85, edge: Rgba(210, 214, 255, 0.35),
                (0, Look.Color(Rgb.Lerp(colour, new Rgb(1, 1, 1), 0.72))), (0.34, Look.Color(colour)),
                (1, Look.Color(Rgb.Lerp(colour, new Rgb(0, 0, 0), 0.58))));
            _orbs.Add(new OrbView(orb, root, glow, place));
            _canvas.Children.Add(root);
        }

        _name = new TextBlock
        {
            Text = L10n.AppName,
            FontSize = Math.Max(_side * 0.105, 20),
            FontWeight = FontWeights.SemiBold,
            Foreground = new SolidColorBrush(Rgba(255, 255, 255, 0.94)),
            Width = width,
            TextAlignment = TextAlignment.Center,
            IsHitTestVisible = false,
        };
        _name.Measure(new Size(width, double.PositiveInfinity));
        _nameTop = _middle.Y + _side * 0.60 - _name.DesiredSize.Height / 2;
        Add(_name, NameLayer);

        Draw(_heldAt ?? _at);
    }

    /// <summary>
    /// A lit ball around the canvas's own middle: bright where the light falls (upper left), darker towards
    /// the far edge, a thin lighter edge on the side away from the light, and a soft shine.
    /// </summary>
    private static void Ball(Canvas into, double radius, double shine, Color edge, params (double At, Color Colour)[] stops)
    {
        // The shading runs from the lit point to the ball's outline.
        var lit = Radial(stops);
        lit.GradientOrigin = new Point(0.5 - 0.34 / 2, 0.5 - 0.38 / 2);
        into.Children.Add(Disc(0, 0, radius, radius, lit));

        var clear = Color.FromArgb(0, edge.R, edge.G, edge.B);
        var rim = Radial((0, clear), (0.86, clear), (1, edge));
        rim.Center = new Point(0.5 - 0.20 / 2, 0.5 - 0.22 / 2);
        rim.GradientOrigin = rim.Center;
        rim.RadiusX = 1.26 / 2;
        rim.RadiusY = 1.26 / 2;
        into.Children.Add(Disc(0, 0, radius, radius, rim));

        var gleam = Disc(-radius * 0.36, -radius * 0.44, radius * 0.42, radius * 0.42 * 0.62, Radial(
            (0, Rgba(255, 255, 255, shine)), (0.45, Rgba(255, 255, 255, shine * 0.35)), (1, Rgba(255, 255, 255, 0))));
        gleam.RenderTransformOrigin = new Point(0.5, 0.5);
        gleam.RenderTransform = new RotateTransform { Angle = -40 };
        into.Children.Add(gleam);
    }

    /// <summary>One half of the ring: one outline, thicker and brighter where it is nearer.</summary>
    private XamlPath Ring(bool near)
    {
        var across = IntroMotion.RingAcross * _unit;
        var along = IntroMotion.RingAlong * _unit;
        const int steps = 96;
        var outer = new List<Point>(steps + 1);
        var inner = new List<Point>(steps + 1);
        for (var step = 0; step <= steps; step++)
        {
            // In the ring's own frame, y upwards: the near half is the lower one.
            var angle = (near ? Math.PI : 0.0) + Math.PI * step / steps;
            var (x, y) = (across * Math.Cos(angle), along * Math.Sin(angle));
            var (nx, ny) = (along * Math.Cos(angle), across * Math.Sin(angle));
            var length = Math.Max(Math.Sqrt(nx * nx + ny * ny), 0.0001);
            var half = _unit * (0.0040 + 0.0062 * (1 - Math.Sin(angle)) / 2) / 2;
            outer.Add(new Point(x + nx / length * half, y + ny / length * half));
            inner.Add(new Point(x - nx / length * half, y - ny / length * half));
        }
        var line = new PolyLineSegment();
        foreach (var point in outer.Skip(1)) line.Points.Add(point);
        for (var index = inner.Count - 1; index >= 0; index--) line.Points.Add(inner[index]);
        var figure = new PathFigure { StartPoint = outer[0], IsClosed = true, IsFilled = true };
        figure.Segments.Add(line);
        var outline = new PathGeometry();
        outline.Figures.Add(figure);

        // From the farthest point of the ring (faint) to the nearest (bright); each half has its part of that.
        // Before the turn below the far half lies under y = 0 of its own box, the near half above it.
        var (far, middle, nearest) = (Rgba(200, 206, 255, 0.16), Rgba(203, 209, 255, 0.45), Rgba(206, 212, 255, 0.74));
        var fill = new LinearGradientBrush { StartPoint = new Point(0.5, 0), EndPoint = new Point(0.5, 1) };
        fill.GradientStops.Add(new GradientStop { Offset = 0, Color = near ? nearest : middle });
        fill.GradientStops.Add(new GradientStop { Offset = 1, Color = near ? middle : far });

        // The outline is in the ring's frame: turned upright (y upwards), rolled, and moved to the stage's middle.
        var turn = new TransformGroup();
        turn.Children.Add(new ScaleTransform { ScaleY = -1 });
        turn.Children.Add(new RotateTransform { Angle = -IntroMotion.RingRollDegrees });
        turn.Children.Add(new TranslateTransform { X = _middle.X, Y = _middle.Y });
        return new XamlPath { Data = outline, Fill = fill, RenderTransform = turn, IsHitTestVisible = false };
    }

    /// <summary>Puts everything where it is at <paramref name="t"/> seconds.</summary>
    private void Draw(double t)
    {
        if (_halo is null || _ringFar is null || _ringNear is null || _sphere is null || _sphereScale is null || _name is null) return;

        _halo.Opacity = Math.Clamp(_motion.Glow(t) / GlowHeadroom, 0, 1);
        var ring = _motion.RingOpacity(t);
        _ringFar.Opacity = ring;
        _ringNear.Opacity = ring;
        var scale = _motion.SphereScale(t);
        _sphereScale.ScaleX = scale;
        _sphereScale.ScaleY = scale;
        _sphere.Opacity = _motion.SphereOpacity(t);

        // The farthest first: what is far lies under the big sphere, what is near over it, the nearest on top.
        var placed = _motion.PlacedAt(t);
        for (var rank = 0; rank < placed.Count; rank++)
        {
            var item = placed[rank];
            var view = _orbs.First(orb => ReferenceEquals(orb.Orb, item.Orb));
            var far = item.Near < 0;
            view.Place.TranslateX = _middle.X + item.X * _unit;
            view.Place.TranslateY = _middle.Y - item.Y * _unit;
            view.Place.ScaleX = item.Radius / item.Orb.Radius;
            view.Place.ScaleY = view.Place.ScaleX;
            view.Root.Opacity = item.Opacity;
            view.Glow.Opacity = far ? FarGlow : 1;
            var layer = (far ? FarOrbs : NearOrbs) + rank;
            if (view.Layer != layer)
            {
                view.Layer = layer;
                Canvas.SetZIndex(view.Root, layer);
            }
        }

        _name.Opacity = _motion.NameOpacity(t);
        Canvas.SetTop(_name, _nameTop + _side * _motion.NameRise(t));
    }

    // endregion
}
