namespace LightOfHuedot.Core;

/// <summary>
/// Where a shape gets its colour: from the show's own palette (<c>PaletteIndex</c>, wrapping around), or a
/// fixed colour (<c>Rgb</c>, 0xRRGGBB) when <c>PaletteIndex</c> is negative.
/// </summary>
public sealed record Ink(int PaletteIndex, int Rgb, float Alpha)
{
    public static Ink Palette(int index, float alpha = 1f) => new(index, 0, alpha);

    public static Ink Fixed(int rgb, float alpha = 1f) => new(-1, rgb, alpha);

    /// <summary>The colour itself, given the palette of the show the picture stands for.</summary>
    public Rgb Resolve(IReadOnlyList<Rgb> palette)
    {
        if (PaletteIndex >= 0 && palette.Count > 0) return palette[PaletteIndex % palette.Count];
        return new Rgb(((Rgb >> 16) & 0xFF) / 255.0, ((Rgb >> 8) & 0xFF) / 255.0, (Rgb & 0xFF) / 255.0);
    }
}

/// <summary>One filled or stroked outline of an illustration, drawn on a 120 × 80 canvas, and how it moves if it does.</summary>
public sealed record IllustrationShape(
    string Path,
    Ink? Fill = null,
    Ink? Stroke = null,
    float StrokeWidth = 0f,
    Motion? Motion = null)
{
    private IReadOnlyList<VectorCommand>? _commands;

    /// <summary>The outline as drawing instructions; read from <see cref="Path"/> once.</summary>
    public IReadOnlyList<VectorCommand> Commands => _commands ??= VectorPath.Parse(Path);
}

/// <summary>
/// The outlines of every show illustration and how each of them moves. The drawings are written by
/// <c>windows/scripts/make-illustrations.py</c> from <c>tools/illustrations.py</c>, the same source the iOS
/// and the Android app take theirs from.
/// </summary>
public static partial class IllustrationData
{
    public const float Width = 120f;
    public const float Height = 80f;

    /// <summary>The drawing every show made in the editor shares; it takes its colours from that show.</summary>
    public const string Custom = "custom";

    private static readonly Lazy<Dictionary<string, IReadOnlyList<IllustrationShape>>> Drawings = new(Build);

    public static IReadOnlyDictionary<string, IReadOnlyList<IllustrationShape>> All => Drawings.Value;

    public static IReadOnlyList<IllustrationShape> ShapesFor(string showId)
    {
        var key = showId.StartsWith(CustomShow.IdPrefix, StringComparison.Ordinal) ? Custom : showId;
        return Drawings.Value.TryGetValue(key, out var shapes) ? shapes : [];
    }

    /// <summary>
    /// The top of the sky behind a picture. A picture keeps its own night sky, whatever the page around it
    /// looks like.
    /// </summary>
    public static Rgb BackdropTop(IReadOnlyList<Rgb> palette) =>
        Rgb.Lerp(ThemePalette.Dark.Background, palette.Count > 0 ? palette[0] : Rgb.White, 0.30);

    /// <summary>The bottom of the sky behind a picture.</summary>
    public static Rgb BackdropBottom(IReadOnlyList<Rgb> palette) =>
        Rgb.Lerp(ThemePalette.Dark.Stage, palette.Count > 0 ? palette[1 % palette.Count] : Rgb.White, 0.12);
}
