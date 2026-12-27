namespace LightOfHuedot.Core;

/// <summary>
/// Turns a short window of microphone samples into a <see cref="SoundReading"/>. It keeps nothing of the sound
/// itself: only how loud the room has been lately, so that loudness is measured against the room and not
/// against a fixed scale. The sums are the same in the iOS and Android apps; change all when you change one.
///
/// The note is found with the McLeod pitch method: the window is compared with itself shifted by every lag in
/// turn, and the first lag at which it matches itself almost as well as it ever does is one period of the note.
/// Taking the first such lag, and not the best one, is what keeps a note from being heard an octave too low.
/// </summary>
public sealed class SoundAnalyzer(double sampleRate)
{
    /// <summary>The number of samples in one window.</summary>
    public const int WindowSize = 2_048;

    /// <summary>Quieter than this is treated as silence.</summary>
    private const double SilenceDb = -50.0;

    /// <summary>The ceiling never falls below this, so the hiss of a quiet room is not turned up to full.</summary>
    private const double QuietestPeakDb = -30.0;
    private const double PeakFallDbPerSecond = 3.0;
    private const double QuietestRms = 1e-7;

    private const double DecimatedRateHz = 12_000.0;
    private const double HighestPitchHz = 1_000.0;
    private const double LowestPitchHz = 70.0;

    /// <summary>A peak lower than this is not a note.</summary>
    private const double ClearEnough = 0.6;

    /// <summary>The first peak at least this share of the highest one is taken as the note.</summary>
    private const double FirstPeakShare = 0.9;

    /// <summary>The loudest the room has been lately, in decibels. It falls slowly so a quieter room is followed.</summary>
    private double _peakDb = QuietestPeakDb;

    /// <summary>
    /// Reads one window of mono samples in -1..1; <see cref="WindowSize"/> of them is what the limits here are
    /// made for. <paramref name="secondsSinceLast"/> is the time since the window before this one, which is how
    /// far the ceiling may have fallen in between.
    /// </summary>
    public SoundReading Analyze(ReadOnlySpan<float> samples, double secondsSinceLast)
    {
        if (samples.IsEmpty) return SoundReading.Silent;
        var centered = WithoutMean(samples);
        var db = Decibels(centered);
        var waited = secondsSinceLast > 0.0 ? secondsSinceLast : 0.0;
        _peakDb = Math.Max(Math.Max(QuietestPeakDb, db), _peakDb - PeakFallDbPerSecond * waited);
        if (db < SilenceDb) return SoundReading.Silent;

        var level = Math.Clamp((db - SilenceDb) / (_peakDb - SilenceDb), 0.0, 1.0);
        var (hz, clarity) = PitchOf(centered);
        return new SoundReading(level, hz, clarity);
    }

    /// <summary>A microphone rests a little off zero; that offset is not sound, so it is taken out first.</summary>
    private static double[] WithoutMean(ReadOnlySpan<float> samples)
    {
        var sum = 0.0;
        foreach (var sample in samples) sum += sample;
        var mean = sum / samples.Length;
        var centered = new double[samples.Length];
        for (var i = 0; i < samples.Length; i++) centered[i] = samples[i] - mean;
        return centered;
    }

    private static double Decibels(double[] samples)
    {
        var energy = 0.0;
        foreach (var sample in samples) energy += sample * sample;
        var rms = Math.Sqrt(energy / samples.Length);
        return 20.0 * Math.Log10(Math.Max(rms, QuietestRms));
    }

    private (double? Hz, double Clarity) PitchOf(double[] samples)
    {
        // Voices and instruments are found well below 1 kHz, so a few samples are averaged into one. That makes
        // the comparison below several times cheaper.
        var factor = Math.Max(1, (int)Math.Floor(sampleRate / DecimatedRateHz));
        var count = samples.Length / factor;
        var rate = sampleRate / factor;
        var signal = new double[count];
        for (var index = 0; index < count; index++)
        {
            var sum = 0.0;
            for (var offset = 0; offset < factor; offset++) sum += samples[index * factor + offset];
            signal[index] = sum / factor;
        }

        var shortestLag = (int)Math.Floor(rate / HighestPitchHz);
        var longestLag = Math.Min((int)Math.Ceiling(rate / LowestPitchHz), count / 2);
        var match = SelfSimilarity(signal, longestLag);

        // Right next to lag 0 the signal always matches itself; the search starts once that has worn off.
        var lag = 1;
        while (lag <= longestLag && match[lag] >= 0.0) lag += 1;
        if (lag > longestLag) return (null, 0.0);

        // The best lag of each stretch of lags at which the signal matches itself.
        var peaks = new List<int>();
        while (lag <= longestLag)
        {
            if (match[lag] <= 0.0)
            {
                lag += 1;
                continue;
            }
            var best = lag;
            while (lag <= longestLag && match[lag] > 0.0)
            {
                if (match[lag] > match[best]) best = lag;
                lag += 1;
            }
            // A stretch that runs into the longest lag and is still rising there has not shown its peak.
            var unfinished = lag > longestLag && best == longestLag;
            if (best >= shortestLag && !unfinished) peaks.Add(best);
        }

        if (peaks.Count == 0) return (null, 0.0);
        var highest = peaks.Max(peak => match[peak]);
        if (highest < ClearEnough) return (null, Math.Clamp(highest, 0.0, 1.0));

        var period = peaks.First(peak => match[peak] >= FirstPeakShare * highest);
        return (rate / (period + PeakShift(match, period, longestLag)), Math.Clamp(match[period], 0.0, 1.0));
    }

    /// <summary>
    /// How well the signal matches itself shifted by each lag from 0 to <paramref name="longestLag"/>: 1 for a
    /// perfect match, -1 for a perfect opposite. It is the normalised square difference function of the McLeod
    /// method.
    /// </summary>
    private static double[] SelfSimilarity(double[] signal, int longestLag)
    {
        var count = signal.Length;
        // squares[i] is the sum of the first i squared samples, so any run of them is one subtraction.
        var squares = new double[count + 1];
        for (var index = 0; index < count; index++) squares[index + 1] = squares[index] + signal[index] * signal[index];

        var match = new double[longestLag + 1];
        for (var lag = 0; lag <= longestLag; lag++)
        {
            var product = 0.0;
            for (var index = 0; index < count - lag; index++) product += signal[index] * signal[index + lag];
            var energy = squares[count - lag] + (squares[count] - squares[lag]);
            match[lag] = energy > 0.0 ? 2.0 * product / energy : 0.0;
        }
        return match;
    }

    /// <summary>
    /// The true peak lies between whole lags; a parabola through the peak and its two neighbours says how far
    /// from <paramref name="lag"/> it is.
    /// </summary>
    private static double PeakShift(double[] match, int lag, int longestLag)
    {
        if (lag + 1 > longestLag) return 0.0;
        var before = match[lag - 1];
        var at = match[lag];
        var after = match[lag + 1];
        var bend = before - 2.0 * at + after;
        return bend != 0.0 ? 0.5 * (before - after) / bend : 0.0;
    }
}
