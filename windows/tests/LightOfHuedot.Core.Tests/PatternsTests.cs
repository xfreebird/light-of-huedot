namespace LightOfHuedot.Core.Tests;

public class PatternsTests
{
    /// <summary>Plays a pattern the way the engine does, without the waiting.</summary>
    internal static List<ShowFrame> Frames(ShowConfig config, int count, int steps = 200, int seed = 42)
    {
        var pattern = Patterns.For(config.Pattern);
        var context = new PatternContext(count, config, new Random(seed));
        var frames = new List<ShowFrame>();
        for (var step = 0; step < steps; step++)
        {
            var frame = pattern.Next(context);
            frames.Add(frame);
            context.Step += 1;
            context.ElapsedMs += frame.HoldMs;
        }
        return frames;
    }

    private static ShowConfig Show(string id) => ShowCatalog.ById(id)!;

    private static List<DotCommand> Commands(ShowFrame frame)
    {
        var commands = frame.Dots.Values.ToList();
        if (frame.All is { } all) commands.Add(all);
        return commands;
    }

    private static bool Within(double value, double low, double high) => value >= low && value <= high;

    [Fact]
    public void EveryShowProducesValidFramesForAnyNumberOfLights()
    {
        foreach (var config in ShowCatalog.All)
        {
            foreach (var count in new[] { 1, 2, 5, 12 })
            {
                var where = $"{config.Id} with {count} lights";
                foreach (var frame in Frames(config, count))
                {
                    Assert.True(frame.HoldMs > 0, where);
                    Assert.True(frame.MinHoldMs >= 0, where);
                    Assert.True(frame.All is not null || frame.Dots.Count > 0, where);
                    Assert.True(frame.Dots.Keys.All(index => index >= 0 && index < count), where);
                    foreach (var command in Commands(frame))
                    {
                        Assert.True(command.TransitionMs >= 0, where);
                        Assert.True(Within(command.State.Brightness, 0.0, 1.0), where);
                        Assert.True(Within(command.State.Color.R, 0.0, 1.0), where);
                        Assert.True(Within(command.State.Color.G, 0.0, 1.0), where);
                        Assert.True(Within(command.State.Color.B, 0.0, 1.0), where);
                    }
                }
            }
        }
    }

    [Fact]
    public void EveryShowOpensByAddressingAllLightsAtOnce()
    {
        foreach (var config in ShowCatalog.All)
        {
            var first = Assert.Single(Frames(config, count: 5, steps: 1));
            Assert.True(first.All is not null, config.Id);
            Assert.True(first.Dots.Count == 0, config.Id);
        }
    }

    [Fact]
    public void WaveUpdatesOneLightPerStepInTurn()
    {
        var config = Show("aurora");
        var played = Frames(config, count: 5, steps: 21);
        for (var step = 1; step <= 20; step++)
        {
            var frame = played[step];
            Assert.Equal([(step - 1) % 5], frame.Dots.Keys);
            var command = Assert.Single(frame.Dots.Values);
            Assert.Equal(5 * config.StepMs, command.TransitionMs, 1e-9);
            Assert.Equal(config.StepMs, frame.HoldMs, 1e-9);
            Assert.True(Within(command.State.Brightness, config.MinBrightness - 1e-9, config.MaxBrightness + 1e-9));
        }
    }

    [Fact]
    public void FlickerNeverPicksTheSameLightTwiceInARow()
    {
        var config = Show("campfire");
        var played = Frames(config, count: 5).Skip(1).ToList();
        for (var index = 0; index + 1 < played.Count; index++)
        {
            Assert.NotEqual(Assert.Single(played[index].Dots.Keys), Assert.Single(played[index + 1].Dots.Keys));
        }
        foreach (var frame in played)
        {
            var command = Assert.Single(frame.Dots.Values);
            Assert.True(Within(command.State.Brightness, config.MinBrightness, config.MaxBrightness));
            Assert.True(Within(command.TransitionMs, 120.0, 400.0));
            Assert.True(Within(frame.HoldMs, config.StepMs * 0.6, config.StepMs * 1.5));
        }
    }

    [Fact]
    public void LightningFlashesAreHeldAndAlwaysFollowedByAFade()
    {
        var config = Show("thunder");
        var played = Frames(config, count: 5, steps: 400).Skip(1).ToList();
        var flashes = 0;
        for (var index = 0; index < played.Count; index++)
        {
            var frame = played[index];
            var flash = Commands(frame).Any(command => command.TransitionMs == 0.0);
            if (flash)
            {
                flashes += 1;
                Assert.Equal(LightningPattern.FlashMinHoldMs, frame.MinHoldMs);
                Assert.Equal(90.0, LightningPattern.FlashMinHoldMs);
                Assert.True(frame.HoldMs is 110.0 or 90.0);
                if (index + 1 < played.Count)
                {
                    var fade = played[index + 1];
                    Assert.Equal(320.0, fade.MinHoldMs);
                    Assert.All(Commands(fade), command => Assert.Equal(config.BaseBrightness, command.State.Brightness));
                    // The same lights that flashed are the ones that fade.
                    Assert.Equal(frame.Dots.Keys, fade.Dots.Keys);
                    Assert.Equal(frame.All is not null, fade.All is not null);
                }
            }
            else if (frame.MinHoldMs == 0.0)
            {
                // A drift: one light, slowly.
                Assert.Equal(1_800.0, Assert.Single(frame.Dots.Values).TransitionMs);
                Assert.True(Within(frame.HoldMs, 1_200.0, 3_400.0));
            }
        }
        Assert.True(flashes > 0, "expected at least one strike in 400 steps");
    }

    [Fact]
    public void ChaseBouncesBetweenTheEnds()
    {
        var config = Show("running-dot");
        var played = Frames(config, count: 4, steps: 9).Skip(1).ToList();
        var heads = played.Select(frame => frame.Dots.Single(dot => dot.Value.State.Brightness == config.MaxBrightness).Key);
        Assert.Equal([0, 1, 2, 3, 2, 1, 0, 1], heads);

        Assert.Single(played[0].Dots);
        var second = played[1];
        Assert.Equal([0, 1], second.Dots.Keys.Order());
        Assert.Equal(config.StepMs * 0.35, second.Dots[1].TransitionMs, 1e-9);
        Assert.Equal(config.StepMs * 2.5, second.Dots[0].TransitionMs, 1e-9);
        Assert.Equal(config.BaseBrightness, second.Dots[0].State.Brightness);
        Assert.Equal(config.Base, second.Dots[0].State.Color);
        // The head goes out first, then the dot it left.
        Assert.Equal([1, 0], second.Dots.Keys);
    }

    [Fact]
    public void ChaseOnASingleLightBlinksIt()
    {
        var config = Show("running-dot");
        var played = Frames(config, count: 1, steps: 5).Skip(1);
        Assert.Equal(
            [config.MaxBrightness, config.BaseBrightness, config.MaxBrightness, config.BaseBrightness],
            played.Select(frame => frame.Dots[0].State.Brightness));
    }

    [Fact]
    public void BeatMovesAtMostFourLightsAndNeverFasterThanItsLowerBound()
    {
        var config = Show("disco");
        var played = Frames(config, count: 10, steps: 13).Skip(1).ToList();
        Assert.Equal(350.0, BeatPattern.MinHoldMs);
        Assert.Equal([0, 3, 6, 9], played[0].Dots.Keys);
        Assert.Equal([1, 4, 7], played[1].Dots.Keys);
        Assert.Equal([2, 5, 8], played[2].Dots.Keys);
        Assert.Equal([0, 3, 6, 9], played[3].Dots.Keys);
        for (var n = 0; n < played.Count; n++)
        {
            var frame = played[n];
            Assert.Equal(350.0, frame.MinHoldMs);
            Assert.Equal(config.StepMs, frame.HoldMs);
            Assert.True(frame.Dots.Count <= 4);
            var expected = n % 4 == 0 ? config.MaxBrightness : 0.8;
            foreach (var (index, command) in frame.Dots)
            {
                Assert.Equal(60.0, command.TransitionMs);
                Assert.Equal(expected, command.State.Brightness, 1e-9);
                Assert.Equal(config.Palette[(n + index) % config.Palette.Count], command.State.Color);
            }
        }
    }

    [Fact]
    public void BeatOnAFewLightsMovesAllOfThem()
    {
        var played = Frames(Show("disco"), count: 3, steps: 4).Skip(1);
        foreach (var frame in played) Assert.Equal([0, 1, 2], frame.Dots.Keys);
    }

    [Fact]
    public void SparkleAlternatesBetweenLightingUpAndFading()
    {
        foreach (var id in new[] { "starlight", "fireworks" })
        {
            var config = Show(id);
            var played = Frames(config, count: 6).Skip(1).ToList();
            for (var index = 0; index + 1 < played.Count; index += 2)
            {
                var ignite = played[index];
                var fade = played[index + 1];
                Assert.Equal(SparklePattern.IgniteMinHoldMs, ignite.MinHoldMs);
                Assert.Equal(SparklePattern.FadeMinHoldMs, fade.MinHoldMs);
                Assert.Equal(ignite.Dots.Keys, fade.Dots.Keys);
                Assert.True(ignite.Dots.Count is 1 or 2);
                if (!config.Burst) Assert.Single(ignite.Dots);
                foreach (var command in ignite.Dots.Values)
                {
                    Assert.Equal(config.AttackMs, command.TransitionMs);
                    Assert.Contains(command.State.Color, config.Palette);
                    Assert.True(command.State.Brightness >= config.MinBrightness);
                }
                foreach (var command in fade.Dots.Values)
                {
                    Assert.Equal(config.DecayMs, command.TransitionMs);
                    Assert.Equal(config.Base, command.State.Color);
                    Assert.Equal(config.BaseBrightness, command.State.Brightness);
                }
                Assert.Equal(config.AttackMs + 120.0, ignite.HoldMs, 1e-9);
                Assert.True(Within(fade.HoldMs, config.StepMs * 0.5, config.StepMs * 1.5));
            }
        }
        Assert.Equal(150.0, SparklePattern.IgniteMinHoldMs);
        Assert.Equal(200.0, SparklePattern.FadeMinHoldMs);
    }

    [Fact]
    public void LavaVisitsEveryLightOncePerRound()
    {
        var config = Show("lava");
        var played = Frames(config, count: 5, steps: 21).Skip(1).ToList();
        foreach (var round in played.Chunk(5))
        {
            Assert.Equal([0, 1, 2, 3, 4], round.Select(frame => Assert.Single(frame.Dots.Keys)).Order());
        }
        foreach (var frame in played)
        {
            Assert.True(Within(Assert.Single(frame.Dots.Values).TransitionMs, 1_500.0, 12_000.0));
            Assert.Equal(config.StepMs, frame.HoldMs);
        }
    }

    [Fact]
    public void BreatheSwellsAndFadesAllLightsAndMovesThroughThePalette()
    {
        var config = Show("zen");
        var played = Frames(config, count: 3, steps: 4);
        Assert.All(played, frame => Assert.True(frame.Dots.Count == 0 && frame.All is not null));
        var breatheIn = played[0].All!.Value;
        Assert.Equal(config.MaxBrightness, breatheIn.State.Brightness);
        Assert.Equal(config.StepMs, breatheIn.TransitionMs);
        Assert.Equal(config.StepMs + 300.0, played[0].HoldMs);
        Assert.Equal(config.Palette[0], breatheIn.State.Color);

        var breatheOut = played[1].All!.Value;
        Assert.Equal(config.MinBrightness, breatheOut.State.Brightness);
        Assert.Equal(config.StepMs * 1.5, breatheOut.TransitionMs);
        Assert.Equal(config.StepMs * 1.5 + 300.0, played[1].HoldMs);
        Assert.Equal(config.Palette[0], breatheOut.State.Color);

        Assert.Equal(config.Palette[1], played[2].All!.Value.State.Color);
        Assert.Equal(config.Palette[1], played[3].All!.Value.State.Color);
    }

    [Fact]
    public void PickDifferentAvoidsThePreviousIndex()
    {
        var random = new Random(7);
        Assert.Equal(0, Patterns.PickDifferent(random, 1, 0));
        int? previous = null;
        for (var round = 0; round < 500; round++)
        {
            var pick = Patterns.PickDifferent(random, 4, previous);
            Assert.True(pick is >= 0 and < 4);
            Assert.NotEqual(previous, pick);
            previous = pick;
        }
    }

    [Fact]
    public void TheSameSeedGivesTheSameShow()
    {
        var config = Show("thunder");
        var first = Frames(config, 6, seed: 9);
        var second = Frames(config, 6, seed: 9);
        Assert.Equal(first.Count, second.Count);
        for (var index = 0; index < first.Count; index++)
        {
            Assert.Equal(first[index].HoldMs, second[index].HoldMs);
            Assert.Equal(first[index].MinHoldMs, second[index].MinHoldMs);
            Assert.Equal(first[index].All, second[index].All);
            Assert.Equal(first[index].Dots.ToList(), second[index].Dots.ToList());
        }
    }
}
