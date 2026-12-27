using System.Diagnostics;
using LightOfHuedot.Core;
using Microsoft.UI.Dispatching;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Windows.Foundation;
using Path = Microsoft.UI.Xaml.Shapes.Path;

namespace LightOfHuedot.App.Ui;

/// <summary>
/// The picture that stands for a show: a small scene drawn in the show's own colours, gently moving. Always
/// 3:2, always on its own dark backdrop. The drawings are the ones every app has, from tools/illustrations.py.
/// It is decoration, so it says nothing to Narrator; the card around it carries the show's name.
///
/// What keeps the movement cheap: every outline is built once; a new frame only moves, turns, scales and
/// fades the outlines that move; all pictures on screen step at the same moments, 20 times a second, or 30
/// while one of them moves quickly; and a picture that is scrolled out of view, or whose window is minimised,
/// does not step at all.
/// </summary>
internal sealed class ShowPicture : Grid
{
    private readonly record struct Moving(Path Shape, CompositeTransform Transform, Motion Motion);

    private readonly List<Moving> _moving = [];
    private readonly Canvas _canvas = new() { Width = IllustrationData.Width, Height = IllustrationData.Height };
    private bool _inView = true;

    public ShowPicture(ShowConfig show, bool animated = true, double radius = 14)
    {
        IReadOnlyList<Rgb> palette = show.Palette.Count > 0 ? show.Palette : [Rgb.White];
        var backdrop = new LinearGradientBrush { StartPoint = new Point(0.5, 0), EndPoint = new Point(0.5, 1) };
        backdrop.GradientStops.Add(new GradientStop { Offset = 0, Color = Look.Color(IllustrationData.BackdropTop(palette)) });
        backdrop.GradientStops.Add(new GradientStop { Offset = 1, Color = Look.Color(IllustrationData.BackdropBottom(palette)) });
        Background = backdrop;
        CornerRadius = new CornerRadius(radius);
        IsHitTestVisible = false;
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetAccessibilityView(this, Microsoft.UI.Xaml.Automation.Peers.AccessibilityView.Raw);

        foreach (var shape in IllustrationData.ShapesFor(show.Id))
        {
            var path = new Path { Data = Outline(shape.Commands) };
            if (shape.Fill is { } fill) path.Fill = Look.Brush(fill.Resolve(palette), fill.Alpha);
            if (shape.Stroke is { } stroke && shape.StrokeWidth > 0)
            {
                path.Stroke = Look.Brush(stroke.Resolve(palette), stroke.Alpha);
                path.StrokeThickness = shape.StrokeWidth;
                path.StrokeStartLineCap = PenLineCap.Round;
                path.StrokeEndLineCap = PenLineCap.Round;
                path.StrokeLineJoin = PenLineJoin.Round;
            }
            if (shape.Motion is { } motion)
            {
                var transform = new CompositeTransform { CenterX = motion.Px, CenterY = motion.Py };
                path.RenderTransform = transform;
                _moving.Add(new Moving(path, transform, motion));
            }
            _canvas.Children.Add(path);
        }
        Children.Add(new Viewbox { Child = _canvas, Stretch = Stretch.Uniform });
        Step(0.0);

        // Outlines that move may reach past the picture's edge; they are cut off there.
        SizeChanged += (_, size) => Clip = new RectangleGeometry { Rect = new Rect(0, 0, size.NewSize.Width, size.NewSize.Height) };
        if (animated && _moving.Count > 0)
        {
            Loaded += (_, _) => PictureClock.Join(this);
            Unloaded += (_, _) => PictureClock.Leave(this);
            EffectiveViewportChanged += (_, seen) =>
            {
                var viewport = seen.EffectiveViewport;
                _inView = viewport.Width > 0 && viewport.Height > 0 &&
                    viewport.Right > 0 && viewport.Bottom > 0 && viewport.Left < ActualWidth && viewport.Top < ActualHeight;
            };
        }
    }

    /// <summary>How many pictures a second this drawing needs to look smooth.</summary>
    public int FramesPerSecond => Motion.FramesPerSecondFor(_moving.Select(moving => moving.Motion));

    public bool InView => _inView;

    /// <summary>Places every moving outline where it is <paramref name="seconds"/> in.</summary>
    public void Step(double seconds)
    {
        foreach (var (shape, transform, motion) in _moving)
        {
            var pose = motion.PoseAt(seconds);
            transform.TranslateX = pose.Dx;
            transform.TranslateY = pose.Dy;
            transform.Rotation = pose.Degrees;
            transform.ScaleX = pose.Scale;
            transform.ScaleY = pose.Scale;
            shape.Opacity = pose.Opacity;
        }
    }

    protected override Size MeasureOverride(Size availableSize)
    {
        const double ratio = IllustrationData.Height / IllustrationData.Width;
        var width = double.IsInfinity(availableSize.Width) ? 240.0 : availableSize.Width;
        var height = width * ratio;
        if (!double.IsInfinity(availableSize.Height) && height > availableSize.Height)
        {
            height = availableSize.Height;
            width = height / ratio;
        }
        var size = new Size(width, height);
        base.MeasureOverride(size);
        return size;
    }

    private static PathGeometry Outline(IReadOnlyList<VectorCommand> commands)
    {
        var geometry = new PathGeometry { FillRule = FillRule.Nonzero };
        PathFigure? figure = null;
        foreach (var command in commands)
        {
            switch (command.Kind)
            {
                case VectorCommandKind.MoveTo:
                    figure = new PathFigure { StartPoint = new Point(command.X, command.Y), IsClosed = false, IsFilled = true };
                    geometry.Figures.Add(figure);
                    break;
                case VectorCommandKind.LineTo:
                    figure?.Segments.Add(new LineSegment { Point = new Point(command.X, command.Y) });
                    break;
                case VectorCommandKind.QuadTo:
                    figure?.Segments.Add(new QuadraticBezierSegment
                    {
                        Point1 = new Point(command.C1X, command.C1Y),
                        Point2 = new Point(command.X, command.Y),
                    });
                    break;
                case VectorCommandKind.CubicTo:
                    figure?.Segments.Add(new BezierSegment
                    {
                        Point1 = new Point(command.C1X, command.C1Y),
                        Point2 = new Point(command.C2X, command.C2Y),
                        Point3 = new Point(command.X, command.Y),
                    });
                    break;
                case VectorCommandKind.Close:
                    if (figure is not null) figure.IsClosed = true;
                    break;
            }
        }
        return geometry;
    }
}

/// <summary>
/// The time every moving picture shows. It moves on in steps and all pictures take the same steps, so the
/// window is redrawn once for all of them. The quickest picture in view sets the pace; with none in view, or
/// with animations switched off in Windows, nothing ticks.
/// </summary>
internal static class PictureClock
{
    private static readonly List<ShowPicture> Pictures = [];
    private static readonly Stopwatch Clock = Stopwatch.StartNew();
    private static DispatcherQueueTimer? _timer;
    private static bool _suspended;
    private static int _pace;

    public static void Join(ShowPicture picture)
    {
        if (!Pictures.Contains(picture)) Pictures.Add(picture);
        Retime();
    }

    public static void Leave(ShowPicture picture)
    {
        Pictures.Remove(picture);
        Retime();
    }

    /// <summary>Set while the window cannot be seen, so nothing is drawn for nobody.</summary>
    public static bool Suspended
    {
        get => _suspended;
        set
        {
            _suspended = value;
            Retime();
        }
    }

    private static void Retime()
    {
        var wanted = _suspended || Pictures.Count == 0 || !Animations.Enabled ? 0 : Pictures.Max(picture => picture.FramesPerSecond);
        if (wanted == _pace) return;
        _pace = wanted;
        if (wanted == 0)
        {
            _timer?.Stop();
            return;
        }
        if (_timer is null)
        {
            _timer = DispatcherQueue.GetForCurrentThread().CreateTimer();
            _timer.Tick += (_, _) => Tick();
        }
        _timer.Interval = TimeSpan.FromMilliseconds(1_000.0 / wanted);
        _timer.Start();
    }

    private static void Tick()
    {
        if (_pace == 0) return;
        var seconds = Math.Floor(Clock.Elapsed.TotalSeconds * _pace) / _pace;
        foreach (var picture in Pictures)
        {
            if (picture.InView) picture.Step(seconds);
        }
    }
}

/// <summary>Children in equal columns, as many as fit; each row is as tall as its tallest child.</summary>
internal sealed class CardGrid : Panel
{
    public double MinColumnWidth { get; set; } = 180;

    public double Spacing { get; set; } = 12;

    private int ColumnsFor(double width) => Math.Max(2, (int)Math.Floor((width + Spacing) / (MinColumnWidth + Spacing)));

    protected override Size MeasureOverride(Size availableSize)
    {
        var width = double.IsInfinity(availableSize.Width) ? 3 * MinColumnWidth + 2 * Spacing : availableSize.Width;
        var columns = ColumnsFor(width);
        var cell = (width - Spacing * (columns - 1)) / columns;
        double total = 0, rowHeight = 0;
        var column = 0;
        var rows = 0;
        foreach (var child in Children)
        {
            child.Measure(new Size(cell, double.PositiveInfinity));
            rowHeight = Math.Max(rowHeight, child.DesiredSize.Height);
            if (++column == columns)
            {
                total += rowHeight;
                rows += 1;
                rowHeight = 0;
                column = 0;
            }
        }
        if (column > 0)
        {
            total += rowHeight;
            rows += 1;
        }
        return new Size(width, total + Spacing * Math.Max(0, rows - 1));
    }

    protected override Size ArrangeOverride(Size finalSize)
    {
        var columns = ColumnsFor(finalSize.Width);
        var cell = (finalSize.Width - Spacing * (columns - 1)) / columns;
        double top = 0;
        for (var start = 0; start < Children.Count; start += columns)
        {
            var end = Math.Min(start + columns, Children.Count);
            double rowHeight = 0;
            for (var index = start; index < end; index++) rowHeight = Math.Max(rowHeight, Children[index].DesiredSize.Height);
            for (var index = start; index < end; index++)
            {
                Children[index].Arrange(new Rect((index - start) * (cell + Spacing), top, cell, rowHeight));
            }
            top += rowHeight + Spacing;
        }
        return finalSize;
    }
}
