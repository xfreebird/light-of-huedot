namespace LightOfHuedot.Core;

/// <summary>
/// The sounds the built-in shows come with (spec/show-sound.md, section 5): one for every built-in show but
/// Live Sound, which listens and has none. The files are <c>sounds/builtin/&lt;show id&gt;.mp3</c> in the
/// repository, listed in <c>sounds/builtin/sounds.json</c>; the app carries them in a folder beside itself.
/// A test compares this list with that file.
/// </summary>
public static class BuiltInSounds
{
    /// <summary>The folder beside the app that holds them.</summary>
    public const string Folder = "Sounds";

    /// <summary>The shows that come with a sound, in the order of the catalogue.</summary>
    public static IReadOnlyList<string> ShowIds { get; } =
    [
        "aurora", "sunset", "ocean", "rainbow", "campfire", "thunder", "running-dot", "disco",
        "starlight", "fireworks", "lava", "zen", "yoga", "meditation", "rock", "gratitude",
    ];

    /// <summary>The name of the file a show's sound is in, or null for a show that comes with none.</summary>
    public static string? FileOf(string showId) => ShowIds.Contains(showId) ? showId + ".mp3" : null;

    /// <summary>
    /// Where each show's sound is in <paramref name="folder"/>. A file that is not there is left out: its
    /// show then has no sound of its own, like a show from the editor.
    /// </summary>
    public static IReadOnlyDictionary<string, string> In(string? folder)
    {
        var found = new Dictionary<string, string>(StringComparer.Ordinal);
        if (folder is null) return found;
        foreach (var id in ShowIds)
        {
            var path = Path.Combine(folder, FileOf(id)!);
            if (File.Exists(path)) found[id] = path;
        }
        return found;
    }
}
