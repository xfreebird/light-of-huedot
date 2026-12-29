namespace LightOfHuedot.Core;

/// <summary>
/// The decision the app makes when it runs again and finds a place it handed over to the bridge
/// (spec/on-the-bridge.md, section 5): is the show still playing there, or is it over.
/// </summary>
public static class TakeOver
{
    public enum Result
    {
        /// <summary>The bridge still carries the show: the app plays it again, from its beginning.</summary>
        Playing,

        /// <summary>Someone has used the lights since, or another device put its own show there.</summary>
        Over,
    }

    /// <summary>The app's scene of the place as the bridge has it now.</summary>
    public readonly record struct SceneSeen(string? Appdata, string Active);

    /// <summary>A light of the place as the bridge has it now: on or off, still drifting, able to drift at all.</summary>
    public readonly record struct LightSeen(bool On, bool Drifts, bool Can);

    /// <summary>What begins the <c>appdata</c> of every scene the app keeps; the show's mark follows it.</summary>
    public const string AppdataPrefix = "lohd.";

    /// <summary>
    /// Decides for one place. <paramref name="scene"/> is null when the app's scene is gone;
    /// <paramref name="other"/> says that another scene with one of these lights is playing. The second value
    /// lists the positions of the lights that still drift and are to be given the colour and the brightness
    /// they had before the show, without being switched on or off.
    /// </summary>
    public static (Result Result, IReadOnlyList<int> Still) Decide(string mark, SceneSeen? scene, bool other, IReadOnlyList<LightSeen> lights)
    {
        if (scene is { } mine && mine.Appdata != AppdataPrefix + mark) return (Result.Over, []);
        if (scene is { Active: HueScene.DynamicPalette }) return (Result.Playing, []);
        if (other) return (Result.Over, []);
        var drifting = Enumerable.Range(0, lights.Count).Where(index => lights[index].Drifts).ToList();
        var allOn = lights.All(light => light.On);
        var allThatCan = lights.Where(light => light.Can).All(light => light.Drifts);
        if (lights.Count > 0 && allOn && allThatCan && drifting.Count > 0) return (Result.Playing, []);
        return (Result.Over, drifting);
    }
}
