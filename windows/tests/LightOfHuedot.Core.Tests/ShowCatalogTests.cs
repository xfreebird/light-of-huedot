namespace LightOfHuedot.Core.Tests;

public class ShowCatalogTests
{
    private static ShowConfig Show(string id) => ShowCatalog.ById(id)!;

    private static List<Rgb> Colours(params string[] hex) => hex.Select(Rgb.Hex).ToList();

    [Fact]
    public void ThereAreExactlySeventeenShowsInTheAgreedOrder()
    {
        Assert.Equal(
            [
                "aurora", "sunset", "ocean", "rainbow", "campfire", "thunder",
                "running-dot", "disco", "starlight", "fireworks", "lava", "zen",
                "yoga", "meditation", "rock", "gratitude", "sound",
            ],
            ShowCatalog.All.Select(show => show.Id));
    }

    [Fact]
    public void IdsAndNamesAreUnique()
    {
        Assert.Equal(17, ShowCatalog.All.Select(show => show.Id).Distinct().Count());
        Assert.Equal(17, ShowCatalog.All.Select(show => show.Name).Distinct().Count());
        Assert.DoesNotContain(ShowCatalog.All, show => show.IsCustom);
    }

    [Fact]
    public void EveryShowIsFullyDescribed()
    {
        foreach (var show in ShowCatalog.All)
        {
            Assert.False(string.IsNullOrWhiteSpace(show.Name), show.Id);
            Assert.False(string.IsNullOrWhiteSpace(show.Tagline), show.Id);
            Assert.False(string.IsNullOrWhiteSpace(show.Description), show.Id);
            Assert.True(show.Palette.Count > 0, show.Id);
            Assert.True(show.StepMs > 0, show.Id);
            Assert.True(show.MinBrightness is >= 0.0 and <= 1.0, show.Id);
            Assert.True(show.MaxBrightness is >= 0.0 and <= 1.0, show.Id);
            Assert.True(show.MinBrightness <= show.MaxBrightness, show.Id);
            Assert.True(show.BaseBrightness is >= 0.0 and <= 1.0, show.Id);
        }
    }

    [Fact]
    public void PatternsAreAssignedAsAgreed()
    {
        var expected = new Dictionary<string, PatternKind>
        {
            ["aurora"] = PatternKind.Wave,
            ["sunset"] = PatternKind.Wave,
            ["ocean"] = PatternKind.Wave,
            ["rainbow"] = PatternKind.Wave,
            ["campfire"] = PatternKind.Flicker,
            ["thunder"] = PatternKind.Lightning,
            ["running-dot"] = PatternKind.Chase,
            ["disco"] = PatternKind.Beat,
            ["starlight"] = PatternKind.Sparkle,
            ["fireworks"] = PatternKind.Sparkle,
            ["lava"] = PatternKind.Lava,
            ["zen"] = PatternKind.Breathe,
            ["yoga"] = PatternKind.Wave,
            ["meditation"] = PatternKind.Lava,
            ["rock"] = PatternKind.Beat,
            ["gratitude"] = PatternKind.Sparkle,
            ["sound"] = PatternKind.Sound,
        };
        Assert.Equal(expected, ShowCatalog.All.ToDictionary(show => show.Id, show => show.Pattern));
        // Every pattern is used by a built-in show, except the one that plays the user's own shows.
        Assert.Equal(
            Enum.GetValues<PatternKind>().Where(kind => kind != PatternKind.Timeline).Order(),
            ShowCatalog.All.Select(show => show.Pattern).Distinct().Order());
    }

    [Fact]
    public void OnlyLiveSoundListens()
    {
        Assert.Equal(["sound"], ShowCatalog.All.Where(show => show.Listens).Select(show => show.Id));
    }

    [Fact]
    public void OnlyTheFlashingShowsAreMarkedIntense()
    {
        Assert.Equal(
            new[] { "thunder", "disco", "fireworks", "rock", "sound" }.Order(),
            ShowCatalog.All.Where(show => show.Intense).Select(show => show.Id).Order());
    }

    [Fact]
    public void AFewNumbersThatAllAppsMustShare()
    {
        var aurora = Show("aurora");
        Assert.Equal(300.0, aurora.StepMs);
        Assert.Equal(36_000.0, aurora.CycleMs);
        Assert.Equal(0.6, aurora.Spread);
        Assert.Equal(14_000.0, aurora.SwellMs);
        Assert.Equal(Rgb.Hex("#00E5A0"), aurora.Palette[0]);

        var thunder = Show("thunder");
        Assert.Equal(Rgb.Hex("#23305E"), thunder.Base);
        Assert.Equal(0.12, thunder.BaseBrightness);

        var fireworks = Show("fireworks");
        Assert.True(fireworks.Burst);
        Assert.Equal(60.0, fireworks.AttackMs);
        Assert.Equal(900.0, fireworks.DecayMs);

        var zen = Show("zen");
        Assert.Equal(4_000.0, zen.StepMs);
        Assert.Equal(0.15, zen.MinBrightness);
        Assert.Equal(0.8, zen.MaxBrightness);
    }

    [Fact]
    public void TheFourNewerShowsHaveTheAgreedNumbers()
    {
        var yoga = Show("yoga");
        Assert.Equal("Yoga", yoga.Name);
        Assert.Equal("Soft colours for the mat", yoga.Tagline);
        Assert.Equal(Colours("#8BC6A2", "#FFC8A2", "#C3B1E1", "#7FD1C7", "#F7B5C4"), yoga.Palette);
        Assert.Equal(0.4, yoga.MinBrightness);
        Assert.Equal(0.75, yoga.MaxBrightness);
        Assert.Equal(500.0, yoga.StepMs);
        Assert.Equal(60_000.0, yoga.CycleMs);
        Assert.Equal(0.35, yoga.Spread);
        Assert.Equal(20_000.0, yoga.SwellMs);

        var meditation = Show("meditation");
        Assert.Equal("Meditation", meditation.Name);
        Assert.Equal("Still, deep and dim", meditation.Tagline);
        Assert.Equal(Colours("#3D2C8D", "#5B3FA8", "#7E57C2", "#2C3E91", "#9C6ADE"), meditation.Palette);
        Assert.Equal(0.12, meditation.MinBrightness);
        Assert.Equal(0.4, meditation.MaxBrightness);
        Assert.Equal(2_400.0, meditation.StepMs);

        var rock = Show("rock");
        Assert.Equal("Rock", rock.Name);
        Assert.Equal("Loud lights, hard beat", rock.Tagline);
        Assert.Equal(Colours("#FF1A1A", "#FFFFFF", "#2962FF", "#FF8F00"), rock.Palette);
        Assert.Equal(0.35, rock.MinBrightness);
        Assert.Equal(1.0, rock.MaxBrightness);
        Assert.Equal(430.0, rock.StepMs);
        Assert.True(rock.Intense);

        var gratitude = Show("gratitude");
        Assert.Equal("Gratitude", gratitude.Name);
        Assert.Equal("A warm, golden glow", gratitude.Tagline);
        Assert.Equal(Colours("#FFD9A0", "#FF9E80", "#FF80AB", "#FFE082"), gratitude.Palette);
        Assert.Equal(Rgb.Hex("#FFB45A"), gratitude.Base);
        Assert.Equal(0.35, gratitude.BaseBrightness);
        Assert.Equal(0.6, gratitude.MinBrightness);
        Assert.Equal(0.9, gratitude.MaxBrightness);
        Assert.Equal(2_400.0, gratitude.StepMs);
        Assert.Equal(1_200.0, gratitude.AttackMs);
        Assert.Equal(3_200.0, gratitude.DecayMs);
        Assert.False(gratitude.Burst);
        Assert.False(gratitude.Intense);
    }

    /// <summary>The numbers of every show, read from the Android catalog in this repository: the two must not drift apart.</summary>
    [Fact]
    public void EveryNumberIsTheOneTheAndroidAppHas()
    {
        var kotlin = Repo.Read("android", "app", "src", "main", "java", "com", "lightofdot", "app", "shows", "ShowCatalog.kt");
        var blocks = System.Text.RegularExpressions.Regex.Matches(
            kotlin, @"ShowConfig\((.*?)\n        \),", System.Text.RegularExpressions.RegexOptions.Singleline);
        Assert.Equal(ShowCatalog.All.Count, blocks.Count);
        foreach (System.Text.RegularExpressions.Match block in blocks)
        {
            var text = block.Groups[1].Value + "\n";
            string? Value(string name) =>
                System.Text.RegularExpressions.Regex.Match(text, $@"\b{name} = ([^\n]*?),?\n") is { Success: true } found
                    ? found.Groups[1].Value
                    : null;
            double Number(string name, double fallback) =>
                Value(name) is { } value ? double.Parse(value.Replace("_", ""), System.Globalization.CultureInfo.InvariantCulture) : fallback;

            var id = Value("id")!.Trim('"');
            var show = Show(id);
            var hex = System.Text.RegularExpressions.Regex.Match(text, @"palette = colors\((.*?)\)", System.Text.RegularExpressions.RegexOptions.Singleline)
                .Groups[1].Value;
            var palette = System.Text.RegularExpressions.Regex.Matches(hex, "#[0-9A-Fa-f]{6}").Select(match => Rgb.Hex(match.Value)).ToList();
            Assert.True(palette.SequenceEqual(show.Palette), $"{id}: palette");
            Assert.True(string.Equals(Value("pattern")!.Split('.')[1], show.Pattern.ToString(), StringComparison.OrdinalIgnoreCase), $"{id}: pattern");
            Assert.True(Number("stepMs", 400.0) == show.StepMs, $"{id}: stepMs");
            Assert.True(Number("cycleMs", 30_000.0) == show.CycleMs, $"{id}: cycleMs");
            Assert.True(Number("spread", 0.5) == show.Spread, $"{id}: spread");
            Assert.True(Number("swellMs", 10_000.0) == show.SwellMs, $"{id}: swellMs");
            Assert.True(Number("baseBrightness", 0.05) == show.BaseBrightness, $"{id}: baseBrightness");
            Assert.True(Number("minBrightness", 0.5) == show.MinBrightness, $"{id}: minBrightness");
            Assert.True(Number("maxBrightness", 1.0) == show.MaxBrightness, $"{id}: maxBrightness");
            Assert.True(Number("attackMs", 100.0) == show.AttackMs, $"{id}: attackMs");
            Assert.True(Number("decayMs", 1_200.0) == show.DecayMs, $"{id}: decayMs");
            Assert.True((Value("burst") == "true") == show.Burst, $"{id}: burst");
            Assert.True((Value("intense") == "true") == show.Intense, $"{id}: intense");
            var baseColour = Value("base") is { } written ? Rgb.Hex(written.Split('"')[1]) : Rgb.Black;
            Assert.True(baseColour == show.Base, $"{id}: base");
        }
    }

    [Fact]
    public void EveryBuiltInShowHasAnIllustrationThatCanBeDrawn()
    {
        foreach (var show in ShowCatalog.All)
        {
            var shapes = IllustrationData.ShapesFor(show.Id);
            Assert.True(shapes.Count > 0, $"{show.Id} has no illustration");
            foreach (var shape in shapes)
            {
                Assert.True(VectorPath.Parse(shape.Path).Count >= 2, $"{show.Id}: {shape.Path}");
                Assert.True(shape.Fill is not null || shape.Stroke is not null, $"{show.Id}: a shape is neither filled nor stroked");
            }
        }
    }

    [Fact]
    public void TheUsersOwnShowsGetAnIllustrationToo()
    {
        var shapes = IllustrationData.ShapesFor("custom-1234");
        Assert.NotEmpty(shapes);
        Assert.All(shapes, shape => Assert.True(VectorPath.Parse(shape.Path).Count >= 2));
    }

    [Fact]
    public void ShowsAreFoundById()
    {
        Assert.NotNull(ShowCatalog.ById("running-dot"));
        Assert.Null(ShowCatalog.ById("nope"));
    }
}
