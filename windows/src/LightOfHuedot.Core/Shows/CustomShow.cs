using System.Globalization;
using System.Text.Json;

namespace LightOfHuedot.Core;

/// <summary>
/// One colour in a step of a show made in the editor. <c>Hue</c> and <c>Saturation</c> say which colour,
/// <c>Brightness</c> how much light; all are 0..1 and a brightness of 0 switches the light off.
/// </summary>
public readonly record struct StepColor(double Hue, double Saturation, double Brightness)
{
    /// <summary>The colour at full strength; the brightness travels separately, as it does to the lamps.</summary>
    public Rgb Rgb => DotColor.Hsv(Hue, Saturation, 1.0);

    /// <summary>Below this the lamp is switched off, the same threshold the lights themselves are driven with.</summary>
    public bool IsLit => Brightness > 0.001;

    public StepColor Sanitized() => new(Unit(Hue), Unit(Saturation), Unit(Brightness));

    private static double Unit(double value) => double.IsFinite(value) ? Math.Clamp(value, 0.0, 1.0) : 0.0;
}

/// <summary>
/// One step of a show made in the editor: the lights fade to <c>Colors</c> over <c>FadeMs</c> and the step
/// lasts <c>DurationMs</c> in all. One colour goes to every light; several repeat along the lights in order.
/// </summary>
public sealed record TimelineStep(double DurationMs, double FadeMs, IReadOnlyList<StepColor> Colors)
{
    public TimelineStep Sanitized()
    {
        var duration = Math.Clamp(
            double.IsFinite(DurationMs) ? DurationMs : CustomShow.MinDurationMs,
            CustomShow.MinDurationMs,
            CustomShow.MaxDurationMs);
        var fade = Math.Clamp(double.IsFinite(FadeMs) ? FadeMs : 0.0, 0.0, duration);
        var kept = Colors.Take(CustomShow.MaxColors).Select(color => color.Sanitized()).ToList();
        if (kept.Count == 0) kept.Add(CustomShow.FallbackColor);
        return new TimelineStep(duration, fade, kept);
    }

    /// <summary>
    /// The shortest this step can really last on <paramref name="count"/> lights: the bridge takes one light
    /// command every 125 ms and one room-wide command a second. A shorter step is stretched when the show plays.
    /// </summary>
    public double NeededMs(int count, bool groupAvailable) =>
        Colors.Count == 1 && groupAvailable && count > 1 ? ShowEngine.GroupIntervalMs : count * ShowEngine.LightIntervalMs;

    // Two steps are the same step when their numbers and colours are, whichever lists hold the colours.
    public bool Equals(TimelineStep? other) =>
        other is not null && DurationMs.Equals(other.DurationMs) && FadeMs.Equals(other.FadeMs) && Colors.SequenceEqual(other.Colors);

    public override int GetHashCode()
    {
        var hash = new HashCode();
        hash.Add(DurationMs);
        hash.Add(FadeMs);
        foreach (var color in Colors) hash.Add(color);
        return hash.ToHashCode();
    }
}

/// <summary>A show the user built in the editor: a name and the steps that repeat for as long as it plays.</summary>
public sealed record CustomShow(string Id, string Name, IReadOnlyList<TimelineStep> Steps)
{
    public const string IdPrefix = "custom-";
    public const int MaxNameLength = 30;
    public const int MaxSteps = 24;
    public const int MaxColors = 6;
    public const int MaxPalette = 6;
    public const double MinDurationMs = 300.0;
    public const double MaxDurationMs = 60_000.0;

    public static string DefaultName => L10n.CustomDefaultName;

    /// <summary>Used when a step arrives with no colour at all: a plain white at a comfortable level.</summary>
    public static readonly StepColor FallbackColor = new(0.0, 0.0, 0.8);

    /// <summary>What a new show starts with: amber, rose and violet, four seconds each, gliding for two.</summary>
    public static IReadOnlyList<TimelineStep> StarterSteps() =>
    [
        new TimelineStep(4_000.0, 2_000.0, [new StepColor(0.09, 0.75, 0.9)]),
        new TimelineStep(4_000.0, 2_000.0, [new StepColor(0.95, 0.6, 0.8)]),
        new TimelineStep(4_000.0, 2_000.0, [new StepColor(0.74, 0.7, 0.7)]),
    ];

    /// <summary>A fresh id for a show made or added on this device.</summary>
    public static string NewId() => IdPrefix + Guid.NewGuid().ToString("D");

    /// <summary>The length of one pass through all the steps.</summary>
    public double LoopMs => Steps.Sum(step => step.DurationMs);

    /// <summary>This show with everything brought inside the limits the editor and the engine rely on.</summary>
    public CustomShow Sanitized()
    {
        var cleanName = Cut(Name.Trim(), MaxNameLength).Trim();
        if (string.IsNullOrWhiteSpace(cleanName)) cleanName = DefaultName;
        var cleanSteps = Steps.Take(MaxSteps).Select(step => step.Sanitized()).ToList();
        return new CustomShow(Id, cleanName, cleanSteps.Count == 0 ? StarterSteps() : cleanSteps);
    }

    /// <summary>The first <paramref name="length"/> characters of <paramref name="text"/>, never half of a pair.</summary>
    internal static string Cut(string text, int length)
    {
        if (text.Length <= length) return text;
        var end = char.IsHighSurrogate(text[length - 1]) ? length - 1 : length;
        return text[..end];
    }

    /// <summary>The show as the engine and the screens know every show.</summary>
    public ShowConfig ToConfig()
    {
        var count = Steps.Count;
        var lit = Steps.SelectMany(step => step.Colors).Where(color => color.IsLit).Select(color => color.Rgb)
            .Distinct().Take(MaxPalette).ToList();
        IReadOnlyList<Rgb> palette = lit.Count == 0 ? [Rgb.White] : lit;
        return new ShowConfig
        {
            Id = Id,
            Name = Name,
            Tagline = L10n.CustomTagline(L10n.CountSteps(count), Durations.Format(LoopMs)),
            Description = L10n.CustomDescription(count),
            Pattern = PatternKind.Timeline,
            Palette = palette,
            Base = palette[0],
            Intense = count > 1 && Steps.Any(step => step.FadeMs < TimelinePattern.AbruptFadeMs && step.DurationMs < 1_000.0),
            Timeline = Steps,
        };
    }

    // Editing: each returns a changed copy; a request that cannot be met returns the show unchanged.

    public CustomShow WithStep(int index, TimelineStep step)
    {
        if (index < 0 || index >= Steps.Count) return this;
        var steps = Steps.ToList();
        steps[index] = step;
        return this with { Steps = steps };
    }

    /// <summary>Puts a copy of step <paramref name="index"/> right after it.</summary>
    public CustomShow DuplicatingStep(int index)
    {
        if (index < 0 || index >= Steps.Count || Steps.Count >= MaxSteps) return this;
        var steps = Steps.ToList();
        steps.Insert(index + 1, Steps[index]);
        return this with { Steps = steps };
    }

    /// <summary>Puts a copy of step <paramref name="index"/> at the end of the show.</summary>
    public CustomShow AppendingCopyOfStep(int index)
    {
        if (index < 0 || index >= Steps.Count || Steps.Count >= MaxSteps) return this;
        var steps = Steps.ToList();
        steps.Add(Steps[index]);
        return this with { Steps = steps };
    }

    /// <summary>Removes step <paramref name="index"/>; a show always keeps at least one step.</summary>
    public CustomShow RemovingStep(int index)
    {
        if (index < 0 || index >= Steps.Count || Steps.Count <= 1) return this;
        var steps = Steps.ToList();
        steps.RemoveAt(index);
        return this with { Steps = steps };
    }

    /// <summary>Swaps step <paramref name="index"/> with the one <paramref name="offset"/> places away (-1 earlier, +1 later).</summary>
    public CustomShow MovingStep(int index, int offset)
    {
        var target = index + offset;
        if (index < 0 || index >= Steps.Count || target < 0 || target >= Steps.Count || offset == 0) return this;
        var steps = Steps.ToList();
        steps[index] = Steps[target];
        steps[target] = Steps[index];
        return this with { Steps = steps };
    }

    /// <summary>
    /// Whether <paramref name="other"/> has the same name and steps, whatever its id: the same show, shared
    /// twice. A link carries whole milliseconds and three decimals of a colour, so that is how closely the
    /// numbers are compared.
    /// </summary>
    public bool HasSameContentAs(CustomShow other)
    {
        if (Name != other.Name || Steps.Count != other.Steps.Count) return false;
        for (var index = 0; index < Steps.Count; index++)
        {
            var mine = Steps[index];
            var theirs = other.Steps[index];
            if (Math.Abs(mine.DurationMs - theirs.DurationMs) > 0.5 || Math.Abs(mine.FadeMs - theirs.FadeMs) > 0.5) return false;
            if (mine.Colors.Count != theirs.Colors.Count) return false;
            for (var c = 0; c < mine.Colors.Count; c++)
            {
                if (Math.Abs(mine.Colors[c].Hue - theirs.Colors[c].Hue) > SameColour ||
                    Math.Abs(mine.Colors[c].Saturation - theirs.Colors[c].Saturation) > SameColour ||
                    Math.Abs(mine.Colors[c].Brightness - theirs.Colors[c].Brightness) > SameColour)
                {
                    return false;
                }
            }
        }
        return true;
    }

    private const double SameColour = 0.00051;

    public bool Equals(CustomShow? other) =>
        other is not null && Id == other.Id && Name == other.Name && Steps.SequenceEqual(other.Steps);

    public override int GetHashCode()
    {
        var hash = new HashCode();
        hash.Add(Id);
        hash.Add(Name);
        foreach (var step in Steps) hash.Add(step);
        return hash.ToHashCode();
    }
}

public static class Durations
{
    /// <summary>
    /// A length of time the way the app shows it: "4 s", "0.3 s", "1.5 s", "0.75 s", and from a minute up
    /// "1 min" or "1 min 12 s".
    /// </summary>
    public static string Format(double ms)
    {
        var safe = double.IsFinite(ms) ? Math.Max(ms, 0.0) : 0.0;
        var hundredths = Numbers.RoundToLong(safe / 10.0);
        if (hundredths >= 6_000)
        {
            var seconds = Numbers.RoundToLong(safe / 1_000.0);
            var minutes = seconds / 60;
            var rest = seconds % 60;
            return rest == 0 ? L10n.DurationMinutes((int)minutes) : L10n.DurationMinutesSeconds((int)minutes, (int)rest);
        }
        var whole = hundredths / 100;
        var part = hundredths % 100;
        var text = part == 0
            ? whole.ToString(CultureInfo.InvariantCulture)
            : part % 10 == 0
                ? string.Create(CultureInfo.InvariantCulture, $"{whole}.{part / 10}")
                : string.Create(CultureInfo.InvariantCulture, $"{whole}.{part:00}");
        return L10n.DurationSeconds(text);
    }
}

/// <summary>Writes the user's shows to text and reads them back. Reading forgives: what cannot be read is left out.</summary>
public static class CustomShowJson
{
    public static string Encode(IEnumerable<CustomShow> shows) => HueJson.Encode(shows.Select(Map).ToList());

    /// <summary>One show in the form every app stores: id, name, and the steps with their colours.</summary>
    public static JsonMap Map(CustomShow show) => new()
    {
        ["id"] = show.Id,
        ["name"] = show.Name,
        ["steps"] = show.Steps.Select(step => new JsonMap
        {
            ["durationMs"] = step.DurationMs,
            ["fadeMs"] = step.FadeMs,
            ["colors"] = step.Colors.Select(color => new JsonMap
            {
                ["h"] = color.Hue,
                ["s"] = color.Saturation,
                ["b"] = color.Brightness,
            }).ToList(),
        }).ToList(),
    };

    public static IReadOnlyList<CustomShow> Decode(string? text)
    {
        var shows = new List<CustomShow>();
        if (string.IsNullOrWhiteSpace(text)) return shows;
        JsonDocument document;
        try
        {
            document = JsonDocument.Parse(text);
        }
        catch (JsonException)
        {
            return shows;
        }
        using (document)
        {
            if (document.RootElement.ValueKind != JsonValueKind.Array) return shows;
            foreach (var item in document.RootElement.EnumerateArray())
            {
                if (item.ValueKind != JsonValueKind.Object) continue;
                var id = JsonRead.Text(item, "id") ?? "";
                if (!id.StartsWith(CustomShow.IdPrefix, StringComparison.Ordinal) || shows.Any(show => show.Id == id)) continue;
                var steps = new List<TimelineStep>();
                foreach (var stepItem in JsonRead.Items(item, "steps"))
                {
                    if (stepItem.ValueKind != JsonValueKind.Object) continue;
                    if (JsonRead.Number(stepItem, "durationMs") is not { } duration) continue;
                    var colors = new List<StepColor>();
                    foreach (var colorItem in JsonRead.Items(stepItem, "colors"))
                    {
                        if (colorItem.ValueKind != JsonValueKind.Object) continue;
                        if (JsonRead.Number(colorItem, "h") is not { } hue) continue;
                        if (JsonRead.Number(colorItem, "s") is not { } saturation) continue;
                        if (JsonRead.Number(colorItem, "b") is not { } brightness) continue;
                        colors.Add(new StepColor(hue, saturation, brightness));
                    }
                    steps.Add(new TimelineStep(duration, JsonRead.Number(stepItem, "fadeMs") ?? 0.0, colors));
                }
                shows.Add(new CustomShow(id, JsonRead.Text(item, "name", allowEmpty: true) ?? "", steps).Sanitized());
            }
        }
        return shows;
    }
}
