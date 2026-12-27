using System.Globalization;

namespace LightOfHuedot.Core;

/// <summary>An sRGB colour with each channel in 0..1.</summary>
public readonly record struct Rgb(double R, double G, double B)
{
    public static readonly Rgb Black = new(0.0, 0.0, 0.0);
    public static readonly Rgb White = new(1.0, 1.0, 1.0);

    /// <summary>Parses <c>#RRGGBB</c>.</summary>
    public static Rgb Hex(string value)
    {
        var digits = value.StartsWith('#') ? value[1..] : value;
        if (digits.Length != 6) throw new ArgumentException($"Expected #RRGGBB but got {value}", nameof(value));
        var number = int.Parse(digits, NumberStyles.AllowHexSpecifier, CultureInfo.InvariantCulture);
        return new Rgb(((number >> 16) & 0xFF) / 255.0, ((number >> 8) & 0xFF) / 255.0, (number & 0xFF) / 255.0);
    }

    /// <summary>Straight-line blend in sRGB; <paramref name="fraction"/> 0 gives <paramref name="from"/>, 1 gives <paramref name="to"/>.</summary>
    public static Rgb Lerp(Rgb from, Rgb to, double fraction)
    {
        var f = Math.Clamp(fraction, 0.0, 1.0);
        return new Rgb(from.R + (to.R - from.R) * f, from.G + (to.G - from.G) * f, from.B + (to.B - from.B) * f);
    }

    /// <summary>Relative luminance as WCAG 2 defines it.</summary>
    public double Luminance
    {
        get
        {
            static double Linear(double c) => c <= 0.04045 ? c / 12.92 : Math.Pow((c + 0.055) / 1.055, 2.4);
            return 0.2126 * Linear(R) + 0.7152 * Linear(G) + 0.0722 * Linear(B);
        }
    }

    /// <summary>The WCAG 2 contrast ratio between two colours, from 1 (the same) to 21 (black on white).</summary>
    public double ContrastWith(Rgb other)
    {
        var lighter = Math.Max(Luminance, other.Luminance);
        var darker = Math.Min(Luminance, other.Luminance);
        return (lighter + 0.05) / (darker + 0.05);
    }
}

/// <summary>A point in the CIE 1931 xy colour space, which is how the Hue Bridge takes colours.</summary>
public readonly record struct XyPoint(double X, double Y);

public static class DotColor
{
    /// <summary>D65 white, used when a colour has no light in it at all.</summary>
    public static readonly XyPoint WhitePoint = new(0.3127, 0.3290);

    /// <summary>Converts an sRGB colour to CIE xy, rounded to four decimals. The bridge clamps to each lamp's gamut.</summary>
    public static XyPoint ToXy(Rgb color)
    {
        var r = Linear(color.R);
        var g = Linear(color.G);
        var b = Linear(color.B);
        var x = 0.4124 * r + 0.3576 * g + 0.1805 * b;
        var y = 0.2126 * r + 0.7152 * g + 0.0722 * b;
        var z = 0.0193 * r + 0.1192 * g + 0.9505 * b;
        var sum = x + y + z;
        if (sum <= 0.0) return WhitePoint;
        return new XyPoint(Round4(x / sum), Round4(y / sum));
    }

    /// <summary>
    /// Picks a colour temperature for lamps that only do shades of white: bluish colours land on the cool end
    /// (<paramref name="mirekMin"/>) and reddish colours on the warm end (<paramref name="mirekMax"/>).
    /// </summary>
    public static int ToMirek(Rgb color, int mirekMin, int mirekMax)
    {
        var warmth = Math.Clamp((color.R - color.B + 1.0) / 2.0, 0.0, 1.0);
        return Numbers.RoundToInt(mirekMin + (mirekMax - mirekMin) * warmth);
    }

    /// <summary>
    /// Reads a palette as a closed loop: <c>palette[i]</c> sits at <c>t = i / n</c>, colours in between are
    /// blended in sRGB, and <paramref name="t"/> wraps around modulo 1 (so 1.25 is the same as 0.25, and -0.25
    /// the same as 0.75).
    /// </summary>
    public static Rgb SamplePalette(IReadOnlyList<Rgb> palette, double t)
    {
        if (palette.Count == 0) throw new ArgumentException("A palette needs at least one colour", nameof(palette));
        var n = palette.Count;
        if (n == 1) return palette[0];
        var wrapped = t - Math.Floor(t);
        var position = wrapped * n;
        var index = Math.Clamp((int)Math.Floor(position), 0, n - 1);
        var fraction = position - index;
        return Rgb.Lerp(palette[index], palette[(index + 1) % n], fraction);
    }

    /// <summary>
    /// A colour from hue, saturation and value, each 0..1. The hue wraps around, so 1.0 is red again, like 0.0.
    /// </summary>
    public static Rgb Hsv(double h, double s, double v)
    {
        var hue = double.IsFinite(h) ? h - Math.Floor(h) : 0.0;
        var saturation = double.IsFinite(s) ? Math.Clamp(s, 0.0, 1.0) : 0.0;
        var value = double.IsFinite(v) ? Math.Clamp(v, 0.0, 1.0) : 0.0;
        var scaled = hue * 6.0;
        var sector = (int)Math.Floor(scaled) % 6;
        var fraction = scaled - Math.Floor(scaled);
        var p = value * (1.0 - saturation);
        var q = value * (1.0 - saturation * fraction);
        var t = value * (1.0 - saturation * (1.0 - fraction));
        return sector switch
        {
            0 => new Rgb(value, t, p),
            1 => new Rgb(q, value, p),
            2 => new Rgb(p, value, t),
            3 => new Rgb(p, q, value),
            4 => new Rgb(t, p, value),
            _ => new Rgb(value, p, q),
        };
    }

    private static double Linear(double channel)
    {
        var v = Math.Clamp(channel, 0.0, 1.0);
        return v > 0.04045 ? Math.Pow((v + 0.055) / 1.055, 2.4) : v / 12.92;
    }

    private static double Round4(double value) => Numbers.RoundToLong(value * 10_000.0) / 10_000.0;
}

/// <summary>
/// Rounding the way the Kotlin and Swift apps round, so the three send the same numbers: halves go up
/// (towards positive infinity), not to the even neighbour as .NET does by default.
/// </summary>
public static class Numbers
{
    public static long RoundToLong(double value)
    {
        if (double.IsNaN(value)) throw new ArgumentException("Cannot round NaN", nameof(value));
        if (value >= long.MaxValue) return long.MaxValue;
        if (value <= long.MinValue) return long.MinValue;
        return (long)Math.Floor(value + 0.5);
    }

    public static int RoundToInt(double value)
    {
        if (double.IsNaN(value)) throw new ArgumentException("Cannot round NaN", nameof(value));
        if (value >= int.MaxValue) return int.MaxValue;
        if (value <= int.MinValue) return int.MinValue;
        return (int)Math.Floor(value + 0.5);
    }
}
