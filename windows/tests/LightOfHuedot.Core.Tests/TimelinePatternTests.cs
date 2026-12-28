namespace LightOfHuedot.Core.Tests;

public class TimelinePatternTests
{
    private static readonly StepColor Amber = new(0.09, 0.75, 0.9);
    private static readonly StepColor Rose = new(0.95, 0.6, 0.8);
    private static readonly StepColor Blue = new(0.63, 0.9, 0.5);
    private static readonly StepColor Off = new(0.0, 0.0, 0.0);

    private static ShowConfig Show(params TimelineStep[] steps) => new CustomShow("custom-test", "Test", steps).ToConfig();

    private static List<ShowFrame> Frames(ShowConfig config, int count, int steps) =>
        PatternsTests.Frames(config, count, steps, seed: 1);

    [Fact]
    public void AShowFromTheEditorPlaysWithTheTimelinePattern()
    {
        var config = Show(new TimelineStep(4_000.0, 2_000.0, [Amber]));
        Assert.Equal(PatternKind.Timeline, config.Pattern);
        Assert.IsType<TimelinePattern>(Patterns.For(config.Pattern));
    }

    [Fact]
    public void AStepWithOneColourGoesToEveryLightAtOnceWithItsFade()
    {
        var config = Show(new TimelineStep(4_000.0, 2_000.0, [Amber]), new TimelineStep(3_000.0, 500.0, [Rose]));
        var played = Frames(config, count: 5, steps: 2);
        var first = played[0];
        var second = played[1];

        Assert.NotNull(first.All);
        Assert.Empty(first.Dots);
        var opening = first.All.Value;
        Assert.Equal(Amber.Rgb, opening.State.Color);
        Assert.Equal(0.9, opening.State.Brightness);
        Assert.Equal(2_000.0, opening.TransitionMs);
        Assert.Equal(4_000.0, first.HoldMs);
        Assert.Equal(0.0, first.MinHoldMs);

        Assert.Equal(Rose.Rgb, second.All?.State.Color);
        Assert.Equal(500.0, second.All?.TransitionMs);
        Assert.Equal(3_000.0, second.HoldMs);
    }

    [Fact]
    public void AColourThatIsAlreadyShowingSendsNothing()
    {
        var config = Show(new TimelineStep(4_000.0, 2_000.0, [Amber]));
        var played = Frames(config, count: 3, steps: 3);
        Assert.NotNull(played[0].All);
        foreach (var again in played.Skip(1))
        {
            Assert.Null(again.All);
            Assert.Empty(again.Dots);
            Assert.Equal(4_000.0, again.HoldMs);
        }
    }

    [Fact]
    public void ARefreshSendsEveryLightAgain()
    {
        var one = Show(new TimelineStep(4_000.0, 2_000.0, [Amber]));
        var several = Show(new TimelineStep(4_000.0, 2_000.0, [Amber, Blue]));
        foreach (var config in new[] { one, several })
        {
            var pattern = Patterns.For(config.Pattern);
            var context = new PatternContext(3, config, new Random(1));
            var first = pattern.Next(context);
            context.Step += 1;
            var quiet = pattern.Next(context);
            context.Step += 1;
            context.Refresh = true;
            var again = pattern.Next(context);
            context.Step += 1;
            context.Refresh = false;
            var quietAgain = pattern.Next(context);

            Assert.True(quiet.All is null && quiet.Dots.Count == 0);
            Assert.Equal(first.All, again.All);
            Assert.Equal(first.Dots.ToList(), again.Dots.ToList());
            Assert.True(quietAgain.All is null && quietAgain.Dots.Count == 0);
        }
    }

    [Fact]
    public void SeveralColoursRepeatAlongTheLightsAndOnlyChangedLightsAreSent()
    {
        var config = Show(new TimelineStep(2_000.0, 1_000.0, [Amber, Blue]), new TimelineStep(2_000.0, 400.0, [Amber, Rose]));
        var played = Frames(config, count: 5, steps: 3);
        var first = played[0];
        var second = played[1];
        var third = played[2];

        Assert.Null(first.All);
        Assert.Equal([0, 1, 2, 3, 4], first.Dots.Keys);
        Assert.Equal(Amber.Rgb, first.Dots[0].State.Color);
        Assert.Equal(Blue.Rgb, first.Dots[1].State.Color);
        Assert.Equal(0.5, first.Dots[1].State.Brightness);
        Assert.Equal(Amber.Rgb, first.Dots[4].State.Color);
        Assert.All(first.Dots.Values, command => Assert.Equal(1_000.0, command.TransitionMs));

        // Only the lights that were blue change; the amber ones are left alone.
        Assert.Equal([1, 3], second.Dots.Keys);
        Assert.Equal(Rose.Rgb, second.Dots[1].State.Color);
        Assert.Equal(400.0, second.Dots[3].TransitionMs);

        // Back at the first step: the same two lights return to blue.
        Assert.Equal([1, 3], third.Dots.Keys);
        Assert.Equal(Blue.Rgb, third.Dots[3].State.Color);
    }

    [Fact]
    public void GoingFromSeveralColoursToOneStillReachesEveryLight()
    {
        var config = Show(new TimelineStep(2_000.0, 1_000.0, [Amber, Blue]), new TimelineStep(2_000.0, 1_000.0, [Amber]));
        var played = Frames(config, count: 4, steps: 3);
        Assert.Equal(Amber.Rgb, played[1].All?.State.Color);
        Assert.Equal([1, 3], played[2].Dots.Keys);
    }

    [Fact]
    public void AStepThatJumpsIsHeldLongEnoughNotToStrobe()
    {
        var config = Show(
            new TimelineStep(300.0, 0.0, [Amber]),
            new TimelineStep(300.0, 149.0, [Off]),
            new TimelineStep(300.0, 150.0, [Rose]));
        var played = Frames(config, count: 2, steps: 3);
        Assert.Equal(350.0, TimelinePattern.MinHoldMs);
        Assert.Equal(350.0, played[0].MinHoldMs);
        Assert.Equal(350.0, played[1].MinHoldMs);
        Assert.Equal(0.0, played[2].MinHoldMs);
        Assert.Equal(0.0, played[1].All?.State.Brightness);
    }

    [Fact]
    public void TheShowStartsAgainAfterItsLastStep()
    {
        var config = Show(
            new TimelineStep(1_000.0, 500.0, [Amber]),
            new TimelineStep(2_000.0, 500.0, [Rose]),
            new TimelineStep(3_000.0, 500.0, [Blue]));
        var played = Frames(config, count: 2, steps: 7);
        Assert.Equal([1_000.0, 2_000.0, 3_000.0, 1_000.0, 2_000.0, 3_000.0, 1_000.0], played.Select(frame => frame.HoldMs));
        Assert.Equal(Amber.Rgb, played[3].All?.State.Color);
        Assert.Equal(Amber.Rgb, played[6].All?.State.Color);
    }

    [Fact]
    public void FramesStayWithinTheLightsThereAre()
    {
        var config = Show(new TimelineStep(1_000.0, 0.0, [Amber, Rose, Blue, Off, Amber, Rose]));
        foreach (var count in new[] { 1, 2, 5, 12 })
        {
            var first = Assert.Single(Frames(config, count, steps: 1));
            Assert.Equal(Enumerable.Range(0, count), first.Dots.Keys);
            foreach (var command in first.Dots.Values)
            {
                Assert.True(command.State.Brightness is >= 0.0 and <= 1.0);
                Assert.True(command.TransitionMs >= 0.0);
            }
        }
    }

    [Fact]
    public void AShowWithoutStepsStillGivesTheEngineSomethingToHold()
    {
        var empty = new ShowConfig
        {
            Id = "custom-empty",
            Name = "Empty",
            Tagline = "",
            Description = "",
            Pattern = PatternKind.Timeline,
            Palette = [Rgb.White],
            Base = Rgb.White,
        };
        var frame = Assert.Single(Frames(empty, count: 3, steps: 1));
        Assert.Equal(1_000.0, frame.HoldMs);
        Assert.Equal(0.5, frame.All?.State.Brightness);
        Assert.Equal(800.0, frame.All?.TransitionMs);
    }
}
