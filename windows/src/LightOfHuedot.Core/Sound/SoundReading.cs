namespace LightOfHuedot.Core;

/// <summary>
/// What was heard in one short moment: how loud it was compared with the loudest the room has been lately
/// (<c>Level</c>, 0..1), the note if there was a clear one (<c>PitchHz</c>, null for noise or silence), and
/// how sure the note is (<c>Clarity</c>, 0..1).
/// </summary>
public readonly record struct SoundReading(double Level, double? PitchHz, double Clarity)
{
    public static readonly SoundReading Silent = new(0.0, null, 0.0);

    /// <summary>The note every octave of which is red.</summary>
    public const double RedNoteHz = 110.0;

    /// <summary>
    /// The place of a note on the colour wheel, 0..1: each octave goes once round it, so a note keeps its
    /// colour whichever octave it is sung in. 110, 220 and 440 Hz are red.
    /// </summary>
    public static double HueOf(double pitchHz)
    {
        var octaves = Math.Log2(pitchHz / RedNoteHz);
        return double.IsFinite(octaves) ? octaves - Math.Floor(octaves) : 0.0;
    }

    /// <summary>
    /// A made-up sound for previews, which never open the microphone: a clear note that glides up an octave
    /// and back every eight seconds while the loudness swells every 1.7 seconds.
    /// </summary>
    public static SoundReading Demo(double elapsedMs)
    {
        var seconds = elapsedMs / 1_000.0;
        return new SoundReading(
            Level: 0.6 + 0.4 * Math.Sin(2 * Math.PI * seconds / 1.7),
            PitchHz: 220.0 * Math.Pow(2.0, 0.5 + 0.5 * Math.Sin(2 * Math.PI * seconds / 8.0)),
            Clarity: 0.9);
    }
}
