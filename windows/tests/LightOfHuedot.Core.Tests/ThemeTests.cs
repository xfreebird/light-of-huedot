namespace LightOfHuedot.Core.Tests;

/// <summary>
/// The tint and the texts have to be readable in the light and in the dark appearance. These measure the
/// colours the way WCAG 2 does; 4.5 to 1 is what it asks of text.
/// </summary>
public class ThemeTests
{
    private static readonly (string Name, ThemePalette Palette)[] Palettes =
        [("light", ThemePalette.Light), ("dark", ThemePalette.Dark)];

    private const double TextMinimum = 4.5;

    private static (string Name, Rgb Colour)[] Surfaces(ThemePalette palette) =>
    [
        ("background", palette.Background),
        ("surface", palette.Surface),
        ("raised surface", palette.SurfaceHigh),
    ];

    private static void AssertReadable(string what, Rgb colour, Rgb on, double minimum = TextMinimum)
    {
        var contrast = colour.ContrastWith(on);
        Assert.True(contrast >= minimum, $"{what}: {contrast} is below {minimum}");
    }

    [Fact]
    public void ContrastIsMeasuredTheWayWcagDoes()
    {
        Assert.Equal(21.0, Rgb.White.ContrastWith(Rgb.Black), 0.001);
        Assert.Equal(21.0, Rgb.Black.ContrastWith(Rgb.White), 0.001);
        Assert.Equal(1.0, Rgb.White.ContrastWith(Rgb.White), 0.001);
        // The well-known borderline grey: just short of 4.5 on white.
        Assert.Equal(4.48, Rgb.Hex("#777777").ContrastWith(Rgb.White), 0.01);
    }

    [Fact]
    public void TheTintIsTheSameIndigoAsInTheOtherApps()
    {
        Assert.Equal(Rgb.Hex("#3D4ED8"), ThemePalette.Light.Accent);
        Assert.Equal(Rgb.Hex("#8C9EFF"), ThemePalette.Dark.Accent);
    }

    [Fact]
    public void TheTintReadsOnEverySurface()
    {
        foreach (var (name, palette) in Palettes)
        {
            foreach (var (surface, colour) in Surfaces(palette))
            {
                AssertReadable($"{name}: tint on {surface}", palette.Accent, colour);
            }
        }
    }

    [Fact]
    public void TheLabelsOnFilledButtonsRead()
    {
        foreach (var (name, palette) in Palettes)
        {
            AssertReadable($"{name}: Play", palette.OnAccent, palette.Accent);
            AssertReadable($"{name}: Stop", palette.OnQuietButton, palette.QuietButton);
        }
    }

    [Fact]
    public void TextReadsOnEverySurface()
    {
        foreach (var (name, palette) in Palettes)
        {
            foreach (var (surface, colour) in Surfaces(palette))
            {
                AssertReadable($"{name}: text on {surface}", palette.Text, colour, minimum: 7.0);
                AssertReadable($"{name}: quieter text on {surface}", palette.TextDim(colour), colour);
            }
        }
    }

    [Fact]
    public void TheDangerColourReadsWhereItIsWritten()
    {
        foreach (var (name, palette) in Palettes)
        {
            AssertReadable($"{name}: on the page", palette.Danger, palette.Background);
            AssertReadable($"{name}: on a panel", palette.Danger, palette.Surface);
        }
    }

    /// <summary>The flashing-lights notice is written in the warning colour on a wash of the same colour.</summary>
    [Fact]
    public void TheWarningColourReadsOnItsOwnWash()
    {
        foreach (var (name, palette) in Palettes)
        {
            var wash = Rgb.Lerp(palette.Background, palette.Warning, 0.14);
            AssertReadable($"{name}: the notice title", palette.Warning, wash);
            AssertReadable($"{name}: the notice detail", palette.TextDim(wash), wash);
        }
    }

    /// <summary>What is written on the stage takes the dark colours, and the stage is dark in both appearances.</summary>
    [Fact]
    public void TheStageIsReadableInBothAppearances()
    {
        foreach (var (name, palette) in Palettes)
        {
            AssertReadable($"{name}: tint on the stage", ThemePalette.Dark.Accent, palette.Stage);
            AssertReadable($"{name}: quieter text on the stage", ThemePalette.Dark.TextDim(palette.Stage), palette.Stage);
        }
    }

    [Fact]
    public void AppearanceIsKeptAsAPlainWord()
    {
        Assert.Equal(["system", "light", "dark"], AppearanceKeys.All.Select(appearance => appearance.Key()));
        foreach (var appearance in AppearanceKeys.All)
        {
            Assert.Equal(appearance, AppearanceKeys.FromKey(appearance.Key()));
        }
    }

    [Fact]
    public void AnUnknownWordCountsAsFollowingTheDevice()
    {
        Assert.Equal(Appearance.System, AppearanceKeys.FromKey(null));
        Assert.Equal(Appearance.System, AppearanceKeys.FromKey("sepia"));
    }

    [Fact]
    public void OnlySystemAsksTheDevice()
    {
        Assert.True(Appearance.System.IsDark(deviceIsDark: true));
        Assert.False(Appearance.System.IsDark(deviceIsDark: false));
        Assert.False(Appearance.Light.IsDark(deviceIsDark: true));
        Assert.True(Appearance.Dark.IsDark(deviceIsDark: false));
    }
}
