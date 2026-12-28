namespace LightOfHuedot.Core;

public enum MotionKind
{
    /// <summary>Back and forth, like a pendulum.</summary>
    Sway,

    /// <summary>From one end to the other, then again from the start.</summary>
    Loop,
}

/// <summary>An outline's place at one moment: moved, turned and scaled around the movement's point, and its opacity.</summary>
public readonly record struct MotionPose(float Dx, float Dy, float Degrees, float Scale, float Opacity);

/// <summary>
/// How one outline of an illustration moves. Every movement repeats, so a picture can play for ever.
/// The same sums are in <c>tools/illustrations.py</c> and in the iOS and Android apps; keep them in step.
/// </summary>
/// <param name="Kind">Sway or loop.</param>
/// <param name="Period">Seconds for one round.</param>
/// <param name="Phase">Where in its round the movement is at time 0, as a part of the round (0..1).</param>
/// <param name="Dx">How far it moves, in canvas units.</param>
/// <param name="Dy">How far it moves down, in canvas units.</param>
/// <param name="Turn">How far it turns, in degrees.</param>
/// <param name="Grow">How much it grows and shrinks, as a part of its size.</param>
/// <param name="Fade">How much of its opacity it loses at the faint end, 0..1.</param>
/// <param name="Px">The point it turns and grows around.</param>
/// <param name="Py">The point it turns and grows around.</param>
public sealed record Motion(
    MotionKind Kind,
    float Period,
    float Phase = 0f,
    float Dx = 0f,
    float Dy = 0f,
    float Turn = 0f,
    float Grow = 0f,
    float Fade = 0f,
    float Px = 60f,
    float Py = 40f)
{
    /// <summary>A movement with a round shorter than this is quick: it needs more pictures a second to look smooth.</summary>
    public const float QuickRoundSeconds = 2f;

    /// <summary>Where the movement has brought its outline, <paramref name="time"/> seconds in.</summary>
    public MotionPose PoseAt(double time)
    {
        var round = time / Math.Max(Period, 0.001f) + Phase;
        if (Kind == MotionKind.Sway)
        {
            var w = Math.Sin(2 * Math.PI * round);
            return new MotionPose(
                Dx: (float)(Dx * w),
                Dy: (float)(Dy * w),
                Degrees: (float)(Turn * w),
                Scale: (float)(1 + Grow * w),
                Opacity: (float)(1 - Fade * (0.5 - 0.5 * w)));
        }
        var c = round - Math.Floor(round) - 0.5;
        return new MotionPose(
            Dx: (float)(Dx * c),
            Dy: (float)(Dy * c),
            Degrees: (float)(Turn * c),
            Scale: (float)(1 + Grow * c),
            // Faintest where the round ends and starts again, so the jump back cannot be seen.
            Opacity: (float)(1 - Fade * (1 - Math.Cos(Math.PI * c))));
    }

    public static Motion Sway(
        float period, float phase = 0f, float dx = 0f, float dy = 0f,
        float turn = 0f, float grow = 0f, float fade = 0f, float px = 60f, float py = 40f) =>
        new(MotionKind.Sway, period, phase, dx, dy, turn, grow, fade, px, py);

    public static Motion Loop(
        float period, float phase = 0f, float dx = 0f, float dy = 0f,
        float turn = 0f, float grow = 0f, float fade = 0f, float px = 60f, float py = 40f) =>
        new(MotionKind.Loop, period, phase, dx, dy, turn, grow, fade, px, py);

    /// <summary>
    /// How many pictures a second a drawing with these movements needs. Slow drifting looks the same at 20 as
    /// at 60, because each step is a fraction of a pixel; only quick movement, like a beat, is given 30.
    /// </summary>
    public static int FramesPerSecondFor(IEnumerable<Motion> motions) =>
        motions.Any(motion => motion.Period < QuickRoundSeconds) ? 30 : 20;
}
