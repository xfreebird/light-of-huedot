using System.Numerics;
using LightOfHuedot.App.Platform;
using LightOfHuedot.Core;
using Microsoft.UI.Input;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Controls.Primitives;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;

namespace LightOfHuedot.App.Ui;

/// <summary>
/// Makes a tile on Home answer a pointer as spec/tiles.md says: under a mouse or a pen that hovers it grows
/// to 1.03, its edge gets lighter and it gets a shadow, within 150 ms, easing out; pressed there it sinks to
/// 0.98. With "Animation effects" switched off in Windows only the edge changes, and keyboard focus shows that
/// same edge. A finger changes nothing. What the look is at a moment is <see cref="TileLook"/> in Core.
///
/// This takes the place of the fill WinUI gives a button under a pointer: the tile keeps its own fill in every
/// state, so there is one answer and not two. Nothing here starts anything.
/// </summary>
internal static class TilePointer
{
    /// <summary>How far the tile is lifted off the page for its shadow, in pixels of depth.</summary>
    private const float Lift = 24f;

    /// <param name="edge">The tile's edge at rest.</param>
    /// <param name="shadow">Whether the tile has a fill to cast a shadow with; a tile one can see through has none.</param>
    public static Button Attach(Button tile, Rgb edge, bool shadow = true)
    {
        var rest = Look.Color(edge);
        var lit = Look.Color(TileLook.LitEdge(edge, Look.Palette.Text));
        var line = new SolidColorBrush(rest);
        var fill = tile.Background;
        foreach (var state in new[] { "PointerOver", "Pressed" })
        {
            tile.Resources["ButtonBackground" + state] = fill;
        }
        foreach (var state in new[] { "", "PointerOver", "Pressed" })
        {
            tile.Resources["ButtonBorderBrush" + state] = line;
        }
        tile.BorderBrush = line;
        tile.BorderThickness = new Thickness(1);
        if (shadow) tile.Shadow = new ThemeShadow();

        var hovered = false;
        var shown = TileLook.AtRest;
        Microsoft.UI.Dispatching.DispatcherQueueTimer? fading = null;

        // The edge's colour is moved by hand, a frame at a time: a brush that a template took from the
        // button's resources is not one a storyboard finds.
        void Fade(Windows.UI.Color to)
        {
            fading?.Stop();
            var from = line.Color;
            var began = Environment.TickCount64;
            fading = tile.DispatcherQueue.CreateTimer();
            fading.Interval = TimeSpan.FromMilliseconds(16);
            var timer = fading;
            timer.Tick += (_, _) =>
            {
                var part = Math.Clamp((Environment.TickCount64 - began) / (double)TileLook.ChangeMs, 0.0, 1.0);
                // Easing out: fast at first, settling at the end.
                var eased = 1.0 - Math.Pow(1.0 - part, 3.0);
                line.Color = Windows.UI.Color.FromArgb(
                    (byte)Math.Round(from.A + (to.A - from.A) * eased),
                    (byte)Math.Round(from.R + (to.R - from.R) * eased),
                    (byte)Math.Round(from.G + (to.G - from.G) * eased),
                    (byte)Math.Round(from.B + (to.B - from.B) * eased));
                if (part >= 1.0) timer.Stop();
            };
            timer.Start();
        }

        void Show()
        {
            try
            {
                Change();
            }
            catch (Exception error)
            {
                // A tile that cannot rise still opens its show.
                AppLog.Write(error);
            }
        }

        void Change()
        {
            var look = TileLook.Of(hovered, tile.IsPressed, tile.FocusState == FocusState.Keyboard, Animations.Enabled);
            if (look == shown) return;
            var moves = Animations.Enabled;
            if (look.Lit != shown.Lit)
            {
                var to = look.Lit ? lit : rest;
                if (moves)
                {
                    Fade(to);
                }
                else
                {
                    fading?.Stop();
                    line.Color = to;
                }
            }
            if (look.Scale != shown.Scale || look.Raised != shown.Raised)
            {
                // A tile that has grown lies over its neighbours, not under them.
                Canvas.SetZIndex(tile, look.Scale > 1.0 ? 1 : 0);
                tile.CenterPoint = new Vector3((float)(tile.ActualWidth / 2), (float)(tile.ActualHeight / 2), 0f);
                Move(tile, "Scale", new Vector3((float)look.Scale, (float)look.Scale, 1f));
                if (shadow) Move(tile, "Translation", new Vector3(0f, 0f, look.Raised ? Lift : 0f));
            }
            shown = look;
        }

        void Over(object sender, PointerRoutedEventArgs pointer)
        {
            // A finger never hovers: touch is as it always was.
            if (pointer.Pointer.PointerDeviceType == PointerDeviceType.Touch) return;
            hovered = true;
            Show();
        }

        void Away(object sender, PointerRoutedEventArgs pointer)
        {
            hovered = false;
            Show();
        }

        tile.PointerEntered += Over;
        tile.PointerExited += Away;
        tile.PointerCanceled += Away;
        tile.RegisterPropertyChangedCallback(ButtonBase.IsPressedProperty, (_, _) => Show());
        tile.GotFocus += (_, _) => Show();
        tile.LostFocus += (_, _) => Show();
        // A tile that goes off the screen under the pointer is at rest when it comes back.
        tile.Unloaded += (_, _) =>
        {
            hovered = false;
            Show();
        };
        return tile;
    }

    private static void Move(UIElement tile, string what, Vector3 to)
    {
        // The window's own compositor: a tile that uses Scale and Translation does not hand out its visual.
        var compositor = CompositionTarget.GetCompositorForCurrentThread();
        var change = compositor.CreateVector3KeyFrameAnimation();
        // Easing out: fast at first, settling at the end.
        change.InsertKeyFrame(1f, to, compositor.CreateCubicBezierEasingFunction(new Vector2(0f, 0f), new Vector2(0.2f, 1f)));
        change.Duration = TimeSpan.FromMilliseconds(TileLook.ChangeMs);
        change.Target = what;
        tile.StartAnimation(change);
    }
}
