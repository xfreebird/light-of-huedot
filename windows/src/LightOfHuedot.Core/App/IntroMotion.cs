namespace LightOfHuedot.Core;

/// <summary>
/// Where everything in the intro is at a given moment (spec/intro.md). The reference is <c>tools/intro.py</c>,
/// and the tests compare this with the moments in <c>spec/intro-vectors.json</c>. Nothing here draws.
/// </summary>
/// <param name="calm">True when animations are switched off in Windows: nothing moves, the scene fades in at rest.</param>
public sealed class IntroMotion(bool calm = false)
{
    /// <summary>One small sphere of the scene.</summary>
    /// <param name="Name">What the spec calls it.</param>
    /// <param name="RestAngle">Where it rests on the ring, in degrees: 0 on the right, counter-clockwise, the lower half near.</param>
    /// <param name="Radius">Its radius at the ring's own distance.</param>
    /// <param name="Colour">Its colour in the middle of its shading.</param>
    public sealed record Orb(string Name, double RestAngle, double Radius, Rgb Colour);

    /// <summary>One small sphere at a moment: where it is, how near, how large with the depth applied, how visible.</summary>
    public sealed record Placed(Orb Orb, double X, double Y, double Near, double Radius, double Opacity);

    /// <summary>A point of the ring, and how near it is: 1 nearest, -1 farthest.</summary>
    public readonly record struct RingPoint(double X, double Y, double Near);

    // The scene, in units of the stage's height from its middle, y upwards.
    public const double SphereRadius = 0.212;
    public const double RingAcross = 0.405;
    public const double RingAlong = 0.128;
    public const double RingRollDegrees = -16.0;
    public const double Depth = 0.30;

    /// <summary>How much of the stage the scene takes, so that the light around the spheres has room.</summary>
    public const double StageScale = 0.86;

    /// <summary>The small spheres, in the order they set off.</summary>
    public static IReadOnlyList<Orb> Orbs { get; } =
    [
        new("blue", 300.0, 0.040, Rgb.Hex("#2979FF")),
        new("red", 212.0, 0.035, Rgb.Hex("#FF2D55")),
        new("violet", 38.0, 0.036, Rgb.Hex("#8C5CFF")),
        new("green", 148.0, 0.034, Rgb.Hex("#00E696")),
    ];

    public bool Calm { get; } = calm;

    /// <summary>How long the intro is before it may give way to the first screen.</summary>
    public double Length => Calm ? 1.0 : 2.2;

    /// <summary>How long it takes to fade.</summary>
    public double Leave => Calm ? 0.25 : 0.35;

    public double SphereScale(double t) => Calm ? 1.0 : 0.55 + 0.45 * EaseOutBack(t / 0.60);

    public double SphereOpacity(double t) => Calm ? CalmOpacity(t) : Clamp(t / 0.25);

    /// <summary>How strong the sphere's light is. After the intro it breathes for as long as the app is not ready.</summary>
    public double Glow(double t)
    {
        var breath = t > Length ? 1 + 0.06 * Math.Sin(2 * Math.PI * (t - Length) / 2.4) : 1.0;
        return (Calm ? CalmOpacity(t) : Smooth((t - 0.10) / 0.70)) * breath;
    }

    public double RingOpacity(double t) => Calm ? CalmOpacity(t) : Smooth((t - 0.30) / 0.50);

    /// <summary>The angle of small sphere <paramref name="index"/> on the ring, in degrees.</summary>
    public double OrbAngle(int index, double t)
    {
        var rest = Orbs[index].RestAngle;
        if (Calm) return rest;
        var start = OrbStart(index);
        var left = 1 - EaseOutCubic((t - start) / (1.70 - start));
        return rest - left * (420 + 30 * index);
    }

    public double OrbOpacity(int index, double t) => Calm ? CalmOpacity(t) : Clamp((t - OrbStart(index)) / 0.25);

    public double NameOpacity(double t) => Calm ? CalmOpacity(t) : Smooth((t - 1.05) / 0.50);

    /// <summary>How far below its place the name still is, in units of the stage's height.</summary>
    public double NameRise(double t) => Calm ? 0.0 : 0.03 * (1 - NameOpacity(t));

    /// <summary>The small spheres at <paramref name="t"/>, the farthest first: the order to draw them in, around the big sphere.</summary>
    public IReadOnlyList<Placed> PlacedAt(double t)
    {
        var placed = new List<Placed>(Orbs.Count);
        for (var index = 0; index < Orbs.Count; index++)
        {
            var orb = Orbs[index];
            var point = OnRing(OrbAngle(index, t));
            placed.Add(new Placed(orb, point.X, point.Y, point.Near, orb.Radius * (1 + Depth * point.Near), OrbOpacity(index, t)));
        }
        // A stable order: two spheres at the same depth keep the order they set off in.
        return [.. placed.OrderBy(item => item.Near)];
    }

    public static double Clamp(double u) => Math.Clamp(u, 0.0, 1.0);

    public static double Smooth(double u)
    {
        var v = Clamp(u);
        return v * v * (3 - 2 * v);
    }

    public static double EaseOutCubic(double u) => 1 - Math.Pow(1 - Clamp(u), 3);

    public static double EaseOutBack(double u)
    {
        const double c1 = 1.70158;
        const double c3 = c1 + 1;
        var v = Clamp(u) - 1;
        return 1 + c3 * Math.Pow(v, 3) + c1 * Math.Pow(v, 2);
    }

    /// <summary>The fade of the whole scene when nothing moves.</summary>
    public static double CalmOpacity(double t) => Smooth(t / 0.40);

    /// <summary>When small sphere <paramref name="index"/> sets off, in seconds.</summary>
    public static double OrbStart(int index) => 0.25 + 0.09 * index;

    public static RingPoint OnRing(double degrees)
    {
        var angle = degrees * Math.PI / 180;
        var roll = RingRollDegrees * Math.PI / 180;
        var x = RingAcross * Math.Cos(angle);
        var y = RingAlong * Math.Sin(angle);
        return new RingPoint(x * Math.Cos(roll) - y * Math.Sin(roll), x * Math.Sin(roll) + y * Math.Cos(roll), -Math.Sin(angle));
    }
}
