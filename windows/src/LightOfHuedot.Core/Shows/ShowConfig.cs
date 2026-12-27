namespace LightOfHuedot.Core;

/// <summary>
/// The algorithms a show can be built from. The built-in shows are configurations of the first eight and of
/// <see cref="Sound"/>, which follows what the microphone hears; <see cref="Timeline"/> plays the steps of a
/// show the user made in the editor.
/// </summary>
public enum PatternKind { Wave, Flicker, Lightning, Chase, Beat, Sparkle, Lava, Breathe, Timeline, Sound }

/// <summary>
/// One light show: a pattern plus the numbers that shape it. All times are show-time milliseconds at
/// speed 1×; brightness values are 0..1.
/// </summary>
public sealed record ShowConfig
{
    public required string Id { get; init; }
    public required string Name { get; init; }
    public required string Tagline { get; init; }
    public required string Description { get; init; }
    public required PatternKind Pattern { get; init; }
    public required IReadOnlyList<Rgb> Palette { get; init; }

    /// <summary>Resting colour of the room for patterns that light single dots (chase, sparkle, lightning).</summary>
    public Rgb Base { get; init; } = Rgb.Black;
    public double BaseBrightness { get; init; } = 0.05;
    public double MinBrightness { get; init; } = 0.5;
    public double MaxBrightness { get; init; } = 1.0;

    /// <summary>Time between steps; for breathe, the length of one inhale.</summary>
    public double StepMs { get; init; } = 400.0;

    /// <summary>Wave: time for the palette to travel once through a dot.</summary>
    public double CycleMs { get; init; } = 30_000.0;

    /// <summary>Wave: how much of the palette is spread across the dots at one moment (1 = all of it).</summary>
    public double Spread { get; init; } = 0.5;

    /// <summary>Wave: period of the brightness swell.</summary>
    public double SwellMs { get; init; } = 10_000.0;

    /// <summary>Sparkle: fade-in and fade-out times of one sparkle.</summary>
    public double AttackMs { get; init; } = 100.0;
    public double DecayMs { get; init; } = 1_200.0;

    /// <summary>Sparkle: sometimes light two neighbouring dots at once.</summary>
    public bool Burst { get; init; }

    /// <summary>The show has abrupt flashes; the app says so before it is played.</summary>
    public bool Intense { get; init; }

    /// <summary>Timeline: the steps of a show made in the editor, played in order and repeated.</summary>
    public IReadOnlyList<TimelineStep> Timeline { get; init; } = [];

    /// <summary>True for a show the user made, false for a built-in one.</summary>
    public bool IsCustom => Id.StartsWith(CustomShow.IdPrefix, StringComparison.Ordinal);

    /// <summary>True for a show that follows what the microphone hears, so it can only play while the app is on screen.</summary>
    public bool Listens => Pattern == PatternKind.Sound;
}

/// <summary>What the user can adjust per show.</summary>
public sealed record ShowTuning(double Speed = ShowTuning.DefaultSpeed, double Brightness = ShowTuning.DefaultBrightness)
{
    public const double MinSpeed = 0.25;
    public const double MaxSpeed = 2.0;
    public const double DefaultSpeed = 1.0;
    public const double MinBrightness = 0.1;
    public const double MaxBrightness = 1.0;
    public const double DefaultBrightness = 1.0;
}
