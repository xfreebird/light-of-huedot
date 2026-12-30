namespace LightOfHuedot.Core;

/// <summary>A colour as the bridge is given it: hue 0…360, saturation 0…1, brightness 0…1.</summary>
public readonly record struct BridgeColour(double Hue, double Saturation, double Brightness)
{
    /// <summary>The colour at full strength; the brightness travels separately, as it does to the lamps.</summary>
    public Rgb Rgb => DotColor.Hsv(Hue / 360.0, Saturation, 1.0);
}

/// <summary>
/// What the bridge is given for a show, so that it can carry the show on by itself (spec/on-the-bridge.md,
/// section 3): the show's colours, nine at most, and a pace from 0.05 to 1. On the bridge a show is its
/// colours, drifting at its pace, at one brightness.
/// </summary>
public sealed record BridgeShow(double Speed, IReadOnlyList<BridgeColour> Colours)
{
    public const int MostColours = 9;
    public const double SlowestSpeed = 0.05;
    public const double FullSpeed = 1.0;

    /// <summary>The mean brightness of the colours: the one brightness the lights drift at.</summary>
    public double MeanBrightness => Colours.Count == 0 ? 0.5 : Colours.Average(colour => colour.Brightness);

    /// <summary>
    /// The <c>speed</c> of the scene; <see cref="Speed"/> is the show's pace. Lights that drift at less than about
    /// 0.65 seem to stand still, so the paces are spread over what is left: a calm show still moves slower than a
    /// lively one.
    /// </summary>
    public double SceneSpeed => Rounded(0.65 + 0.35 * Math.Pow(Math.Clamp(Speed, SlowestSpeed, FullSpeed), 1.5), 3);

    /// <summary>
    /// What the bridge is given for a show: for a built-in show what the catalogue says, for one made in the
    /// editor what its steps give. Null for a show that follows sound, which cannot be carried on.
    /// </summary>
    public static BridgeShow? Of(ShowConfig config)
    {
        if (config.Listens) return null;
        if (BuiltIn.TryGetValue(config.Id, out var listed) && !config.IsCustom) return listed;
        return config.Timeline.Count > 0 ? new BridgeShow(SpeedOf(config.Timeline), ColoursOf(config.Timeline)) : null;
    }

    /// <summary>
    /// The same with the show's own settings: its speed setting multiplies the speed, which stays between
    /// 0.05 and 1, and its brightness setting multiplies every brightness.
    /// </summary>
    public BridgeShow Tuned(ShowTuning tuning) => new(
        Rounded(Math.Clamp(Speed * tuning.Speed, SlowestSpeed, FullSpeed), 3),
        Colours.Select(colour => colour with { Brightness = Math.Clamp(colour.Brightness * tuning.Brightness, 0.0, 1.0) }).ToList());

    /// <summary>
    /// The colours of a show's steps in the order they first appear. A colour counts as the same when hue,
    /// saturation and brightness all round to the same hundredth; a light that is off in a step adds none.
    /// More than nine become nine, evenly spread over the list, the first and the last included.
    /// </summary>
    public static IReadOnlyList<BridgeColour> ColoursOf(IEnumerable<TimelineStep> steps)
    {
        var seen = new HashSet<(long, long, long)>();
        var found = new List<BridgeColour>();
        foreach (var step in steps)
        {
            foreach (var colour in step.Colors)
            {
                var (hue, saturation, brightness) = (Unit(colour.Hue), Unit(colour.Saturation), Unit(colour.Brightness));
                if (brightness <= 0.001) continue;
                if (!seen.Add((Hundredth(hue), Hundredth(saturation), Hundredth(brightness)))) continue;
                found.Add(new BridgeColour(Rounded(hue * 360.0, 1), Rounded(saturation, 3), Rounded(brightness, 3)));
            }
        }
        if (found.Count == 0) return [new BridgeColour(0.0, 0.0, 0.5)];
        if (found.Count <= MostColours) return found;
        var last = found.Count - 1;
        return Enumerable.Range(0, MostColours)
            .Select(index => found[(int)Math.Floor(index * last / (double)(MostColours - 1) + 0.5)])
            .ToList();
    }

    /// <summary>
    /// The pace from the mean length of a step, <c>s</c> seconds: <c>clamp(1 − log2(s) / 5, 0.05, 1)</c>,
    /// times the show's own speed setting, kept between 0.05 and 1.
    /// </summary>
    public static double SpeedOf(IReadOnlyList<TimelineStep> steps, double setting = 1.0)
    {
        if (steps.Count == 0) return FullSpeed;
        var mean = steps.Sum(step => step.DurationMs) / steps.Count / 1000.0;
        var speed = mean <= 0.0 ? FullSpeed : Math.Clamp(1.0 - Math.Log2(mean) / 5.0, SlowestSpeed, FullSpeed);
        return Rounded(Math.Clamp(speed * setting, SlowestSpeed, FullSpeed), 3);
    }

    private static double Unit(double value) => double.IsFinite(value) ? Math.Clamp(value, 0.0, 1.0) : 0.0;

    /// <summary>Rounds half up, the same in every language.</summary>
    private static long Hundredth(double value) => (long)Math.Floor(value * 100.0 + 0.5);

    private static double Rounded(double value, int digits) => Math.Round(value, digits, MidpointRounding.ToEven);

    /// <summary>The built-in shows, as spec/bridge-shows.json has them; a test holds the two together. Live Sound has none.</summary>
    public static readonly IReadOnlyDictionary<string, BridgeShow> BuiltIn = new Dictionary<string, BridgeShow>(StringComparer.Ordinal)
    {
        ["aurora"] = new(0.25, [new(161.9, 1.0, 0.76), new(189.1, 1.0, 0.72), new(255.8, 0.698, 0.85), new(165.0, 0.876, 0.78), new(261.7, 0.467, 0.85)]),
        ["sunset"] = new(0.2, [new(35.2, 0.722, 0.9), new(14.4, 0.737, 0.9), new(339.6, 0.871, 0.82), new(287.5, 0.788, 0.6), new(14.4, 0.604, 0.9)]),
        ["ocean"] = new(0.3, [new(216.5, 0.919, 0.54), new(201.2, 0.99, 0.7), new(186.8, 1.0, 0.71), new(186.7, 0.826, 0.73), new(211.9, 0.891, 0.64)]),
        ["rainbow"] = new(0.45, [new(0.0, 1.0, 1.0), new(30.1, 1.0, 1.0), new(54.1, 1.0, 1.0), new(140.5, 1.0, 0.85), new(192.9, 1.0, 1.0), new(229.5, 0.831, 1.0), new(271.0, 0.812, 1.0), new(324.3, 0.824, 1.0)]),
        ["campfire"] = new(0.7, [new(24.9, 1.0, 0.85), new(29.9, 0.898, 0.7), new(35.2, 0.722, 0.55), new(14.3, 0.891, 0.9)]),
        ["thunder"] = new(0.35, [new(234.6, 0.794, 0.3), new(232.7, 0.728, 0.38), new(231.9, 0.698, 0.45), new(211.9, 0.891, 0.35), new(220.6, 0.133, 0.6)]),
        ["running-dot"] = new(0.6, [new(0.0, 0.0, 0.7), new(45.1, 0.49, 0.7), new(186.8, 0.453, 0.64), new(339.8, 0.414, 0.67)]),
        ["disco"] = new(1.0, [new(348.4, 0.91, 1.0), new(217.6, 0.839, 1.0), new(150.8, 1.0, 0.9), new(55.1, 1.0, 1.0), new(291.3, 1.0, 0.98), new(186.1, 1.0, 1.0)]),
        ["starlight"] = new(0.4, [new(0.0, 0.0, 0.35), new(42.4, 0.161, 0.5), new(215.0, 0.188, 0.25)]),
        ["fireworks"] = new(0.85, [new(348.4, 0.91, 0.9), new(55.1, 1.0, 0.9), new(150.8, 1.0, 0.81), new(217.6, 0.839, 0.9), new(291.3, 1.0, 0.88), new(34.1, 1.0, 0.9)]),
        ["lava"] = new(0.15, [new(14.4, 1.0, 0.85), new(25.6, 1.0, 0.85), new(291.3, 1.0, 0.83), new(280.0, 1.0, 0.85), new(348.4, 0.91, 0.85)]),
        ["zen"] = new(0.1, [new(36.0, 0.373, 0.6), new(15.2, 0.31, 0.6), new(270.5, 0.226, 0.59), new(207.7, 0.256, 0.6)]),
        ["yoga"] = new(0.12, [new(143.4, 0.298, 0.54), new(24.5, 0.365, 0.7), new(262.5, 0.213, 0.62), new(172.7, 0.392, 0.57), new(346.4, 0.267, 0.68)]),
        ["meditation"] = new(0.08, [new(250.5, 0.688, 0.25), new(256.0, 0.625, 0.3), new(261.9, 0.552, 0.34), new(229.3, 0.697, 0.26), new(265.9, 0.523, 0.39)]),
        ["rock"] = new(0.9, [new(0.0, 0.898, 1.0), new(0.0, 0.0, 1.0), new(224.0, 0.839, 1.0), new(33.6, 1.0, 1.0)]),
        ["gratitude"] = new(0.15, [new(36.0, 0.373, 0.75), new(14.2, 0.498, 0.75), new(339.7, 0.498, 0.75), new(45.1, 0.49, 0.75)]),
    };
}
