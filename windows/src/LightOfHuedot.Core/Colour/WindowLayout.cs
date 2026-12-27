namespace LightOfHuedot.Core;

/// <summary>
/// How much room the app's window gives, by its width: a narrow window, a medium one, or one wide enough for
/// two panes side by side. The widths are the ones the Android app uses, in device-independent units.
/// </summary>
public enum WidthClass { Compact, Medium, Expanded }

public static class WindowLayout
{
    /// <summary>A window narrower than this is laid out in one narrow column.</summary>
    public const double MediumWidth = 600;

    /// <summary>From this width on, screens place two panes side by side.</summary>
    public const double ExpandedWidth = 840;

    /// <summary>A window lower than this cannot keep headers and buttons fixed in place; they scroll with the content.</summary>
    public const double ShortWindowHeight = 480;

    /// <summary>The widest a single column of content gets; in a wider window it is centred.</summary>
    public const double ContentMaxWidth = 640;

    /// <summary>From this width on, the pane that shows the lights draws its dots larger.</summary>
    public const double RoomyPaneWidth = 560;

    public static WidthClass WidthClassFor(double width) =>
        width < MediumWidth ? WidthClass.Compact : width < ExpandedWidth ? WidthClass.Medium : WidthClass.Expanded;

    /// <summary>
    /// How many show cards the home screen places side by side in a window <paramref name="width"/> wide: as
    /// many as fit at 180 each, with the grid's 16 edges and 12 gaps, and never fewer than two.
    /// </summary>
    public static int HomeColumnsFor(double width) => Math.Max(2, (int)Math.Floor((width - 32 + 12) / (180 + 12)));
}
