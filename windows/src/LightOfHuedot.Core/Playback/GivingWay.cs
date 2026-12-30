namespace LightOfHuedot.Core;

/// <summary>
/// The decision whether a place this app plays gives way to a show that another device started on its lights
/// (spec/on-the-bridge.md, section 9). A mark is what follows <see cref="TakeOver.AppdataPrefix"/> in a
/// scene's <c>appdata</c>; every start writes a new one.
/// </summary>
public static class GivingWay
{
    /// <summary>A scene as the bridge has it now, with the lights its actions name.</summary>
    public readonly record struct SceneSeen(string Id, string? Appdata, IReadOnlyList<string> LightIds);

    /// <summary>
    /// What this app wrote over in its scene of a room or zone: the marks that were there before, and its own
    /// that took their place. A bridge may go on showing an old mark for a while, or not take a new one into a
    /// scene that exists; an old mark must not pass for another device.
    /// </summary>
    public sealed record Replaced(IReadOnlySet<string> Old, string Mark)
    {
        /// <summary>The same after <paramref name="next"/> took the place of what the scene carried.</summary>
        public static Replaced With(Replaced? earlier, string? before, string next)
        {
            var old = new HashSet<string>(earlier?.Old ?? new HashSet<string>(), StringComparer.Ordinal);
            if (earlier is not null) old.Add(earlier.Mark);
            if (before is not null) old.Add(before);
            old.Remove(next);
            return new Replaced(old, next);
        }
    }

    /// <summary>
    /// Decides for one place after a look at its bridge's scenes. <paramref name="remembered"/> is null on the
    /// first look. The second value is what to remember for the next look.
    /// </summary>
    /// <param name="lights">The place's lights.</param>
    /// <param name="ownScenes">The app's scenes of the place itself, or, for all the lights of a bridge, of its rooms.</param>
    /// <param name="written">The mark this start wrote into each of the place's own scenes.</param>
    /// <param name="marksOfThisRun">Every mark this run of the app has written, for whichever place.</param>
    /// <param name="remembered">The mark of each scene that counted when it was last looked at.</param>
    /// <param name="scenes">The bridge's scenes as read now.</param>
    public static (bool GivesWay, IReadOnlyDictionary<string, string> Remembered) Decide(
        IReadOnlyCollection<string> lights,
        IReadOnlyCollection<string> ownScenes,
        IReadOnlyDictionary<string, string> written,
        IReadOnlySet<string> marksOfThisRun,
        IReadOnlyDictionary<string, string>? remembered,
        IReadOnlyList<SceneSeen> scenes)
    {
        // A scene that is gone changes nothing, so what was remembered of it stays.
        var next = new Dictionary<string, string>(remembered ?? new Dictionary<string, string>(), StringComparer.Ordinal);
        var givesWay = false;
        foreach (var scene in scenes)
        {
            if (scene.Appdata?.StartsWith(TakeOver.AppdataPrefix, StringComparison.Ordinal) != true) continue;
            var own = ownScenes.Contains(scene.Id);
            if (!own && !scene.LightIds.Any(lights.Contains)) continue;
            var mark = scene.Appdata[TakeOver.AppdataPrefix.Length..];
            next[scene.Id] = mark;
            if (marksOfThisRun.Contains(mark)) continue;
            givesWay |= remembered is null
                ? own && written.TryGetValue(scene.Id, out var mine) && mine != mark
                : !remembered.TryGetValue(scene.Id, out var before) || before != mark;
        }
        return (givesWay, next);
    }
}
