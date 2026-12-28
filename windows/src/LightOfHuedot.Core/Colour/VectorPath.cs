using System.Globalization;

namespace LightOfHuedot.Core;

public enum VectorCommandKind { MoveTo, LineTo, QuadTo, CubicTo, Close }

/// <summary>
/// One drawing instruction of an outline, in the drawing's own units. A move or a line uses <c>X</c> and
/// <c>Y</c>; a quadratic curve also its control point <c>C1</c>; a cubic curve both control points.
/// </summary>
public readonly record struct VectorCommand(
    VectorCommandKind Kind, float X = 0f, float Y = 0f, float C1X = 0f, float C1Y = 0f, float C2X = 0f, float C2Y = 0f)
{
    public static VectorCommand MoveTo(float x, float y) => new(VectorCommandKind.MoveTo, x, y);

    public static VectorCommand LineTo(float x, float y) => new(VectorCommandKind.LineTo, x, y);

    public static VectorCommand QuadTo(float cx, float cy, float x, float y) => new(VectorCommandKind.QuadTo, x, y, cx, cy);

    public static VectorCommand CubicTo(float c1x, float c1y, float c2x, float c2y, float x, float y) =>
        new(VectorCommandKind.CubicTo, x, y, c1x, c1y, c2x, c2y);

    public static readonly VectorCommand Close = new(VectorCommandKind.Close);
}

/// <summary>Reads the outlines the show illustrations are stored as.</summary>
public static class VectorPath
{
    /// <summary>
    /// Turns text such as <c>M 10 20 L 30 40 Q 1 2 3 4 C 1 2 3 4 5 6 Z</c> into commands. Only absolute move,
    /// line, quadratic, cubic and close are understood, separated by single spaces. Reading stops at the first
    /// thing that does not fit, so a damaged outline draws as far as it is sound.
    /// </summary>
    public static IReadOnlyList<VectorCommand> Parse(string text)
    {
        var tokens = text.Split(' ', StringSplitOptions.RemoveEmptyEntries);
        var commands = new List<VectorCommand>();
        var index = 0;

        float[]? Numbers(int count)
        {
            if (index + count > tokens.Length) return null;
            var values = new float[count];
            for (var offset = 0; offset < count; offset++)
            {
                if (!float.TryParse(tokens[index + offset], NumberStyles.Float, CultureInfo.InvariantCulture, out var value)) return null;
                if (!float.IsFinite(value)) return null;
                values[offset] = value;
            }
            index += count;
            return values;
        }

        while (index < tokens.Length)
        {
            var letter = tokens[index];
            index += 1;
            float[]? n;
            switch (letter)
            {
                case "M":
                    if ((n = Numbers(2)) is null) return commands;
                    commands.Add(VectorCommand.MoveTo(n[0], n[1]));
                    break;
                case "L":
                    if ((n = Numbers(2)) is null) return commands;
                    commands.Add(VectorCommand.LineTo(n[0], n[1]));
                    break;
                case "Q":
                    if ((n = Numbers(4)) is null) return commands;
                    commands.Add(VectorCommand.QuadTo(n[0], n[1], n[2], n[3]));
                    break;
                case "C":
                    if ((n = Numbers(6)) is null) return commands;
                    commands.Add(VectorCommand.CubicTo(n[0], n[1], n[2], n[3], n[4], n[5]));
                    break;
                case "Z":
                    commands.Add(VectorCommand.Close);
                    break;
                default:
                    return commands;
            }
        }
        return commands;
    }
}
