namespace LightOfHuedot.Core.Tests;

public class CustomShowTests
{
    private static readonly StepColor Amber = new(0.09, 0.75, 0.9);
    private static readonly StepColor Rose = new(0.95, 0.6, 0.8);
    private static readonly StepColor Violet = new(0.74, 0.7, 0.7);

    private static TimelineStep Step(double durationMs = 4_000.0, double fadeMs = 2_000.0, params StepColor[] colors) =>
        new(durationMs, fadeMs, colors.Length == 0 ? [Amber] : colors);

    private static void Close(Rgb expected, Rgb actual)
    {
        Assert.Equal(expected.R, actual.R, 1e-9);
        Assert.Equal(expected.G, actual.G, 1e-9);
        Assert.Equal(expected.B, actual.B, 1e-9);
    }

    // region hsv

    [Fact]
    public void HsvGivesTheFamiliarColours()
    {
        Close(new Rgb(1.0, 0.0, 0.0), DotColor.Hsv(0.0, 1.0, 1.0));
        Close(new Rgb(1.0, 1.0, 0.0), DotColor.Hsv(1.0 / 6.0, 1.0, 1.0));
        Close(new Rgb(0.0, 1.0, 0.0), DotColor.Hsv(1.0 / 3.0, 1.0, 1.0));
        Close(new Rgb(0.0, 1.0, 1.0), DotColor.Hsv(0.5, 1.0, 1.0));
        Close(new Rgb(0.0, 0.0, 1.0), DotColor.Hsv(2.0 / 3.0, 1.0, 1.0));
        Close(new Rgb(1.0, 0.0, 1.0), DotColor.Hsv(5.0 / 6.0, 1.0, 1.0));
        Close(new Rgb(1.0, 1.0, 1.0), DotColor.Hsv(0.3, 0.0, 1.0));
        Close(new Rgb(0.0, 0.0, 0.0), DotColor.Hsv(0.3, 1.0, 0.0));
        Close(new Rgb(1.0, 0.5, 0.5), DotColor.Hsv(0.0, 0.5, 1.0));
        Close(new Rgb(0.5, 0.25, 0.0), DotColor.Hsv(1.0 / 12.0, 1.0, 0.5));
    }

    [Fact]
    public void HsvWrapsTheHueAndClampsTheRest()
    {
        Close(DotColor.Hsv(0.0, 1.0, 1.0), DotColor.Hsv(1.0, 1.0, 1.0));
        Close(DotColor.Hsv(0.25, 1.0, 1.0), DotColor.Hsv(1.25, 1.0, 1.0));
        Close(DotColor.Hsv(0.75, 1.0, 1.0), DotColor.Hsv(-0.25, 1.0, 1.0));
        Close(DotColor.Hsv(0.4, 1.0, 1.0), DotColor.Hsv(0.4, 3.0, 2.0));
    }

    [Fact]
    public void AStepColourKeepsItsBrightnessOutOfTheColour()
    {
        var dim = new StepColor(0.5, 1.0, 0.2);
        Close(new Rgb(0.0, 1.0, 1.0), dim.Rgb);
        Assert.True(dim.IsLit);
        Assert.False(new StepColor(0.5, 1.0, 0.0).IsLit);
    }

    // endregion

    // region durations

    [Fact]
    public void DurationsReadNaturally()
    {
        Assert.Equal("4 s", Durations.Format(4_000.0));
        Assert.Equal("0.3 s", Durations.Format(300.0));
        Assert.Equal("0.5 s", Durations.Format(500.0));
        Assert.Equal("0.75 s", Durations.Format(750.0));
        Assert.Equal("1 s", Durations.Format(1_000.0));
        Assert.Equal("1.5 s", Durations.Format(1_500.0));
        Assert.Equal("12 s", Durations.Format(12_000.0));
        Assert.Equal("45 s", Durations.Format(45_000.0));
        Assert.Equal("0 s", Durations.Format(0.0));
    }

    [Fact]
    public void FromAMinuteUpDurationsUseMinutes()
    {
        Assert.Equal("1 min", Durations.Format(60_000.0));
        Assert.Equal("1 min 12 s", Durations.Format(72_000.0));
        Assert.Equal("1 min 13 s", Durations.Format(72_500.0));
        Assert.Equal("24 min", Durations.Format(1_440_000.0));
    }

    // endregion

    // region sanitized

    [Fact]
    public void ASoundShowIsLeftAsItIs()
    {
        var show = new CustomShow("custom-a", "Evening", [Step(), Step(2_000.0, 0.0, Rose, Violet)]);
        Assert.Equal(show, show.Sanitized());
    }

    [Fact]
    public void TheNameIsTrimmedCutAndNeverBlank()
    {
        Assert.Equal("Evening", new CustomShow("custom-a", "  Evening \n", [Step()]).Sanitized().Name);
        Assert.Equal("My show", new CustomShow("custom-a", "   ", [Step()]).Sanitized().Name);
        var longName = new CustomShow("custom-a", new string('x', 50), [Step()]).Sanitized().Name;
        Assert.Equal(30, longName.Length);
    }

    [Fact]
    public void AShowAlwaysHasBetweenOneAndTwentyFourSteps()
    {
        var empty = new CustomShow("custom-a", "A", []).Sanitized();
        Assert.Equal(CustomShow.StarterSteps(), empty.Steps);

        var many = new CustomShow("custom-a", "A", Enumerable.Range(0, 40).Select(index => Step(1_000.0 + index)).ToList()).Sanitized();
        Assert.Equal(24, many.Steps.Count);
        Assert.Equal(1_000.0, many.Steps[0].DurationMs);
        Assert.Equal(1_023.0, many.Steps[^1].DurationMs);
    }

    [Fact]
    public void TimesAndColoursAreBroughtInsideTheirLimits()
    {
        var wild = new CustomShow("custom-a", "A",
        [
            new TimelineStep(10.0, 5_000.0, [new StepColor(1.4, -0.2, 7.0)]),
            new TimelineStep(900_000.0, -3.0, []),
            new TimelineStep(2_000.0, 9_000.0, Enumerable.Repeat(Amber, 9).ToList()),
            new TimelineStep(double.NaN, double.NaN, [new StepColor(double.NaN, 0.5, 0.5)]),
        ]).Sanitized();

        Assert.Equal(new TimelineStep(300.0, 300.0, [new StepColor(1.0, 0.0, 1.0)]), wild.Steps[0]);
        Assert.Equal(new TimelineStep(60_000.0, 0.0, [new StepColor(0.0, 0.0, 0.8)]), wild.Steps[1]);
        Assert.Equal(2_000.0, wild.Steps[2].FadeMs);
        Assert.Equal(6, wild.Steps[2].Colors.Count);
        Assert.Equal(new TimelineStep(300.0, 0.0, [new StepColor(0.0, 0.5, 0.5)]), wild.Steps[3]);
    }

    [Fact]
    public void ANewShowStartsWithThreeGentleSteps()
    {
        Assert.Equal(
            [
                new TimelineStep(4_000.0, 2_000.0, [new StepColor(0.09, 0.75, 0.9)]),
                new TimelineStep(4_000.0, 2_000.0, [new StepColor(0.95, 0.6, 0.8)]),
                new TimelineStep(4_000.0, 2_000.0, [new StepColor(0.74, 0.7, 0.7)]),
            ],
            CustomShow.StarterSteps());
    }

    [Fact]
    public void ANewIdIsOneOfTheUsersOwnAndNeverTheSameTwice()
    {
        var first = CustomShow.NewId();
        Assert.StartsWith("custom-", first);
        Assert.NotEqual(first, CustomShow.NewId());
    }

    // endregion

    // region toConfig

    [Fact]
    public void TheShowBecomesAConfigTheEngineCanPlay()
    {
        var show = new CustomShow("custom-a", "Evening", CustomShow.StarterSteps());
        var config = show.ToConfig();
        Assert.Equal("custom-a", config.Id);
        Assert.Equal("Evening", config.Name);
        Assert.Equal("3 steps · 12 s loop", config.Tagline);
        Assert.Equal("Your own show. Its 3 steps repeat for as long as it plays.", config.Description);
        Assert.Equal(PatternKind.Timeline, config.Pattern);
        Assert.Equal(show.Steps, config.Timeline);
        Assert.Equal([Amber.Rgb, Rose.Rgb, Violet.Rgb], config.Palette);
        Assert.Equal(Amber.Rgb, config.Base);
        Assert.True(config.IsCustom);
        Assert.False(config.Intense);
    }

    [Fact]
    public void AShowWithOneStepSaysSo()
    {
        var config = new CustomShow("custom-a", "One", [Step(4_000.0, 0.0)]).ToConfig();
        Assert.Equal("1 step · 4 s loop", config.Tagline);
        Assert.Equal("Your own show. Its one step repeats for as long as it plays.", config.Description);
        Assert.False(config.Intense, "a single step never flashes");
    }

    [Fact]
    public void TheTaglineAddsUpTheLoop()
    {
        var config = new CustomShow("custom-a", "Long", [Step(45_000.0), Step(27_000.0), Step(300.0)]).ToConfig();
        Assert.Equal("3 steps · 1 min 12 s loop", config.Tagline);
    }

    [Fact]
    public void ThePaletteIsTheLitColoursInOrderWithoutRepeatsAndAtMostSix()
    {
        var off = new StepColor(0.3, 1.0, 0.0);
        var dimAmber = Amber with { Brightness = 0.2 };
        var mixed = new CustomShow("custom-a", "Mixed",
            [Step(4_000.0, 0.0, off, Rose), Step(4_000.0, 0.0, Amber, Rose, dimAmber)]).ToConfig();
        Assert.Equal([Rose.Rgb, Amber.Rgb], mixed.Palette);

        var six = Enumerable.Range(0, 6).Select(index => new StepColor(index / 10.0, 1.0, 1.0)).ToArray();
        var many = new CustomShow("custom-a", "Many", [Step(4_000.0, 0.0, six), Step(4_000.0, 0.0, Violet, Rose)]).ToConfig();
        Assert.Equal(6, many.Palette.Count);
        Assert.Equal(DotColor.Hsv(0.5, 1.0, 1.0), many.Palette[^1]);

        var dark = new CustomShow("custom-a", "Dark", [Step(4_000.0, 0.0, off)]).ToConfig();
        Assert.Equal([Rgb.White], dark.Palette);
        Assert.Equal(Rgb.White, dark.Base);
    }

    [Fact]
    public void OnlyQuickJumpsCountAsFlashes()
    {
        static bool Intense(params TimelineStep[] steps) => new CustomShow("custom-a", "A", steps).ToConfig().Intense;

        Assert.True(Intense(Step(500.0, 0.0), Step(500.0, 0.0, Rose)));
        Assert.True(Intense(Step(4_000.0, 2_000.0), Step(999.0, 149.0, Rose)));
        Assert.False(Intense(Step(1_000.0, 0.0), Step(1_000.0, 0.0, Rose)), "a jump that is held for a second");
        Assert.False(Intense(Step(500.0, 150.0), Step(500.0, 150.0, Rose)), "a quick step that glides");
        Assert.False(Intense(Step(500.0, 0.0)), "one step alone");
    }

    [Fact]
    public void BuiltInShowsAreNotCustom()
    {
        Assert.DoesNotContain(ShowCatalog.All, show => show.IsCustom);
    }

    // endregion

    // region editing

    [Fact]
    public void StepsCanBeChangedCopiedMovedAndRemoved()
    {
        var a = Step(1_000.0);
        var b = Step(2_000.0);
        var c = Step(3_000.0);
        var show = new CustomShow("custom-a", "A", [a, b, c]);

        Assert.Equal([a, c, c], show.WithStep(1, c).Steps);
        Assert.Equal([a, b, b, c], show.DuplicatingStep(1).Steps);
        Assert.Equal([a, b, c, a], show.AppendingCopyOfStep(0).Steps);
        Assert.Equal([b, a, c], show.MovingStep(1, -1).Steps);
        Assert.Equal([a, c, b], show.MovingStep(1, 1).Steps);
        Assert.Equal([a, c], show.RemovingStep(1).Steps);
    }

    [Fact]
    public void EditsThatCannotBeDoneLeaveTheShowAlone()
    {
        var show = new CustomShow("custom-a", "A", [Step(1_000.0), Step(2_000.0)]);
        Assert.Same(show, show.WithStep(5, Step()));
        Assert.Same(show, show.MovingStep(0, -1));
        Assert.Same(show, show.MovingStep(1, 1));
        Assert.Same(show, show.RemovingStep(9));

        var single = new CustomShow("custom-a", "A", [Step()]);
        Assert.Same(single, single.RemovingStep(0));

        var full = new CustomShow("custom-a", "A", Enumerable.Range(0, 24).Select(_ => Step()).ToList());
        Assert.Same(full, full.DuplicatingStep(3));
        Assert.Same(full, full.AppendingCopyOfStep(3));
        Assert.Same(show, show.AppendingCopyOfStep(2));
    }

    [Fact]
    public void AStepKnowsHowLongTheBridgeNeedsForIt()
    {
        var one = Step(300.0, 0.0, Amber);
        var two = Step(300.0, 0.0, Amber, Rose);
        Assert.Equal(1_000.0, one.NeededMs(count: 6, groupAvailable: true));
        Assert.Equal(750.0, one.NeededMs(count: 6, groupAvailable: false));
        Assert.Equal(125.0, one.NeededMs(count: 1, groupAvailable: true));
        Assert.Equal(750.0, two.NeededMs(count: 6, groupAvailable: true));
    }

    [Fact]
    public void TwoShowsAreTheSameShowWhenNameAndStepsAgreeAsCloselyAsALinkCarriesThem()
    {
        var show = new CustomShow("custom-a", "Evening", [Step(4_000.0, 2_000.0, new StepColor(1.0 / 12.0, 0.75, 0.9))]);
        var fromLink = new CustomShow("custom-b", "Evening", [Step(4_000.0, 2_000.0, new StepColor(0.083, 0.75, 0.9))]);
        Assert.True(show.HasSameContentAs(fromLink));
        Assert.True(fromLink.HasSameContentAs(show));

        Assert.False(show.HasSameContentAs(fromLink with { Name = "Morning" }));
        Assert.False(show.HasSameContentAs(new CustomShow("custom-c", "Evening", [Step(4_000.0, 2_000.0, new StepColor(0.09, 0.75, 0.9))])));
        Assert.False(show.HasSameContentAs(new CustomShow("custom-c", "Evening", [Step(4_001.0, 2_000.0, new StepColor(0.083, 0.75, 0.9))])));
        Assert.False(show.HasSameContentAs(new CustomShow("custom-c", "Evening", [show.Steps[0], show.Steps[0]])));
    }

    // endregion

    // region JSON

    [Fact]
    public void ShowsSurviveBeingWrittenAndReadBack()
    {
        CustomShow[] shows =
        [
            new("custom-a", "Evening \"glow\"", CustomShow.StarterSteps()),
            new("custom-b", "Chase", [Step(750.0, 0.0, Amber, Rose, Violet), Step(300.0, 150.0, Rose)]),
        ];
        Assert.Equal(shows, CustomShowJson.Decode(CustomShowJson.Encode(shows)));
        Assert.Empty(CustomShowJson.Decode(CustomShowJson.Encode([])));
    }

    [Fact]
    public void TheWrittenFormIsTheAgreedOne()
    {
        var text = CustomShowJson.Encode([new CustomShow("custom-a", "A", [Step(4_000.0, 2_000.0, new StepColor(0.5, 1.0, 0.25))])]);
        Assert.Equal(
            """[{"id":"custom-a","name":"A","steps":[{"durationMs":4000.0,"fadeMs":2000.0,"colors":[{"h":0.5,"s":1.0,"b":0.25}]}]}]""",
            text);
    }

    [Fact]
    public void ReadingForgivesWhatItCannotUse()
    {
        Assert.Empty(CustomShowJson.Decode(null));
        Assert.Empty(CustomShowJson.Decode(""));
        Assert.Empty(CustomShowJson.Decode("not json"));
        Assert.Empty(CustomShowJson.Decode("""{"id":"custom-a"}"""));

        const string text = """
            [
              7,
              {"name":"No id"},
              {"id":"aurora","name":"Not one of ours","steps":[]},
              {"id":"custom-a","name":"  Kept  ","steps":[
                "nope",
                {"fadeMs":100},
                {"durationMs":100,"fadeMs":5000,"colors":[{"h":0.5,"s":2,"b":0.5},{"h":0.1},"x"]}
              ]},
              {"id":"custom-a","name":"Same id again","steps":[]},
              {"id":"custom-b","steps":[]}
            ]
            """;
        var shows = CustomShowJson.Decode(text);
        Assert.Equal(["custom-a", "custom-b"], shows.Select(show => show.Id));

        var kept = shows[0];
        Assert.Equal("Kept", kept.Name);
        Assert.Equal([new TimelineStep(300.0, 300.0, [new StepColor(0.5, 1.0, 0.5)])], kept.Steps);

        var bare = shows[1];
        Assert.Equal("My show", bare.Name);
        Assert.Equal(CustomShow.StarterSteps(), bare.Steps);
    }

    // endregion
}
