namespace LightOfHuedot.Core.Tests;

public class MotionTests
{
    private static void AssertPose(
        MotionPose pose, float dx = 0f, float dy = 0f, float degrees = 0f, float scale = 1f, float opacity = 1f)
    {
        Assert.Equal(dx, pose.Dx, 1e-4f);
        Assert.Equal(dy, pose.Dy, 1e-4f);
        Assert.Equal(degrees, pose.Degrees, 1e-4f);
        Assert.Equal(scale, pose.Scale, 1e-4f);
        Assert.Equal(opacity, pose.Opacity, 1e-4f);
    }

    [Fact]
    public void ASwayStartsInTheMiddle()
    {
        var motion = Motion.Sway(4f, dx: 6f, dy: -2f, turn: 10f, grow: 0.2f, fade: 0.5f);
        AssertPose(motion.PoseAt(0.0), opacity: 0.75f);
    }

    [Fact]
    public void ASwayReachesBothEnds()
    {
        var motion = Motion.Sway(4f, dx: 6f, dy: -2f, turn: 10f, grow: 0.2f, fade: 0.5f);
        AssertPose(motion.PoseAt(1.0), dx: 6f, dy: -2f, degrees: 10f, scale: 1.2f, opacity: 1f);
        AssertPose(motion.PoseAt(3.0), dx: -6f, dy: 2f, degrees: -10f, scale: 0.8f, opacity: 0.5f);
    }

    [Fact]
    public void ASwayRepeats()
    {
        var motion = Motion.Sway(3.6f, phase: 0.2f, dx: 5f, turn: 24f, fade: 0.4f);
        foreach (var time in new[] { 0.0, 0.7, 2.9 })
        {
            var now = motion.PoseAt(time);
            var later = motion.PoseAt(time + (double)motion.Period * 5);
            AssertPose(later, now.Dx, now.Dy, now.Degrees, now.Scale, now.Opacity);
        }
    }

    [Fact]
    public void ThePhaseMovesTheStart()
    {
        AssertPose(Motion.Sway(4f, phase: 0.25f, dx: 6f).PoseAt(0.0), dx: 6f);
    }

    [Fact]
    public void ALoopGoesFromOneEndToTheOther()
    {
        var motion = Motion.Loop(10f, dx: 40f, turn: 360f, grow: 0.5f);
        AssertPose(motion.PoseAt(0.0), dx: -20f, degrees: -180f, scale: 0.75f);
        AssertPose(motion.PoseAt(5.0), dx: 0f, degrees: 0f, scale: 1f);
        AssertPose(motion.PoseAt(7.5), dx: 10f, degrees: 90f, scale: 1.125f);
    }

    [Fact]
    public void AFadingLoopIsGoneWhereItJumpsBack()
    {
        var motion = Motion.Loop(2f, dy: -30f, fade: 1f);
        Assert.Equal(0f, motion.PoseAt(0.0).Opacity, 1e-4f);
        Assert.Equal(0f, motion.PoseAt(2.0 - 1e-6).Opacity, 1e-4f);
        Assert.Equal(1f, motion.PoseAt(1.0).Opacity, 1e-4f);
    }

    [Fact]
    public void AMovementWithNoLengthDoesNotDivideByZero()
    {
        var pose = Motion.Sway(0f, dx: 3f).PoseAt(1.0);
        Assert.True(float.IsFinite(pose.Dx));
        Assert.True(float.IsFinite(pose.Opacity));
    }

    [Fact]
    public void OnlyQuickMovementGetsThirtyPicturesASecond()
    {
        Assert.Equal(20, Motion.FramesPerSecondFor([]));
        Assert.Equal(20, Motion.FramesPerSecondFor([Motion.Sway(4f, dx: 3f), Motion.Loop(18f, turn: 360f)]));
        Assert.Equal(20, Motion.FramesPerSecondFor([Motion.Sway(2f, dx: 3f)]));
        Assert.Equal(30, Motion.FramesPerSecondFor([Motion.Sway(4f, dx: 3f), Motion.Sway(0.7f, turn: 6f)]));
    }

    [Fact]
    public void EveryDrawingMoves()
    {
        foreach (var show in ShowCatalog.All)
        {
            var shapes = IllustrationData.ShapesFor(show.Id);
            Assert.True(shapes.Any(shape => shape.Motion is not null), $"{show.Id} stands still");
        }
    }

    [Fact]
    public void NoMovementMakesAnOutlineVanishOrFlipAtAnyMoment()
    {
        var motions = ShowCatalog.All.SelectMany(show => IllustrationData.ShapesFor(show.Id))
            .Select(shape => shape.Motion).OfType<Motion>();
        foreach (var motion in motions)
        {
            Assert.True(motion.Period > 0.3f, "nothing may flicker faster than three times a second");
            for (var step = 0; step < 40; step++)
            {
                var pose = motion.PoseAt(step * (double)motion.Period / 40);
                Assert.True(pose.Scale > 0f);
                Assert.True(pose.Opacity >= -1e-4f && pose.Opacity <= 1f + 1e-4f);
            }
        }
    }
}

public class IllustrationTests
{
    [Fact]
    public void EveryShowHasADrawingAndSoDoTheUsersOwn()
    {
        foreach (var show in ShowCatalog.All)
        {
            Assert.NotEmpty(IllustrationData.ShapesFor(show.Id));
        }
        Assert.NotEmpty(IllustrationData.ShapesFor(IllustrationData.Custom));
        Assert.Same(IllustrationData.ShapesFor(IllustrationData.Custom), IllustrationData.ShapesFor("custom-1234"));
        Assert.Empty(IllustrationData.ShapesFor("no-such-show"));
    }

    [Fact]
    public void EveryOutlineIsReadToItsEnd()
    {
        foreach (var (id, shapes) in IllustrationData.All)
        {
            foreach (var shape in shapes)
            {
                var commands = shape.Commands;
                Assert.NotEmpty(commands);
                Assert.Equal(VectorCommandKind.MoveTo, commands[0].Kind);
                // Every letter in the text became a command: nothing was cut off half way.
                var letters = shape.Path.Split(' ').Count(token => token.Length == 1 && char.IsLetter(token[0]));
                Assert.True(letters == commands.Count, $"{id}: an outline was not read to its end");
                Assert.True(shape.Fill is not null ^ shape.Stroke is not null, $"{id}: an outline is filled or stroked, not both");
                if (shape.Stroke is not null) Assert.True(shape.StrokeWidth > 0f);
            }
        }
    }

    [Fact]
    public void AnInkTakesItsColourFromThePaletteOrIsFixed()
    {
        Rgb[] palette = [Rgb.Hex("#FF0000"), Rgb.Hex("#00FF00")];
        Assert.Equal(palette[1], Ink.Palette(1).Resolve(palette));
        // The index wraps around.
        Assert.Equal(palette[0], Ink.Palette(2).Resolve(palette));
        Assert.Equal(Rgb.Hex("#05060C"), Ink.Fixed(0x05060C).Resolve(palette));
    }

    [Fact]
    public void ThePictureKeepsItsOwnNightSky()
    {
        Rgb[] palette = [Rgb.Hex("#00E5A0"), Rgb.Hex("#00B8D9")];
        Assert.Equal(Rgb.Lerp(ThemePalette.Dark.Background, palette[0], 0.30), IllustrationData.BackdropTop(palette));
        Assert.Equal(Rgb.Lerp(ThemePalette.Dark.Stage, palette[1], 0.12), IllustrationData.BackdropBottom(palette));
        // A palette of one colour uses it for both ends.
        Assert.Equal(Rgb.Lerp(ThemePalette.Dark.Stage, palette[0], 0.12), IllustrationData.BackdropBottom([palette[0]]));
    }
}
