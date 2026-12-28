namespace LightOfHuedot.Core.Tests;

public class ShowEngineTests
{
    private static readonly DotCommand Command = new(new DotState(Rgb.White, 1.0), 200.0);

    private static IReadOnlyDictionary<int, DotCommand> Dots(int count)
    {
        var dots = new OrderedDictionary<int, DotCommand>();
        for (var index = 0; index < count; index++) dots[index] = Command;
        return dots;
    }

    [Fact]
    public void AShowOnASharedBridgePacesItselfByAllTheLightsDrivenThere()
    {
        var dots = new ShowFrame { Dots = Dots(2), HoldMs = 10.0 };
        // Two of its own lights: 250 ms. With eight lights driven on the bridge each of its two waits four times as long.
        Assert.Equal(250.0, ShowEngine.Timing(dots, count: 2, groupAvailable: true, speed: 1.0).RealHoldMs);
        Assert.Equal(1_000.0, ShowEngine.Timing(dots, count: 2, groupAvailable: true, speed: 1.0, new ShowLoad(8, 3)).RealHoldMs);

        var all = new ShowFrame { All = Command, HoldMs = 10.0 };
        // One room command a second for the whole bridge, so three places that send them get one every three seconds each.
        Assert.Equal(1_000.0, ShowEngine.Timing(all, count: 2, groupAvailable: true, speed: 1.0).RealHoldMs);
        Assert.Equal(3_000.0, ShowEngine.Timing(all, count: 2, groupAvailable: true, speed: 1.0, new ShowLoad(8, 3)).RealHoldMs);
        // A load smaller than the show itself never makes it faster than it may be alone.
        Assert.Equal(250.0, ShowEngine.Timing(dots, count: 2, groupAvailable: true, speed: 1.0, new ShowLoad(1, 0)).RealHoldMs);
    }

    [Fact]
    public void AFrameLastsItsHoldDividedBySpeed()
    {
        var frame = new ShowFrame { Dots = Dots(1), HoldMs = 300.0 };
        var normal = ShowEngine.Timing(frame, count: 5, groupAvailable: true, speed: 1.0);
        Assert.Equal(300.0, normal.RealHoldMs, 1e-9);
        Assert.Equal(1.0, normal.Stretch, 1e-9);

        var fast = ShowEngine.Timing(frame, count: 5, groupAvailable: true, speed: 2.0);
        Assert.Equal(150.0, fast.RealHoldMs, 1e-9);
        Assert.Equal(0.5, fast.Stretch, 1e-9);

        var slow = ShowEngine.Timing(frame, count: 5, groupAvailable: true, speed: 0.25);
        Assert.Equal(1_200.0, slow.RealHoldMs, 1e-9);
        Assert.Equal(4.0, slow.Stretch, 1e-9);
    }

    [Fact]
    public void AFrameIsNeverShorterThanItsCommandsTakeToSend()
    {
        var frame = new ShowFrame { Dots = Dots(3), HoldMs = 110.0, MinHoldMs = 90.0 };
        var timing = ShowEngine.Timing(frame, count: 5, groupAvailable: true, speed: 1.0);
        Assert.Equal(375.0, timing.RealHoldMs, 1e-9);
        Assert.Equal(375.0 / 110.0, timing.Stretch, 1e-9);
    }

    [Fact]
    public void SpeedCannotPushAFrameBelowItsLowerBound()
    {
        var frame = new ShowFrame { Dots = Dots(1), HoldMs = 500.0, MinHoldMs = 350.0 };
        var timing = ShowEngine.Timing(frame, count: 1, groupAvailable: false, speed: 2.0);
        Assert.Equal(350.0, timing.RealHoldMs, 1e-9);
        Assert.Equal(0.7, timing.Stretch, 1e-9);
    }

    [Fact]
    public void ARoomWideFrameCostsOneGroupCommandOrOneCommandPerLight()
    {
        var frame = new ShowFrame { All = Command, HoldMs = 900.0 };
        Assert.Equal(1_000.0, ShowEngine.Timing(frame, count: 5, groupAvailable: true, speed: 1.0).RealHoldMs, 1e-9);
        Assert.Equal(1_500.0, ShowEngine.Timing(frame, count: 12, groupAvailable: false, speed: 1.0).RealHoldMs, 1e-9);
        // A single light is addressed directly even when its room has a group.
        Assert.Equal(900.0, ShowEngine.Timing(frame, count: 1, groupAvailable: true, speed: 1.0).RealHoldMs, 1e-9);
        Assert.Equal(900.0, ShowEngine.Timing(frame, count: 4, groupAvailable: false, speed: 1.0).RealHoldMs, 1e-9);
    }

    [Fact]
    public void BrightnessAndStretchAreAppliedBeforeAFrameGoesOut()
    {
        var sent = new List<RenderedFrame>();
        var zen = ShowCatalog.ById("zen")!;
        var engine = new ShowEngine(zen, count: 3, groupAvailable: true, output: sent.Add) { Brightness = 0.5 };

        var hold = engine.Advance();

        Assert.Equal(4_300.0, hold, 1e-9);
        var all = Assert.Single(sent).All;
        Assert.NotNull(all);
        Assert.Equal(zen.MaxBrightness * 0.5, all.Value.State.Brightness, 1e-9);
        Assert.Equal(4_000.0, all.Value.TransitionMs, 1e-9);
        var visuals = engine.Dots;
        Assert.Equal(3, visuals.Count);
        Assert.All(visuals, visual =>
        {
            Assert.Equal(4_000, visual.TransitionMs);
            Assert.Equal(zen.MaxBrightness * 0.5, visual.State.Brightness);
        });
    }

    [Fact]
    public void OnlyTheAddressedDotChangesOnScreen()
    {
        var aurora = ShowCatalog.ById("aurora")!;
        var engine = new ShowEngine(aurora, count: 4, groupAvailable: true);
        engine.Advance();
        engine.Commit();
        var before = engine.Dots;
        engine.Advance();
        var after = engine.Dots;
        Assert.Equal(before.Skip(1), after.Skip(1));
        Assert.Equal(4 * 300, after[0].TransitionMs);
    }

    [Fact]
    public void AChangedBrightnessReachesDotsTheTimelineWouldLeaveAlone()
    {
        var sent = new List<RenderedFrame>();
        var show = new CustomShow("custom-test", "Test", [new TimelineStep(2_000.0, 500.0, [new StepColor(0.09, 0.75, 0.9)])]);
        var engine = new ShowEngine(show.ToConfig(), count: 2, groupAvailable: false, output: sent.Add);

        engine.Advance();
        engine.Commit();
        Assert.Equal(0.9, sent[0].All!.Value.State.Brightness, 1e-9);
        Assert.Equal(500.0, sent[0].All!.Value.TransitionMs, 1e-9);
        Assert.All(engine.Dots, dot => Assert.Equal(sent[0].All!.Value.State.Brightness, dot.State.Brightness));

        // The same colour again: nothing to send.
        engine.Advance();
        engine.Commit();
        Assert.Null(sent[1].All);
        Assert.Empty(sent[1].Dots);

        engine.Brightness = 0.5;
        engine.Advance();
        engine.Commit();
        Assert.Equal(0.45, sent[2].All!.Value.State.Brightness, 1e-9);
        Assert.All(engine.Dots, dot => Assert.Equal(sent[2].All!.Value.State.Brightness, dot.State.Brightness));

        // The new level has been sent, so the next round is quiet again.
        engine.Advance();
        engine.Commit();
        Assert.Null(sent[3].All);
        Assert.Empty(sent[3].Dots);
        Assert.Equal(4, sent.Count);
    }

    [Fact]
    public void SpeedAndBrightnessStayWithinTheirLimits()
    {
        var engine = new ShowEngine(ShowCatalog.All[0], count: 2, groupAvailable: true) { Speed = 10.0, Brightness = 0.0 };
        Assert.Equal(2.0, engine.Speed);
        Assert.Equal(0.1, engine.Brightness);
        engine.Speed = 0.0;
        engine.Brightness = 5.0;
        Assert.Equal(0.25, engine.Speed);
        Assert.Equal(1.0, engine.Brightness);
    }

    [Fact]
    public void FramesFollowEachOtherAfterTheirHoldAndPauseHoldsThemBack()
    {
        var time = new VirtualScheduler();
        var sent = new List<RenderedFrame>();
        var engine = new ShowEngine(ShowCatalog.ById("zen")!, count: 3, groupAvailable: true, output: sent.Add);

        engine.Start(time);
        time.RunCurrent();
        Assert.Single(sent);
        Assert.True(engine.IsRunning);

        time.AdvanceBy(4_299);
        Assert.Single(sent);

        time.AdvanceBy(2);
        Assert.Equal(2, sent.Count);

        engine.Pause();
        time.AdvanceBy(20_000);
        Assert.Equal(2, sent.Count);
        Assert.True(engine.IsPaused);

        engine.Resume();
        time.RunCurrent();
        Assert.Equal(3, sent.Count);

        engine.Stop();
        time.AdvanceBy(20_000);
        Assert.Equal(3, sent.Count);
        Assert.False(engine.IsRunning);
    }

    [Fact]
    public void TheNumberOfTheFrameOnScreenIsReportedWithEveryFrame()
    {
        var time = new VirtualScheduler();
        var show = new CustomShow("custom-test", "Test",
        [
            new TimelineStep(1_000.0, 0.0, [new StepColor(0.1, 1.0, 1.0)]),
            new TimelineStep(1_000.0, 0.0, [new StepColor(0.6, 1.0, 1.0)]),
        ]);
        var engine = new ShowEngine(show.ToConfig(), count: 2, groupAvailable: true);
        var seen = new List<int>();
        engine.FrameApplied += () => seen.Add(engine.Frame);

        engine.Start(time);
        time.AdvanceBy(2_500);
        engine.Stop();

        Assert.Equal([0, 1, 2], seen);
    }

    [Fact]
    public void AShowThatListensFollowsAMadeUpSoundUnlessItIsGivenAMicrophone()
    {
        var sound = ShowCatalog.ById("sound")!;
        var heard = 0;
        var engine = new ShowEngine(sound, count: 3, groupAvailable: true);
        engine.Advance();
        engine.Commit();
        engine.Advance();
        // The made-up sound is never silent, so the dot is lit above its resting level.
        Assert.True(engine.Dots[0].State.Brightness > sound.BaseBrightness);

        var listening = new ShowEngine(sound, count: 3, groupAvailable: true)
        {
            SoundSource = () =>
            {
                heard += 1;
                return SoundReading.Silent;
            },
        };
        listening.Advance();
        listening.Commit();
        listening.Advance();
        Assert.Equal(2, heard);
        Assert.Equal(sound.BaseBrightness, listening.Dots[0].State.Brightness, 1e-9);
    }
}
