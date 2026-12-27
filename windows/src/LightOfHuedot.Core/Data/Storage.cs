using System.Globalization;
using System.Text;
using System.Text.Json;

namespace LightOfHuedot.Core;

/// <summary>Named texts kept between runs of the app. Setting null forgets the name.</summary>
public interface ISettingsStore
{
    string? Get(string name);

    /// <summary>Writes all of <paramref name="changes"/> at once.</summary>
    void Set(IEnumerable<KeyValuePair<string, string?>> changes);
}

/// <summary>Keeps small secrets (the bridge's application key). The app keeps them in the Windows credential store.</summary>
public interface ISecretStore
{
    /// <summary>Returns false when the value could not be stored.</summary>
    bool Put(string name, string value);

    string? Get(string name);

    void Remove(string name);
}

/// <summary>Settings that live only as long as the app runs: for tests, and for a run that must leave nothing behind.</summary>
public sealed class MemorySettings : ISettingsStore
{
    private readonly Dictionary<string, string> _values = new(StringComparer.Ordinal);

    public string? Get(string name) => _values.TryGetValue(name, out var value) ? value : null;

    public void Set(IEnumerable<KeyValuePair<string, string?>> changes)
    {
        foreach (var (name, value) in changes)
        {
            if (value is null) _values.Remove(name);
            else _values[name] = value;
        }
    }
}

/// <summary>Secrets that live only as long as the app runs.</summary>
public sealed class MemorySecrets : ISecretStore
{
    private readonly Dictionary<string, string> _values = new(StringComparer.Ordinal);

    public bool Put(string name, string value)
    {
        _values[name] = value;
        return true;
    }

    public string? Get(string name) => _values.TryGetValue(name, out var value) ? value : null;

    public void Remove(string name) => _values.Remove(name);
}

/// <summary>
/// Settings in one small JSON file, an object of names and texts. The file is replaced as a whole on every
/// change, so a crash in the middle of writing leaves the old one. A file that cannot be read counts as empty.
/// </summary>
public sealed class JsonFileSettings : ISettingsStore
{
    private readonly string _path;
    private readonly object _gate = new();
    private readonly SortedDictionary<string, string> _values = new(StringComparer.Ordinal);

    public JsonFileSettings(string path)
    {
        _path = path;
        try
        {
            if (!File.Exists(path)) return;
            using var document = JsonDocument.Parse(File.ReadAllBytes(path));
            if (document.RootElement.ValueKind != JsonValueKind.Object) return;
            foreach (var member in document.RootElement.EnumerateObject())
            {
                if (member.Value.ValueKind == JsonValueKind.String) _values[member.Name] = member.Value.GetString() ?? "";
            }
        }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException or JsonException)
        {
            _values.Clear();
        }
    }

    public string? Get(string name)
    {
        lock (_gate) return _values.TryGetValue(name, out var value) ? value : null;
    }

    public void Set(IEnumerable<KeyValuePair<string, string?>> changes)
    {
        lock (_gate)
        {
            foreach (var (name, value) in changes)
            {
                if (value is null) _values.Remove(name);
                else _values[name] = value;
            }
            Write();
        }
    }

    private void Write()
    {
        var map = new JsonMap();
        foreach (var (name, value) in _values) map[name] = value;
        try
        {
            var folder = Path.GetDirectoryName(_path);
            if (!string.IsNullOrEmpty(folder)) Directory.CreateDirectory(folder);
            var fresh = _path + ".new";
            File.WriteAllText(fresh, HueJson.Encode(map), new UTF8Encoding(encoderShouldEmitUTF8Identifier: false));
            File.Move(fresh, _path, overwrite: true);
        }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException)
        {
            // The setting holds for this run; it could not be kept for the next.
        }
    }
}

/// <summary>
/// Everything the app remembers that is not secret: which bridge it is paired with, where shows run, how each
/// show is tuned, the shows the user made, and the settings. The bridge key itself lives in an
/// <see cref="ISecretStore"/>. The names are the ones the Android app uses.
/// </summary>
public sealed class Storage(ISettingsStore store)
{
    private const string CustomShowsKey = "customShows";
    private const string BridgeId = "bridge.id";
    private const string BridgeHost = "bridge.host";
    private const string BridgeName = "bridge.name";
    private const string BridgeFingerprint = "bridge.fingerprint";
    private const string SelectedGroup = "target.group";
    private const string DemoKey = "demo";
    private const string RestoreOnStopKey = "settings.restoreOnStop";
    private const string KeepAwakeKey = "settings.keepAwake";
    private const string AppearanceKey = "settings.appearance";
    private const string SpeedPrefix = "tuning.speed.";
    private const string BrightnessPrefix = "tuning.brightness.";

    public PairedBridge? LoadBridge()
    {
        if (store.Get(BridgeId) is not { } id) return null;
        if (store.Get(BridgeHost) is not { } host) return null;
        if (store.Get(BridgeFingerprint) is not { } fingerprint) return null;
        return new PairedBridge(id, host, store.Get(BridgeName) ?? L10n.HueBridge, fingerprint);
    }

    public void SaveBridge(PairedBridge bridge) => Write(
        (BridgeId, bridge.Id), (BridgeHost, bridge.Host), (BridgeName, bridge.Name), (BridgeFingerprint, bridge.Fingerprint));

    public void ClearBridge() => Write(
        (BridgeId, null), (BridgeHost, null), (BridgeName, null), (BridgeFingerprint, null), (SelectedGroup, null));

    public string? SelectedGroupId
    {
        get => store.Get(SelectedGroup);
        set => Write((SelectedGroup, value));
    }

    public bool Demo
    {
        get => Flag(DemoKey, false);
        set => Write((DemoKey, Word(value)));
    }

    public bool RestoreOnStop
    {
        get => Flag(RestoreOnStopKey, true);
        set => Write((RestoreOnStopKey, Word(value)));
    }

    public bool KeepAwake
    {
        get => Flag(KeepAwakeKey, true);
        set => Write((KeepAwakeKey, Word(value)));
    }

    /// <summary>Light, dark, or as the device is. Kept as the plain word.</summary>
    public Appearance Appearance
    {
        get => AppearanceKeys.FromKey(store.Get(AppearanceKey));
        set => Write((AppearanceKey, value.Key()));
    }

    public ShowTuning? LoadTuning(string showId)
    {
        var speed = store.Get(SpeedPrefix + showId);
        var brightness = store.Get(BrightnessPrefix + showId);
        if (speed is null && brightness is null) return null;
        return new ShowTuning(
            Math.Clamp(Number(speed, ShowTuning.DefaultSpeed), ShowTuning.MinSpeed, ShowTuning.MaxSpeed),
            Math.Clamp(Number(brightness, ShowTuning.DefaultBrightness), ShowTuning.MinBrightness, ShowTuning.MaxBrightness));
    }

    public void SaveTuning(string showId, ShowTuning tuning) => Write(
        (SpeedPrefix + showId, tuning.Speed.ToString("R", CultureInfo.InvariantCulture)),
        (BrightnessPrefix + showId, tuning.Brightness.ToString("R", CultureInfo.InvariantCulture)));

    public void RemoveTuning(string showId) => Write((SpeedPrefix + showId, null), (BrightnessPrefix + showId, null));

    /// <summary>The shows made in the editor, oldest first.</summary>
    public IReadOnlyList<CustomShow> LoadCustomShows() => CustomShowJson.Decode(store.Get(CustomShowsKey));

    public void SaveCustomShows(IEnumerable<CustomShow> shows) => Write((CustomShowsKey, CustomShowJson.Encode(shows)));

    private void Write(params (string Name, string? Value)[] changes) =>
        store.Set(changes.Select(change => new KeyValuePair<string, string?>(change.Name, change.Value)));

    private bool Flag(string name, bool fallback) => store.Get(name) switch
    {
        "true" => true,
        "false" => false,
        _ => fallback,
    };

    private static string Word(bool value) => value ? "true" : "false";

    private static double Number(string? text, double fallback) =>
        text is not null && double.TryParse(text, NumberStyles.Float, CultureInfo.InvariantCulture, out var number) && double.IsFinite(number)
            ? number
            : fallback;
}
