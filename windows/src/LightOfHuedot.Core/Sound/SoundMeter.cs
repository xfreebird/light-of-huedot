namespace LightOfHuedot.Core;

/// <summary>
/// Takes the windows of samples a microphone delivers and keeps the latest <see cref="SoundReading"/> made
/// from them.
///
/// Windows arrive more often than a show can use them, so one is analysed only when
/// <see cref="MinIntervalMs"/> have passed since the last one that was; the rest are dropped unheard. A reading
/// older than <see cref="FreshForMs"/> counts as silence, so a microphone that has stopped delivering never
/// leaves the lights on a stale sound.
///
/// <see cref="Offer"/> is called from the thread that reads the microphone and <see cref="Reading"/> from the
/// thread that runs the show. Times are milliseconds on any clock that only moves forward.
/// </summary>
public sealed class SoundMeter(double sampleRate)
{
    public const long MinIntervalMs = 60;
    public const long FreshForMs = 500;

    /// <summary>One more than the largest 16-bit sample, so samples land in -1..1.</summary>
    private const float FullScale = 32_768f;

    private sealed record Stamped(SoundReading Reading, long AtMs);

    private readonly SoundAnalyzer _analyzer = new(sampleRate);
    private readonly float[] _window = new float[SoundAnalyzer.WindowSize];

    /// <summary>When the last analysed window arrived; only the microphone's thread touches it.</summary>
    private long? _analysedAtMs;

    private volatile Stamped? _latest;

    /// <summary>
    /// Hands over one window of 16-bit samples that was complete at <paramref name="nowMs"/>. Returns whether
    /// it was analysed.
    /// </summary>
    public bool Offer(ReadOnlySpan<short> samples, long nowMs)
    {
        var before = _analysedAtMs;
        if (before is { } last && nowMs - last < MinIntervalMs) return false;
        var size = Math.Min(samples.Length, _window.Length);
        for (var index = 0; index < size; index++) _window[index] = samples[index] / FullScale;
        var secondsSinceLast = before is { } earlier ? (nowMs - earlier) / 1_000.0 : 0.0;
        _analysedAtMs = nowMs;
        _latest = new Stamped(_analyzer.Analyze(_window.AsSpan(0, size), secondsSinceLast), nowMs);
        return true;
    }

    /// <summary>What is being heard at <paramref name="nowMs"/>: the latest reading, or silence when there is no fresh one.</summary>
    public SoundReading Reading(long nowMs)
    {
        var current = _latest;
        if (current is null) return SoundReading.Silent;
        return nowMs - current.AtMs > FreshForMs ? SoundReading.Silent : current.Reading;
    }
}
