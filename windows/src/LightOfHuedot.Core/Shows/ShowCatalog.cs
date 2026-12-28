namespace LightOfHuedot.Core;

/// <summary>The seventeen built-in shows, in the order they appear on the home screen.</summary>
public static class ShowCatalog
{
    private static readonly object Gate = new();
    private static (string Language, IReadOnlyList<ShowConfig> Shows)? s_cached;

    /// <summary>The shows, with their words in the language the app is in right now. Built once per language.</summary>
    public static IReadOnlyList<ShowConfig> All
    {
        get
        {
            var language = L10n.LanguageTag;
            lock (Gate)
            {
                if (s_cached is { } cached && cached.Language == language) return cached.Shows;
                var shows = Build();
                s_cached = (language, shows);
                return shows;
            }
        }
    }

    public static ShowConfig? ById(string id) => All.FirstOrDefault(show => show.Id == id);

    private static IReadOnlyList<Rgb> Colors(params string[] hex) => hex.Select(Rgb.Hex).ToList();

    private static IReadOnlyList<ShowConfig> Build() =>
    [
        new ShowConfig
        {
            Id = "aurora",
            Name = L10n.CatalogAuroraName,
            Tagline = L10n.CatalogAuroraTagline,
            Description = L10n.CatalogAuroraDescription,
            Pattern = PatternKind.Wave,
            Palette = Colors("#00E5A0", "#00B8D9", "#7C4DFF", "#1DE9B6", "#B388FF"),
            StepMs = 300.0,
            CycleMs = 36_000.0,
            Spread = 0.6,
            MinBrightness = 0.35,
            MaxBrightness = 0.9,
            SwellMs = 14_000.0,
        },
        new ShowConfig
        {
            Id = "sunset",
            Name = L10n.CatalogSunsetName,
            Tagline = L10n.CatalogSunsetTagline,
            Description = L10n.CatalogSunsetDescription,
            Pattern = PatternKind.Wave,
            Palette = Colors("#FFB347", "#FF7043", "#E91E63", "#8E24AA", "#FF8A65"),
            StepMs = 400.0,
            CycleMs = 80_000.0,
            Spread = 0.25,
            MinBrightness = 0.6,
            MaxBrightness = 0.85,
            SwellMs = 30_000.0,
        },
        new ShowConfig
        {
            Id = "ocean",
            Name = L10n.CatalogOceanName,
            Tagline = L10n.CatalogOceanTagline,
            Description = L10n.CatalogOceanDescription,
            Pattern = PatternKind.Wave,
            Palette = Colors("#0D47A1", "#0288D1", "#00BCD4", "#26C6DA", "#1565C0"),
            StepMs = 300.0,
            CycleMs = 28_000.0,
            Spread = 0.8,
            MinBrightness = 0.2,
            MaxBrightness = 0.9,
            SwellMs = 9_000.0,
        },
        new ShowConfig
        {
            Id = "rainbow",
            Name = L10n.CatalogRainbowName,
            Tagline = L10n.CatalogRainbowTagline,
            Description = L10n.CatalogRainbowDescription,
            Pattern = PatternKind.Wave,
            Palette = Colors("#FF0000", "#FF8000", "#FFE600", "#00D94A", "#00C8FF", "#2B50FF", "#9B30FF", "#FF2DAA"),
            StepMs = 250.0,
            CycleMs = 18_000.0,
            Spread = 1.0,
            MinBrightness = 0.85,
            MaxBrightness = 0.85,
            SwellMs = 10_000.0,
        },
        new ShowConfig
        {
            Id = "campfire",
            Name = L10n.CatalogCampfireName,
            Tagline = L10n.CatalogCampfireTagline,
            Description = L10n.CatalogCampfireDescription,
            Pattern = PatternKind.Flicker,
            Palette = Colors("#FF6A00", "#FF8C1A", "#FFB347", "#E64A19"),
            StepMs = 160.0,
            MinBrightness = 0.3,
            MaxBrightness = 0.95,
        },
        new ShowConfig
        {
            Id = "thunder",
            Name = L10n.CatalogThunderName,
            Tagline = L10n.CatalogThunderTagline,
            Description = L10n.CatalogThunderDescription,
            Pattern = PatternKind.Lightning,
            Palette = Colors("#DDE8FF", "#FFFFFF", "#C9D6FF"),
            Base = Rgb.Hex("#23305E"),
            BaseBrightness = 0.12,
            MaxBrightness = 1.0,
            Intense = true,
        },
        new ShowConfig
        {
            Id = "running-dot",
            Name = L10n.CatalogRunningDotName,
            Tagline = L10n.CatalogRunningDotTagline,
            Description = L10n.CatalogRunningDotDescription,
            Pattern = PatternKind.Chase,
            Palette = Colors("#FFFFFF", "#FFE082", "#80DEEA", "#F48FB1"),
            Base = Rgb.Hex("#1A237E"),
            BaseBrightness = 0.06,
            MaxBrightness = 1.0,
            StepMs = 340.0,
        },
        new ShowConfig
        {
            Id = "disco",
            Name = L10n.CatalogDiscoName,
            Tagline = L10n.CatalogDiscoTagline,
            Description = L10n.CatalogDiscoDescription,
            Pattern = PatternKind.Beat,
            Palette = Colors("#FF1744", "#2979FF", "#00E676", "#FFEA00", "#D500F9", "#00E5FF"),
            StepMs = 500.0,
            MinBrightness = 0.5,
            MaxBrightness = 1.0,
            Intense = true,
        },
        new ShowConfig
        {
            Id = "starlight",
            Name = L10n.CatalogStarlightName,
            Tagline = L10n.CatalogStarlightTagline,
            Description = L10n.CatalogStarlightDescription,
            Pattern = PatternKind.Sparkle,
            Palette = Colors("#FFFFFF", "#FFF3D6", "#CFE3FF"),
            Base = Rgb.Hex("#101B4D"),
            BaseBrightness = 0.08,
            MinBrightness = 0.6,
            MaxBrightness = 1.0,
            StepMs = 1_100.0,
            AttackMs = 120.0,
            DecayMs = 1_800.0,
        },
        new ShowConfig
        {
            Id = "fireworks",
            Name = L10n.CatalogFireworksName,
            Tagline = L10n.CatalogFireworksTagline,
            Description = L10n.CatalogFireworksDescription,
            Pattern = PatternKind.Sparkle,
            Palette = Colors("#FF1744", "#FFEA00", "#00E676", "#2979FF", "#D500F9", "#FF9100"),
            Base = Rgb.Hex("#0B0B2A"),
            BaseBrightness = 0.04,
            MinBrightness = 0.8,
            MaxBrightness = 1.0,
            StepMs = 500.0,
            AttackMs = 60.0,
            DecayMs = 900.0,
            Burst = true,
            Intense = true,
        },
        new ShowConfig
        {
            Id = "lava",
            Name = L10n.CatalogLavaName,
            Tagline = L10n.CatalogLavaTagline,
            Description = L10n.CatalogLavaDescription,
            Pattern = PatternKind.Lava,
            Palette = Colors("#FF3D00", "#FF6D00", "#D500F9", "#AA00FF", "#FF1744"),
            StepMs = 900.0,
            MinBrightness = 0.4,
            MaxBrightness = 0.9,
        },
        new ShowConfig
        {
            Id = "zen",
            Name = L10n.CatalogZenName,
            Tagline = L10n.CatalogZenTagline,
            Description = L10n.CatalogZenDescription,
            Pattern = PatternKind.Breathe,
            Palette = Colors("#FFD9A0", "#FFC4B0", "#E0C3FC", "#BDE0FE"),
            StepMs = 4_000.0,
            MinBrightness = 0.15,
            MaxBrightness = 0.8,
        },
        new ShowConfig
        {
            Id = "yoga",
            Name = L10n.CatalogYogaName,
            Tagline = L10n.CatalogYogaTagline,
            Description = L10n.CatalogYogaDescription,
            Pattern = PatternKind.Wave,
            Palette = Colors("#8BC6A2", "#FFC8A2", "#C3B1E1", "#7FD1C7", "#F7B5C4"),
            StepMs = 500.0,
            CycleMs = 60_000.0,
            Spread = 0.35,
            MinBrightness = 0.4,
            MaxBrightness = 0.75,
            SwellMs = 20_000.0,
        },
        new ShowConfig
        {
            Id = "meditation",
            Name = L10n.CatalogMeditationName,
            Tagline = L10n.CatalogMeditationTagline,
            Description = L10n.CatalogMeditationDescription,
            Pattern = PatternKind.Lava,
            Palette = Colors("#3D2C8D", "#5B3FA8", "#7E57C2", "#2C3E91", "#9C6ADE"),
            StepMs = 2_400.0,
            MinBrightness = 0.12,
            MaxBrightness = 0.4,
        },
        new ShowConfig
        {
            Id = "rock",
            Name = L10n.CatalogRockName,
            Tagline = L10n.CatalogRockTagline,
            Description = L10n.CatalogRockDescription,
            Pattern = PatternKind.Beat,
            Palette = Colors("#FF1A1A", "#FFFFFF", "#2962FF", "#FF8F00"),
            StepMs = 430.0,
            MinBrightness = 0.35,
            MaxBrightness = 1.0,
            Intense = true,
        },
        new ShowConfig
        {
            Id = "gratitude",
            Name = L10n.CatalogGratitudeName,
            Tagline = L10n.CatalogGratitudeTagline,
            Description = L10n.CatalogGratitudeDescription,
            Pattern = PatternKind.Sparkle,
            Palette = Colors("#FFD9A0", "#FF9E80", "#FF80AB", "#FFE082"),
            Base = Rgb.Hex("#FFB45A"),
            BaseBrightness = 0.35,
            MinBrightness = 0.6,
            MaxBrightness = 0.9,
            StepMs = 2_400.0,
            AttackMs = 1_200.0,
            DecayMs = 3_200.0,
        },
        new ShowConfig
        {
            Id = "sound",
            Name = L10n.CatalogSoundName,
            Tagline = L10n.CatalogSoundTagline,
            Description = L10n.CatalogSoundDescription,
            Pattern = PatternKind.Sound,
            Palette = Colors("#FF2D55", "#FFB300", "#00E676", "#00B8FF", "#7C4DFF", "#FF4FD8"),
            BaseBrightness = 0.08,
            MinBrightness = 0.25,
            MaxBrightness = 1.0,
            StepMs = 125.0,
            // A clap or a drum makes the lights jump, so the show carries the same notice as the flashing ones.
            Intense = true,
        },
    ];
}
