using System.Text.Json;

namespace LightOfHuedot.Core.Tests;

/// <summary>The intro's moments, compared with the ones every app's tests read (spec/intro.md, section 4).</summary>
public class IntroMotionTests
{
    private const double Tolerance = 0.00001;

    private static readonly JsonElement Vectors = JsonDocument.Parse(Repo.Read("spec", "intro-vectors.json")).RootElement;

    private static void Same(double expected, double actual, string what) =>
        Assert.True(Math.Abs(expected - actual) <= Tolerance, $"{what}: the spec has {expected}, the app {actual}");

    private static double Number(JsonElement from, string name) => from.GetProperty(name).GetDouble();

    [Fact]
    public void TheSceneIsTheOneInTheSpec()
    {
        var scene = Vectors.GetProperty("scene");
        Same(Number(scene, "sphereRadius"), IntroMotion.SphereRadius, "sphere radius");
        Same(Number(scene, "ringAcross"), IntroMotion.RingAcross, "ring across");
        Same(Number(scene, "ringAlong"), IntroMotion.RingAlong, "ring along");
        Same(Number(scene, "ringRollDegrees"), IntroMotion.RingRollDegrees, "ring roll");
        Same(Number(scene, "depth"), IntroMotion.Depth, "depth");
        var orbs = scene.GetProperty("orbs").EnumerateArray().ToList();
        Assert.Equal(orbs.Count, IntroMotion.Orbs.Count);
        for (var index = 0; index < orbs.Count; index++)
        {
            var mine = IntroMotion.Orbs[index];
            // The order they set off in.
            Assert.Equal(orbs[index].GetProperty("name").GetString(), mine.Name);
            Same(Number(orbs[index], "restAngle"), mine.RestAngle, mine.Name);
            Same(Number(orbs[index], "radius"), mine.Radius, mine.Name);
        }
        // The colours of the small spheres, as section 1 names them.
        Assert.Equal(
            [Rgb.Hex("#2979FF"), Rgb.Hex("#FF2D55"), Rgb.Hex("#8C5CFF"), Rgb.Hex("#00E696")],
            IntroMotion.Orbs.Select(orb => orb.Colour));
    }

    [Fact]
    public void EveryMomentIsWhereTheSpecHasIt()
    {
        var motion = new IntroMotion();
        Same(Number(Vectors, "length"), motion.Length, "length");
        Same(Number(Vectors, "leave"), motion.Leave, "leave");
        var moments = Vectors.GetProperty("moments").EnumerateArray().ToList();
        Assert.NotEmpty(moments);
        foreach (var moment in moments)
        {
            var t = Number(moment, "t");
            var what = $"at {t} s";
            Same(Number(moment, "sphereScale"), motion.SphereScale(t), "sphere scale " + what);
            Same(Number(moment, "sphereOpacity"), motion.SphereOpacity(t), "sphere opacity " + what);
            Same(Number(moment, "glow"), motion.Glow(t), "glow " + what);
            Same(Number(moment, "ringOpacity"), motion.RingOpacity(t), "ring opacity " + what);
            Same(Number(moment, "nameOpacity"), motion.NameOpacity(t), "name opacity " + what);
            Same(Number(moment, "nameRise"), motion.NameRise(t), "name rise " + what);
            var placed = motion.PlacedAt(t).ToDictionary(item => item.Orb.Name);
            var index = 0;
            foreach (var expected in moment.GetProperty("orbs").EnumerateArray())
            {
                var name = expected.GetProperty("name").GetString()!;
                var found = placed[name];
                // The vectors list the small spheres in the order they set off in.
                Assert.Equal(IntroMotion.Orbs[index].Name, name);
                Same(Number(expected, "angle"), motion.OrbAngle(index, t), $"{name} angle {what}");
                Same(Number(expected, "x"), found.X, $"{name} x {what}");
                Same(Number(expected, "y"), found.Y, $"{name} y {what}");
                Same(Number(expected, "near"), found.Near, $"{name} near {what}");
                Same(Number(expected, "radius"), found.Radius, $"{name} radius {what}");
                Same(Number(expected, "opacity"), found.Opacity, $"{name} opacity {what}");
                index++;
            }
            Assert.Equal(IntroMotion.Orbs.Count, index);
        }
    }

    [Fact]
    public void TheFarthestIsDrawnFirst()
    {
        var motion = new IntroMotion();
        for (var t = 0.0; t <= 2.4; t += 0.05)
        {
            var nearness = motion.PlacedAt(t).Select(item => item.Near).ToList();
            Assert.Equal(nearness.Order(), nearness);
        }
    }

    [Fact]
    public void AtRestEverythingIsWhereTheIconHasIt()
    {
        var motion = new IntroMotion();
        var t = motion.Length;
        Same(1.0, motion.SphereScale(t), "sphere scale");
        Same(1.0, motion.SphereOpacity(t), "sphere opacity");
        Same(1.0, motion.Glow(t), "glow");
        Same(1.0, motion.RingOpacity(t), "ring opacity");
        Same(1.0, motion.NameOpacity(t), "name opacity");
        Same(0.0, motion.NameRise(t), "name rise");
        for (var index = 0; index < IntroMotion.Orbs.Count; index++)
        {
            Same(IntroMotion.Orbs[index].RestAngle, motion.OrbAngle(index, t), IntroMotion.Orbs[index].Name);
            Same(1.0, motion.OrbOpacity(index, t), IntroMotion.Orbs[index].Name);
        }
        // Blue and red rest on the near half of the ring, violet and green behind the sphere.
        Assert.Equal(["violet", "green", "red", "blue"], motion.PlacedAt(t).Select(item => item.Orb.Name));
        Assert.Equal([false, false, true, true], motion.PlacedAt(t).Select(item => item.Near >= 0));
        // While the app is not ready the light breathes, by six parts in a hundred.
        Same(1.06, motion.Glow(t + 0.6), "glow at the top of a breath");
        Same(0.94, motion.Glow(t + 1.8), "glow at the bottom of a breath");
    }

    [Fact]
    public void WithAnimationsOffNothingMovesAndTheSceneFadesIn()
    {
        var motion = new IntroMotion(calm: true);
        Same(Number(Vectors, "calmLength"), motion.Length, "calm length");
        Same(Number(Vectors, "calmLeave"), motion.Leave, "calm leave");
        foreach (var moment in Vectors.GetProperty("calm").EnumerateArray())
        {
            var t = Number(moment, "t");
            var opacity = Number(moment, "opacity");
            Same(opacity, motion.SphereOpacity(t), $"sphere at {t} s");
            Same(opacity, motion.RingOpacity(t), $"ring at {t} s");
            Same(opacity, motion.NameOpacity(t), $"name at {t} s");
            Same(opacity, motion.Glow(t), $"glow at {t} s");
            Same(1.0, motion.SphereScale(t), $"sphere scale at {t} s");
            Same(0.0, motion.NameRise(t), $"name rise at {t} s");
            for (var index = 0; index < IntroMotion.Orbs.Count; index++)
            {
                Same(IntroMotion.Orbs[index].RestAngle, motion.OrbAngle(index, t), $"{IntroMotion.Orbs[index].Name} at {t} s");
                Same(opacity, motion.OrbOpacity(index, t), $"{IntroMotion.Orbs[index].Name} at {t} s");
            }
        }
    }
}
