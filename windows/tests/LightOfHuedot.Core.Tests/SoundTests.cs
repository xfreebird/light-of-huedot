namespace LightOfHuedot.Core.Tests;

/// <summary>The same sounds, with the same expected readings, are tested in the iOS and Android apps.</summary>
public class SoundAnalyzerTests
{
    /// <summary>One window of a sum of sine waves, each given as frequency and amplitude.</summary>
    internal static float[] Tone(double sampleRate, params (double Frequency, double Amplitude)[] parts)
    {
        var samples = new float[SoundAnalyzer.WindowSize];
        for (var i = 0; i < samples.Length; i++)
        {
            samples[i] = (float)parts.Sum(part => part.Amplitude * Math.Sin(2 * Math.PI * part.Frequency * i / sampleRate));
        }
        return samples;
    }

    [Fact]
    public void AClearToneGivesItsPitchFullLevelAndHighClarity()
    {
        var reading = new SoundAnalyzer(48_000.0).Analyze(Tone(48_000.0, (220.0, 0.5)), 0.0);
        Assert.Equal(220.0, reading.PitchHz!.Value, 1.5);
        Assert.True(reading.Clarity > 0.9, $"clarity was {reading.Clarity}");
        Assert.Equal(1.0, reading.Level, 1e-9);
    }

    [Fact]
    public void AHigherToneIsFoundAtTheOtherCommonSampleRate()
    {
        var reading = new SoundAnalyzer(44_100.0).Analyze(Tone(44_100.0, (440.0, 0.5)), 0.0);
        Assert.Equal(440.0, reading.PitchHz!.Value, 3.0);
    }

    [Fact]
    public void ALowToneIsFound()
    {
        var reading = new SoundAnalyzer(48_000.0).Analyze(Tone(48_000.0, (110.0, 0.5)), 0.0);
        Assert.Equal(110.0, reading.PitchHz!.Value, 1.0);
    }

    [Fact]
    public void AToneWithAnOvertoneIsHeardAsItsLowerNote()
    {
        var reading = new SoundAnalyzer(48_000.0).Analyze(Tone(48_000.0, (220.0, 0.5), (440.0, 0.25)), 0.0);
        Assert.Equal(220.0, reading.PitchHz!.Value, 2.0);
    }

    [Fact]
    public void NoSoundAtAllIsSilent()
    {
        Assert.Equal(SoundReading.Silent, new SoundAnalyzer(48_000.0).Analyze(new float[SoundAnalyzer.WindowSize], 0.0));
    }

    [Fact]
    public void AVeryFaintToneIsSilent()
    {
        Assert.Equal(SoundReading.Silent, new SoundAnalyzer(48_000.0).Analyze(Tone(48_000.0, (220.0, 0.001)), 0.0));
    }

    [Fact]
    public void NoiseHasALevelButNoPitch()
    {
        var random = new Random(20261227);
        var noise = new float[SoundAnalyzer.WindowSize];
        for (var i = 0; i < noise.Length; i++) noise[i] = (float)(random.NextDouble() * 2 - 1) * 0.2f;
        var reading = new SoundAnalyzer(48_000.0).Analyze(noise, 0.0);
        Assert.Null(reading.PitchHz);
        Assert.True(reading.Level > 0.0);
        Assert.InRange(reading.Clarity, 0.0, 1.0);
    }

    [Fact]
    public void AQuieterSoundAfterALoudOneIsMeasuredAgainstTheLoudOne()
    {
        var analyzer = new SoundAnalyzer(48_000.0);
        analyzer.Analyze(Tone(48_000.0, (220.0, 0.5)), 0.0);
        var quieter = analyzer.Analyze(Tone(48_000.0, (220.0, 0.05)), 0.1);
        Assert.Equal(0.516, quieter.Level, 0.02);
        Assert.NotNull(quieter.PitchHz);
    }

    [Fact]
    public void TheCeilingComesBackDownWhileTheRoomStaysQuiet()
    {
        var analyzer = new SoundAnalyzer(48_000.0);
        analyzer.Analyze(Tone(48_000.0, (220.0, 0.5)), 0.0);
        // Seven seconds later the ceiling has fallen 21 dB, to its lowest of -30 dB, which this tone is above.
        var later = analyzer.Analyze(Tone(48_000.0, (220.0, 0.05)), 7.0);
        Assert.Equal(1.0, later.Level, 1e-9);
    }

    [Fact]
    public void ASteadyOffsetInTheSignalDoesNotCountAsSound()
    {
        var offset = Enumerable.Repeat(0.4f, SoundAnalyzer.WindowSize).ToArray();
        Assert.Equal(SoundReading.Silent, new SoundAnalyzer(48_000.0).Analyze(offset, 0.0));
    }

    /// <summary>Hues are places on a wheel, so 0.999 is next to 0.0.</summary>
    private static void AssertHue(double expected, double actual, double tolerance)
    {
        Assert.True(actual is >= 0.0 and < 1.0, $"hue {actual} is outside 0..1");
        var apart = Math.Abs(expected - actual);
        Assert.True(Math.Min(apart, 1.0 - apart) <= tolerance, $"expected hue {expected} but was {actual}");
    }

    [Fact]
    public void EachOctaveGoesOnceRoundTheColourWheel()
    {
        AssertHue(0.0, SoundReading.HueOf(110.0), 1e-9);
        AssertHue(0.0, SoundReading.HueOf(220.0), 1e-9);
        AssertHue(0.0, SoundReading.HueOf(440.0), 1e-9);
        AssertHue(0.25, SoundReading.HueOf(261.63), 0.001);
        AssertHue(0.583, SoundReading.HueOf(329.63), 0.001);
        // Below the reference note the wheel carries on the other way round.
        AssertHue(0.5, SoundReading.HueOf(77.78), 0.001);
    }

    [Fact]
    public void ThePreviewSoundRisesAndFallsWithoutAMicrophone()
    {
        var start = SoundReading.Demo(0.0);
        Assert.Equal(220.0 * Math.Pow(2.0, 0.5), start.PitchHz!.Value, 1e-9);
        Assert.Equal(0.6, start.Level, 1e-9);
        Assert.Equal(0.9, start.Clarity);

        // A quarter of the way through its eight seconds the note is at its highest.
        Assert.Equal(440.0, SoundReading.Demo(2_000.0).PitchHz!.Value, 1e-9);
        // A quarter of the way through its 1.7 seconds the level is at its highest.
        Assert.Equal(1.0, SoundReading.Demo(425.0).Level, 1e-9);
        for (var ms = 0; ms <= 20_000; ms += 125)
        {
            var reading = SoundReading.Demo(ms);
            Assert.InRange(reading.Level, 0.2 - 1e-9, 1.0 + 1e-9);
            Assert.InRange(reading.PitchHz!.Value, 220.0 - 1e-9, 440.0 + 1e-9);
        }
    }
}

/// <summary>The meter is what stands between the microphone and the show; its clock here is made up.</summary>
public class SoundMeterTests
{
    private static short[] Tone(double frequency, double amplitude, double sampleRate = 48_000.0)
    {
        var samples = new short[SoundAnalyzer.WindowSize];
        for (var i = 0; i < samples.Length; i++)
        {
            samples[i] = (short)(int)(amplitude * 32_767 * Math.Sin(2 * Math.PI * frequency * i / sampleRate));
        }
        return samples;
    }

    [Fact]
    public void ItHearsNothingBeforeTheFirstWindow()
    {
        Assert.Equal(SoundReading.Silent, new SoundMeter(48_000.0).Reading(nowMs: 0));
    }

    [Fact]
    public void AWindowOfSixteenBitSamplesBecomesAReading()
    {
        var meter = new SoundMeter(48_000.0);

        Assert.True(meter.Offer(Tone(220.0, 0.5), nowMs: 1_000));

        var heard = meter.Reading(nowMs: 1_010);
        Assert.Equal(220.0, heard.PitchHz!.Value, 1.5);
        Assert.Equal(1.0, heard.Level, 1e-9);
        Assert.True(heard.Clarity > 0.9);
    }

    [Fact]
    public void WindowsThatComeSoonerThanSixtyMillisecondsAreDropped()
    {
        var meter = new SoundMeter(48_000.0);
        Assert.True(meter.Offer(Tone(220.0, 0.5), nowMs: 1_000));

        Assert.False(meter.Offer(Tone(440.0, 0.5), nowMs: 1_043));
        Assert.Equal(220.0, meter.Reading(nowMs: 1_043).PitchHz!.Value, 1.5);

        Assert.False(meter.Offer(Tone(440.0, 0.5), nowMs: 1_059));
        Assert.True(meter.Offer(Tone(440.0, 0.5), nowMs: 1_060));
        Assert.Equal(440.0, meter.Reading(nowMs: 1_060).PitchHz!.Value, 3.0);
    }

    [Fact]
    public void TheTimeBetweenAnalysedWindowsLetsTheLoudnessCeilingFall()
    {
        var meter = new SoundMeter(48_000.0);
        meter.Offer(Tone(220.0, 0.5), nowMs: 0);
        // 0.1 s later the ceiling has fallen by 0.3 dB, as in the analyser's own test of the same sounds.
        meter.Offer(Tone(220.0, 0.05), nowMs: 100);

        Assert.Equal(0.516, meter.Reading(nowMs: 100).Level, 0.02);
    }

    [Fact]
    public void AReadingOlderThanHalfASecondCountsAsSilence()
    {
        var meter = new SoundMeter(48_000.0);
        meter.Offer(Tone(220.0, 0.5), nowMs: 2_000);

        Assert.True(meter.Reading(nowMs: 2_500).Level > 0);
        Assert.Equal(SoundReading.Silent, meter.Reading(nowMs: 2_501));
    }

    [Fact]
    public void AQuietRoomIsSilence()
    {
        var meter = new SoundMeter(44_100.0);
        meter.Offer(new short[SoundAnalyzer.WindowSize], nowMs: 10);

        Assert.Equal(SoundReading.Silent, meter.Reading(nowMs: 10));
    }
}

public class SoundPatternTests
{
    private static readonly ShowConfig Config = ShowCatalog.ById("sound")!;

    /// <summary>Plays the pattern the way the engine does, hearing the readings one after the other from step 1 on.</summary>
    private static List<ShowFrame> Play(int count, IReadOnlyList<SoundReading> readings)
    {
        var pattern = new SoundPattern();
        var context = new PatternContext(count, Config, new Random(1));
        var frames = new List<ShowFrame>();
        for (var step = 0; step <= readings.Count; step++)
        {
            if (step > 0) context.Sound = readings[step - 1];
            var frame = pattern.Next(context);
            frames.Add(frame);
            context.Step += 1;
            context.ElapsedMs += frame.HoldMs;
        }
        return frames;
    }

    private static void AssertColor(Rgb expected, Rgb actual)
    {
        Assert.Equal(expected.R, actual.R, 1e-9);
        Assert.Equal(expected.G, actual.G, 1e-9);
        Assert.Equal(expected.B, actual.B, 1e-9);
    }

    private static readonly SoundReading Loud = new(Level: 1.0, PitchHz: 220.0, Clarity: 1.0);

    [Fact]
    public void TheShowIsTheAgreedOne()
    {
        Assert.Equal("Live Sound", Config.Name);
        Assert.Equal("Colours follow your voice", Config.Tagline);
        Assert.Equal(
            "Sing, talk, whistle or play music near this device. The note sets the colour and the loudness " +
            "sets the brightness. Sound is analysed on this device; nothing is recorded or sent anywhere.",
            Config.Description);
        Assert.Equal(PatternKind.Sound, Config.Pattern);
        Assert.Equal(
            new[] { "#FF2D55", "#FFB300", "#00E676", "#00B8FF", "#7C4DFF", "#FF4FD8" }.Select(Rgb.Hex),
            Config.Palette);
        Assert.Equal(0.08, Config.BaseBrightness);
        Assert.Equal(0.25, Config.MinBrightness);
        Assert.Equal(1.0, Config.MaxBrightness);
        Assert.Equal(125.0, Config.StepMs);
        Assert.Equal("sound", ShowCatalog.All[^1].Id);
    }

    [Fact]
    public void OneOrTwoLightsAreNotRetargetedFasterThanThreeTimesASecond()
    {
        for (var count = 1; count <= 8; count++)
        {
            var frame = Play(count, [Loud])[1];
            // Each light waits for every other light's turn, so its own pace is the wait times the count.
            var perLightMs = Math.Max(frame.HoldMs, frame.MinHoldMs) * count;
            Assert.True(perLightMs >= 350.0 - 1e-9, $"{count} lights: {perLightMs} ms");
        }
        Assert.Equal(350.0, Play(1, [Loud])[1].MinHoldMs);
        Assert.True(Play(3, [Loud])[1].MinHoldMs < Config.StepMs);
        Assert.True(Config.Intense, "a clap makes the lights jump, so the show carries the notice");
    }

    [Fact]
    public void ItOpensWithEveryLightDimInTheFirstColour()
    {
        var first = Assert.Single(Play(4, []));
        var all = first.All!.Value;
        Assert.Empty(first.Dots);
        Assert.Equal(Config.Palette[0], all.State.Color);
        Assert.Equal(Config.BaseBrightness, all.State.Brightness);
        Assert.Equal(600.0, all.TransitionMs);
        Assert.Equal(700.0, first.HoldMs);
    }

    [Fact]
    public void SilenceLeavesTheLightAtItsRestingBrightness()
    {
        var frame = Play(3, [SoundReading.Silent])[1];
        var command = frame.Dots[0];
        Assert.Equal(Config.BaseBrightness, command.State.Brightness);
        AssertColor(DotColor.Hsv(0.0, 0.6, 1.0), command.State.Color);
        Assert.Equal(600.0, command.TransitionMs);
        Assert.Equal(Config.StepMs, frame.HoldMs);
    }

    [Fact]
    public void ALoudClearNoteIsAPureColourAtFullBrightnessAndArrivesQuickly()
    {
        var frame = Play(3, [Loud])[1];
        var command = frame.Dots[0];
        AssertColor(new Rgb(1.0, 0.0, 0.0), command.State.Color);
        Assert.Equal(Config.MaxBrightness, command.State.Brightness, 1e-9);
        Assert.Equal(120.0, command.TransitionMs);
        Assert.Equal(Config.StepMs, frame.HoldMs);
    }

    [Fact]
    public void TheLightsAreVisitedInTurn()
    {
        var frames = Play(3, Enumerable.Repeat(Loud, 7).ToList()).Skip(1).ToList();
        Assert.Equal([0, 1, 2, 0, 1, 2, 0], frames.Select(frame => frame.Dots.Keys.Single()));
        Assert.All(frames, frame => Assert.Null(frame.All));
    }

    [Fact]
    public void ALightGetsBrighterQuicklyAndDimmerSlowly()
    {
        var soft = new SoundReading(Level: 0.2, PitchHz: 220.0, Clarity: 1.0);
        // One light, so every step is the same light: up, the same again, down, up.
        var frames = Play(1, [Loud, Loud, soft, Loud]).Skip(1).ToList();
        Assert.Equal([120.0, 350.0, 350.0, 120.0], frames.Select(frame => frame.Dots[0].TransitionMs));
        var expected = Config.MinBrightness + (Config.MaxBrightness - Config.MinBrightness) * Math.Pow(0.2, 0.6);
        Assert.Equal(expected, frames[2].Dots[0].State.Brightness, 1e-9);
    }

    [Fact]
    public void ASoundWithoutANoteKeepsTheLastColourButPaler()
    {
        var note = new SoundReading(Level: 0.5, PitchHz: 261.63, Clarity: 0.8);
        var noise = new SoundReading(Level: 0.5, PitchHz: null, Clarity: 0.1);
        var frames = Play(2, [note, noise, SoundReading.Silent]).Skip(1).ToList();
        var hue = SoundReading.HueOf(261.63);
        AssertColor(DotColor.Hsv(hue, 0.55 + 0.45 * 0.8, 1.0), frames[0].Dots[0].State.Color);
        AssertColor(DotColor.Hsv(hue, 0.3, 1.0), frames[1].Dots[1].State.Color);
        // Silence keeps the colour of the last note as well.
        AssertColor(DotColor.Hsv(hue, 0.6, 1.0), frames[2].Dots[0].State.Color);
    }

    [Fact]
    public void WithoutAMicrophoneTheEngineFeedsThePreviewSound()
    {
        var engine = new ShowEngine(Config, count: 3, groupAvailable: true);
        engine.Advance();
        engine.Commit();
        engine.Advance();
        // The preview sound is never silent, so the first light has left its resting brightness.
        Assert.True(engine.Dots[0].State.Brightness >= Config.MinBrightness);
    }

    [Fact]
    public void WithAMicrophoneTheEngineUsesWhatItHears()
    {
        var heard = new List<SoundReading>();
        var engine = new ShowEngine(Config, count: 3, groupAvailable: true)
        {
            SoundSource = () =>
            {
                var reading = new SoundReading(Level: 1.0, PitchHz: 440.0, Clarity: 1.0);
                heard.Add(reading);
                return reading;
            },
        };
        engine.Advance();
        engine.Commit();
        engine.Advance();
        Assert.NotEmpty(heard);
        var dot = engine.Dots[0];
        AssertColor(new Rgb(1.0, 0.0, 0.0), dot.State.Color);
        Assert.Equal(1.0, dot.State.Brightness, 1e-9);
        Assert.Equal(120, dot.TransitionMs);
    }
}

public class PlaybackRulesTests
{
    [Fact]
    public void AShowOnScreenAlwaysRuns()
    {
        Assert.True(PlaybackRules.ShowMayRun(onScreen: true, stopIsVisible: false, listens: false));
        Assert.True(PlaybackRules.ShowMayRun(onScreen: true, stopIsVisible: false, listens: true));
        Assert.True(PlaybackRules.ShowMayRun(onScreen: true, stopIsVisible: true, listens: true));
    }

    [Fact]
    public void OffScreenAShowRunsOnlyWhileItsStopControlCanBeSeen()
    {
        Assert.True(PlaybackRules.ShowMayRun(onScreen: false, stopIsVisible: true, listens: false));
        Assert.False(PlaybackRules.ShowMayRun(onScreen: false, stopIsVisible: false, listens: false));
    }

    [Fact]
    public void AShowThatListensNeverRunsOffScreen()
    {
        Assert.False(PlaybackRules.ShowMayRun(onScreen: false, stopIsVisible: true, listens: true));
        Assert.False(PlaybackRules.ShowMayRun(onScreen: false, stopIsVisible: false, listens: true));
    }
}
