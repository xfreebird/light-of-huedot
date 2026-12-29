using LightOfHuedot.Core;
using Microsoft.UI.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Automation.Peers;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Controls.Primitives;
using Microsoft.UI.Xaml.Media;
using Windows.UI.Text;

namespace LightOfHuedot.App.Ui;

/// <summary>
/// How the app looks: the colours of <see cref="ThemePalette"/> (the same in every Light of Huedot app) and
/// the handful of building blocks the screens are made of. The standard Windows controls are kept, so the
/// keyboard, Narrator and high-contrast behaviour are Windows' own; only their colours are the app's.
/// </summary>
internal static class Look
{
    public static ThemePalette Palette { get; private set; } = ThemePalette.Dark;

    public static bool IsDark { get; private set; } = true;

    public static void Use(bool dark)
    {
        IsDark = dark;
        Palette = ThemePalette.Of(dark);
    }

    private static readonly FontFamily Symbols = new("Segoe Fluent Icons,Segoe MDL2 Assets");

    // region Colours

    public static Windows.UI.Color Color(Rgb rgb, double alpha = 1.0) =>
        Windows.UI.Color.FromArgb(Byte(alpha), Byte(rgb.R), Byte(rgb.G), Byte(rgb.B));

    public static SolidColorBrush Brush(Rgb rgb, double alpha = 1.0) => new(Color(rgb, alpha));

    private static byte Byte(double part) => (byte)Math.Clamp(Math.Round(part * 255.0), 0.0, 255.0);

    public static SolidColorBrush Clear => new(Microsoft.UI.Colors.Transparent);

    /// <summary>The quieter text colour on <paramref name="backdrop"/> (the page when left out).</summary>
    public static Rgb Dim(Rgb? backdrop = null) => Palette.TextDim(backdrop ?? Palette.Background);

    // endregion

    // region Text

    public static TextBlock Text(string text, double size = 14, Rgb? color = null, bool bold = false, bool wrap = true, int maxLines = 0)
    {
        var block = new TextBlock
        {
            Text = text,
            FontSize = size,
            Foreground = Brush(color ?? Palette.Text),
            FontWeight = bold ? FontWeights.SemiBold : FontWeights.Normal,
            TextWrapping = wrap ? TextWrapping.WrapWholeWords : TextWrapping.NoWrap,
            TextTrimming = TextTrimming.CharacterEllipsis,
        };
        if (maxLines > 0) block.MaxLines = maxLines;
        return block;
    }

    public static TextBlock Title(string text) => Heading(Text(text, 22, bold: true, wrap: false));

    public static TextBlock Section(string text) => Heading(Text(text, 13, Dim(), bold: true, wrap: false));

    private static TextBlock Heading(TextBlock block)
    {
        AutomationProperties.SetHeadingLevel(block, AutomationHeadingLevel.Level2);
        return block;
    }

    public static FontIcon Icon(string glyph, double size = 16, Rgb? color = null) => new()
    {
        Glyph = glyph,
        FontFamily = Symbols,
        FontSize = size,
        Foreground = Brush(color ?? Palette.Text),
        IsHitTestVisible = false,
    };

    // endregion

    // region Buttons

    /// <summary>Gives a button its own colours in every state, in place of the system's.</summary>
    public static T Tint<T>(T button, Rgb fill, Rgb label, double fillAlpha = 1.0, Rgb? border = null) where T : ButtonBase
    {
        var over = Rgb.Lerp(fill, label, fillAlpha < 0.05 ? 0.0 : 0.10);
        var down = Rgb.Lerp(fill, label, fillAlpha < 0.05 ? 0.0 : 0.18);
        var overAlpha = fillAlpha < 0.05 ? 0.10 : fillAlpha;
        var downAlpha = fillAlpha < 0.05 ? 0.16 : fillAlpha;
        var overFill = fillAlpha < 0.05 ? label : over;
        var downFill = fillAlpha < 0.05 ? label : down;
        // A clear button still has to take the pointer over its whole shape, so its fill is never quite nothing.
        var restAlpha = Math.Max(fillAlpha, 1.0 / 255.0);
        var resources = button.Resources;
        foreach (var kind in new[] { "Button", "ToggleButton" })
        {
            resources[kind + "Background"] = Brush(fill, restAlpha);
            resources[kind + "BackgroundPointerOver"] = Brush(overFill, overAlpha);
            resources[kind + "BackgroundPressed"] = Brush(downFill, downAlpha);
            resources[kind + "BackgroundDisabled"] = Brush(fill, Math.Max(fillAlpha * 0.45, 1.0 / 255.0));
            resources[kind + "Foreground"] = Brush(label);
            resources[kind + "ForegroundPointerOver"] = Brush(label);
            resources[kind + "ForegroundPressed"] = Brush(label, 0.85);
            resources[kind + "ForegroundDisabled"] = Brush(label, 0.45);
            var line = border is { } edge ? Brush(edge) : Clear;
            resources[kind + "BorderBrush"] = line;
            resources[kind + "BorderBrushPointerOver"] = line;
            resources[kind + "BorderBrushPressed"] = line;
            resources[kind + "BorderBrushDisabled"] = line;
        }
        button.Background = Brush(fill, restAlpha);
        button.Foreground = Brush(label);
        button.BorderBrush = border is { } shown ? Brush(shown) : Clear;
        button.BorderThickness = new Thickness(border is null ? 0 : 1);
        return button;
    }

    private static Button Pill(string text, string? glyph, Rgb fill, Rgb label, Action click, double height, double fillAlpha = 1.0, Rgb? border = null)
    {
        var content = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8, HorizontalAlignment = HorizontalAlignment.Center };
        if (glyph is not null) content.Children.Add(Icon(glyph, height >= 50 ? 18 : 14, label));
        var words = Text(text, height >= 50 ? 17 : 14, label, bold: true, wrap: false);
        words.VerticalAlignment = VerticalAlignment.Center;
        content.Children.Add(words);
        var button = new Button
        {
            Content = content,
            MinHeight = height,
            MinWidth = 64,
            Padding = new Thickness(height >= 50 ? 28 : 18, 0, height >= 50 ? 28 : 18, 0),
            CornerRadius = new CornerRadius(height / 2),
            HorizontalContentAlignment = HorizontalAlignment.Center,
        };
        AutomationProperties.SetName(button, text);
        button.Click += (_, _) => click();
        return Tint(button, fill, label, fillAlpha, border);
    }

    /// <summary>Changes what a button made here says.</summary>
    public static void Relabel(Button button, string text)
    {
        if (button.Content is StackPanel { Children.Count: > 0 } content && content.Children[^1] is TextBlock words) words.Text = text;
        AutomationProperties.SetName(button, text);
    }

    /// <summary>The main action of a screen, filled with the tint.</summary>
    public static Button Primary(string text, Action click, string? glyph = null, double height = 40) =>
        Pill(text, glyph, Palette.Accent, Palette.OnAccent, click, height);

    /// <summary>The Stop button: as strong as the main button, but not in the tint.</summary>
    public static Button Quiet(string text, Action click, string? glyph = null, double height = 40) =>
        Pill(text, glyph, Palette.QuietButton, Palette.OnQuietButton, click, height,
            border: Rgb.Lerp(Palette.QuietButton, Palette.OnQuietButton, 0.30));

    /// <summary>An action beside the main one.</summary>
    public static Button Tonal(string text, Action click, string? glyph = null, double height = 40) =>
        Pill(text, glyph, Palette.SurfaceHigh, Palette.Text, click, height);

    /// <summary>An action that only shows as text in the tint.</summary>
    public static Button Plain(string text, Action click, string? glyph = null, Rgb? color = null) =>
        Pill(text, glyph, Palette.Background, color ?? Palette.Accent, click, 36, fillAlpha: 0.0);

    public static Button Outlined(string text, Action click, string? glyph = null, Rgb? color = null) =>
        Pill(text, glyph, Palette.Background, color ?? Palette.Text, click, 40, fillAlpha: 0.0, border: Rgb.Lerp(Palette.Background, Palette.Text, 0.28));

    /// <summary>A round button that shows a symbol; <paramref name="name"/> is what Narrator and the tooltip say.</summary>
    public static Button Symbol(string glyph, string name, Action click, Rgb? color = null, double size = 40)
    {
        var button = new Button
        {
            Content = Icon(glyph, 16, color ?? Palette.Text),
            Width = size,
            Height = size,
            Padding = new Thickness(0),
            CornerRadius = new CornerRadius(size / 2),
        };
        AutomationProperties.SetName(button, name);
        ToolTipService.SetToolTip(button, name);
        button.Click += (_, _) => click();
        return Tint(button, Palette.Background, color ?? Palette.Text, fillAlpha: 0.0);
    }

    // endregion

    // region Other controls

    /// <summary>A slider in the tint. <paramref name="changed"/> is told every move; <paramref name="released"/> when it is let go.</summary>
    public static Slider Slide(double minimum, double maximum, double value, double step, string name, Action<double> changed, Action? released = null)
    {
        var slider = new Slider
        {
            Minimum = minimum,
            Maximum = maximum,
            StepFrequency = step,
            SmallChange = step,
            LargeChange = step * 4,
            Value = value,
            IsThumbToolTipEnabled = false,
            HorizontalAlignment = HorizontalAlignment.Stretch,
        };
        var accent = Brush(Palette.Accent);
        var track = Brush(Rgb.Lerp(Palette.Background, Palette.Text, 0.22));
        foreach (var state in new[] { "", "PointerOver", "Pressed" })
        {
            slider.Resources["SliderTrackValueFill" + state] = accent;
            slider.Resources["SliderThumbBackground" + state] = accent;
            slider.Resources["SliderTrackFill" + state] = track;
        }
        AutomationProperties.SetName(slider, name);
        slider.ValueChanged += (_, change) =>
        {
            if (Math.Abs(change.NewValue - change.OldValue) > 1e-9) changed(change.NewValue);
        };
        if (released is not null)
        {
            // Let go with the mouse or a finger, or moved with the keyboard: either way the value is final for now.
            slider.AddHandler(UIElement.PointerReleasedEvent, new Microsoft.UI.Xaml.Input.PointerEventHandler((_, _) => released()), true);
            slider.AddHandler(UIElement.PointerCaptureLostEvent, new Microsoft.UI.Xaml.Input.PointerEventHandler((_, _) => released()), true);
            slider.KeyUp += (_, _) => released();
        }
        return slider;
    }

    public static ToggleSwitch Switch(bool on, string name, Action<bool> changed)
    {
        var toggle = new ToggleSwitch { IsOn = on, OnContent = null, OffContent = null, MinWidth = 0 };
        var accent = Brush(Palette.Accent);
        var knob = Brush(Palette.OnAccent);
        foreach (var state in new[] { "", "PointerOver", "Pressed" })
        {
            toggle.Resources["ToggleSwitchFillOn" + state] = accent;
            toggle.Resources["ToggleSwitchStrokeOn" + state] = accent;
            toggle.Resources["ToggleSwitchKnobFillOn" + state] = knob;
        }
        AutomationProperties.SetName(toggle, name);
        toggle.Toggled += (_, _) => changed(toggle.IsOn);
        return toggle;
    }

    public static TextBox Field(string text, string name, int maxLength, Action<string> changed)
    {
        var box = new TextBox { Text = text, MaxLength = maxLength, Header = null, CornerRadius = new CornerRadius(10), Padding = new Thickness(12, 9, 12, 9) };
        box.Resources["TextControlBorderBrushFocused"] = Brush(Palette.Accent);
        AutomationProperties.SetName(box, name);
        // TextChanged comes later, and a page drawn again in between would put the old text back.
        box.TextChanging += (_, _) => changed(box.Text);
        return box;
    }

    /// <summary>A panel on the page: a rounded card in the surface colour.</summary>
    public static Border Card(UIElement content, double padding = 18, double radius = 18) => new()
    {
        Child = content,
        Background = Brush(Palette.Surface),
        BorderBrush = Brush(Palette.Outline),
        BorderThickness = new Thickness(1),
        CornerRadius = new CornerRadius(radius),
        Padding = new Thickness(padding),
    };

    public static StackPanel Column(double spacing, params UIElement?[] children)
    {
        var panel = new StackPanel { Spacing = spacing };
        foreach (var child in children)
        {
            if (child is not null) panel.Children.Add(child);
        }
        return panel;
    }

    public static StackPanel Row(double spacing, params UIElement?[] children)
    {
        var panel = new StackPanel { Spacing = spacing, Orientation = Orientation.Horizontal };
        foreach (var child in children)
        {
            if (child is not null) panel.Children.Add(child);
        }
        return panel;
    }

    /// <summary>Two things on one line: the first takes the room, the second sits at the end.</summary>
    public static Grid Split(UIElement first, UIElement? last, double spacing = 12)
    {
        var grid = new Grid { ColumnSpacing = spacing };
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        grid.Children.Add(first);
        if (last is not null)
        {
            Grid.SetColumn((FrameworkElement)last, 1);
            ((FrameworkElement)last).VerticalAlignment = VerticalAlignment.Center;
            grid.Children.Add(last);
        }
        return grid;
    }

    /// <summary>The bar at the top of a screen: back, what the screen is, and its actions.</summary>
    public static Grid TopBar(string title, Action? back, params UIElement[] actions)
    {
        var grid = new Grid { ColumnSpacing = 8, Padding = new Thickness(12, 10, 16, 6), MinHeight = 60 };
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        if (back is not null) grid.Children.Add(Symbol(Glyph.Back, L10n.CommonBack, back));
        var heading = Title(title);
        heading.VerticalAlignment = VerticalAlignment.Center;
        heading.Margin = new Thickness(back is null ? 8 : 4, 0, 0, 0);
        Grid.SetColumn(heading, 1);
        grid.Children.Add(heading);
        var end = Row(4, actions);
        end.VerticalAlignment = VerticalAlignment.Center;
        Grid.SetColumn(end, 2);
        grid.Children.Add(end);
        return grid;
    }

    // endregion
}

/// <summary>The symbols the app uses, from the icon font every Windows 10 and 11 has.</summary>
internal static class Glyph
{
    public const string Back = "\uE72B";
    public const string Settings = "\uE713";
    public const string Play = "\uE768";
    public const string Stop = "\uE71A";
    public const string Add = "\uE710";
    public const string Delete = "\uE74D";
    public const string Edit = "\uE70F";
    public const string Share = "\uE72D";
    public const string Link = "\uE71B";
    public const string Paste = "\uE77F";
    public const string Copy = "\uE8C8";
    public const string Down = "\uE70D";
    public const string Earlier = "\uE76B";
    public const string Later = "\uE76C";
    public const string Refresh = "\uE72C";
    public const string Microphone = "\uE720";
    public const string Warning = "\uE7BA";
    public const string Check = "\uE73E";
    public const string Close = "\uE711";
    public const string Save = "\uE74E";
    public const string Sound = "\uE8D6";
}
