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
/// Everything the app remembers that is not secret: which bridges it is paired with, where shows run, how each
/// show is tuned, the shows the user made, and the settings. The key of each bridge lives in an
/// <see cref="ISecretStore"/>. The names are the ones the Android app uses.
/// </summary>
public sealed class Storage(ISettingsStore store)
{
    private const string CustomShowsKey = "customShows";
    private const string CarryOnKey = "settings.carryOn";
    private const string CarryRefusedPrefix = "carried.refused.";
    private const string CarriedKey = "carried";
    private const string CarriedDemoKey = "carried.demo";
    private const string SoundName = "tuning.soundName.";
    private const string SoundVolume = "tuning.soundVolume.";
    private const string SoundOffKey = "tuning.soundOff.";
    private const string PlaySoundsKey = "settings.playSounds";
    private const string SoundOffersKey = "sound.offers";
    private const string BridgesKey = "bridges";
    private const string FormerBridgeKey = "bridges.former";
    private const string CurrentPlaceKey = "target.place";
    private const string IdSeparator = ",";
    private const string HostPart = "host";
    private const string NamePart = "name";
    private const string FingerprintPart = "fingerprint";

    // The names the one bridge of earlier versions was kept under.
    private const string OneId = "bridge.id";
    private const string OneHost = "bridge.host";
    private const string OneName = "bridge.name";
    private const string OneFingerprint = "bridge.fingerprint";
    private const string OnePlace = "target.group";

    /// <summary>What is kept about one bridge of the list: <c>bridges.&lt;id&gt;.host</c> and so on.</summary>
    private static string BridgeValue(string bridgeId, string what) => $"{BridgesKey}.{bridgeId}.{what}";
    private const string DemoKey = "demo";
    private const string RestoreOnStopKey = "settings.restoreOnStop";
    private const string KeepAwakeKey = "settings.keepAwake";
    private const string AppearanceKey = "settings.appearance";
    private const string SpeedPrefix = "tuning.speed.";
    private const string BrightnessPrefix = "tuning.brightness.";

    /// <summary>The bridges this device is paired with, in the order they were paired (spec/bridges.md, section 1).</summary>
    public IReadOnlyList<PairedBridge> LoadBridges()
    {
        ListTheOneBridge();
        var bridges = new List<PairedBridge>();
        foreach (var id in BridgeIds())
        {
            if (store.Get(BridgeValue(id, HostPart)) is not { } host) continue;
            if (store.Get(BridgeValue(id, FingerprintPart)) is not { } fingerprint) continue;
            bridges.Add(new PairedBridge(id, host, store.Get(BridgeValue(id, NamePart)) ?? L10n.HueBridge, fingerprint));
        }
        return bridges;
    }

    /// <summary>Keeps the bridges as they are now, in this order, and forgets what was kept about any other.</summary>
    public void SaveBridges(IReadOnlyList<PairedBridge> bridges)
    {
        var changes = new List<(string Name, string? Value)>();
        var kept = bridges.Select(bridge => bridge.Id).ToHashSet(StringComparer.Ordinal);
        foreach (var gone in BridgeIds().Where(id => !kept.Contains(id)))
        {
            changes.Add((BridgeValue(gone, HostPart), null));
            changes.Add((BridgeValue(gone, NamePart), null));
            changes.Add((BridgeValue(gone, FingerprintPart), null));
        }
        foreach (var bridge in bridges)
        {
            changes.Add((BridgeValue(bridge.Id, HostPart), bridge.Host));
            changes.Add((BridgeValue(bridge.Id, NamePart), bridge.Name));
            changes.Add((BridgeValue(bridge.Id, FingerprintPart), bridge.Fingerprint));
        }
        changes.Add((BridgesKey, string.Join(IdSeparator, bridges.Select(bridge => bridge.Id))));
        Write([.. changes]);
    }

    private IReadOnlyList<string> BridgeIds() =>
        (store.Get(BridgesKey) ?? "").Split(IdSeparator, StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries);

    /// <summary>
    /// The bridge this device was paired with while the app knew one bridge only, or null when it never was.
    /// What was kept then without naming a bridge, a place or the bridge's key, belongs to this one.
    /// </summary>
    public string? FormerBridgeId => store.Get(FormerBridgeKey);

    /// <summary>The current place, as its key: the bridge's id with the place's id on that bridge.</summary>
    public string? CurrentPlace
    {
        get
        {
            ListTheOneBridge();
            return store.Get(CurrentPlaceKey);
        }
        set => Write((CurrentPlaceKey, value));
    }

    /// <summary>
    /// Earlier versions knew one bridge, kept under names of its own. It becomes the first of the list, and
    /// the place that was chosen on it stays the current place, so nobody pairs or chooses again because of
    /// the update (spec/bridges.md, section 1). The bridge's key is moved by the app model, which has the
    /// store it is in.
    /// </summary>
    private void ListTheOneBridge()
    {
        if (store.Get(BridgesKey) is not null) return;
        if (store.Get(OneId) is not { } id || store.Get(OneHost) is not { } host || store.Get(OneFingerprint) is not { } fingerprint) return;
        var place = store.Get(OnePlace);
        Write(
            (BridgesKey, id),
            (FormerBridgeKey, id),
            (BridgeValue(id, HostPart), host),
            (BridgeValue(id, NamePart), store.Get(OneName)),
            (BridgeValue(id, FingerprintPart), fingerprint),
            // A place kept without a bridge is that place on this bridge.
            (CurrentPlaceKey, place is null ? null : PlaceKey.Of(id, place)),
            (OneId, null), (OneHost, null), (OneName, null), (OneFingerprint, null), (OnePlace, null));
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

    /// <summary>"Shows go on without the app": the bridge carries a show on when the app cannot keep playing. On by default.</summary>
    public bool CarryOn
    {
        get => Flag(CarryOnKey, true);
        set => Write((CarryOnKey, Word(value)));
    }

    /// <summary>Whether a bridge refused, the last time, to take a show the app wanted to hand over.</summary>
    public bool CarryRefused(string bridgeId) => Flag(CarryRefusedPrefix + bridgeId, false);

    public void SetCarryRefused(string bridgeId, bool refused) => Write((CarryRefusedPrefix + bridgeId, refused ? Word(true) : null));

    /// <summary>
    /// What the app handed over to a bridge and has not taken back or found over yet (spec/on-the-bridge.md,
    /// section 4). It stays on this device. Demo mode keeps its own list, of what was playing when the app
    /// was left.
    /// </summary>
    public IReadOnlyList<CarriedPlace> LoadCarried(bool demo = false) => CarriedPlace.Parse(store.Get(demo ? CarriedDemoKey : CarriedKey));

    public void SaveCarried(IReadOnlyList<CarriedPlace> places, bool demo = false) =>
        Write((demo ? CarriedDemoKey : CarriedKey, places.Count == 0 ? null : CarriedPlace.Encode(places)));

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

    /// <summary>What a show keeps about its sound, or null when it has none. The file itself is not here.</summary>
    public ShowSound? LoadSound(string showId)
    {
        if (store.Get(SoundName + showId) is not { } name) return null;
        var volume = double.TryParse(store.Get(SoundVolume + showId), NumberStyles.Float, CultureInfo.InvariantCulture, out var kept) && double.IsFinite(kept)
            ? Math.Clamp(kept, ShowSound.MinVolume, ShowSound.MaxVolume)
            : ShowSound.MaxVolume;
        return new ShowSound(name, volume);
    }

    /// <summary>The volume kept for a show's sound whichever it is: a file of the person's own or the one that came with the app.</summary>
    public double? LoadSoundVolume(string showId) =>
        double.TryParse(store.Get(SoundVolume + showId), NumberStyles.Float, CultureInfo.InvariantCulture, out var kept) && double.IsFinite(kept)
            ? Math.Clamp(kept, ShowSound.MinVolume, ShowSound.MaxVolume)
            : null;

    public void SaveSoundVolume(string showId, double? volume) =>
        Write((SoundVolume + showId, volume?.ToString("R", CultureInfo.InvariantCulture)));

    /// <summary>Whether a show's sound is switched off (spec/show-sound.md, section 5).</summary>
    public bool SoundOff(string showId) => Flag(SoundOffKey + showId, false);

    public void SetSoundOff(string showId, bool off) => Write((SoundOffKey + showId, off ? "true" : null));

    /// <summary>"Play sounds with shows": on by default. It belongs to this device.</summary>
    public bool PlaySounds
    {
        get => Flag(PlaySoundsKey, true);
        set => Write((PlaySoundsKey, value ? null : "false"));
    }

    /// <summary>
    /// The sounds of community shows that are still wanted and not there: being fetched, or failed and
    /// waiting for "Try again" or "Leave it" (spec/community-sound.md, section 4). Kept on this device only.
    /// </summary>
    public IReadOnlyDictionary<string, CommunitySound> LoadSoundOffers()
    {
        var offers = new Dictionary<string, CommunitySound>(StringComparer.Ordinal);
        try
        {
            if (store.Get(SoundOffersKey) is not { Length: > 0 } text) return offers;
            using var document = System.Text.Json.JsonDocument.Parse(text);
            foreach (var each in document.RootElement.EnumerateObject())
            {
                var sound = CommunitySound.Checked(
                    each.Value.GetProperty("file").GetString(),
                    each.Value.GetProperty("size").GetInt32().ToString(CultureInfo.InvariantCulture),
                    each.Value.GetProperty("sum").GetString());
                if (sound is not null) offers[each.Name] = sound;
            }
        }
        catch (Exception error) when (error is System.Text.Json.JsonException or InvalidOperationException or KeyNotFoundException or FormatException)
        {
            // What cannot be read is no offer.
        }
        return offers;
    }

    public void SaveSoundOffers(IReadOnlyDictionary<string, CommunitySound> offers)
    {
        if (offers.Count == 0)
        {
            Write((SoundOffersKey, null));
            return;
        }
        var json = new System.Text.StringBuilder("{");
        foreach (var (showId, sound) in offers)
        {
            if (json.Length > 1) json.Append(',');
            json.Append(HueJson.Quote(showId)).Append(":{\"file\":").Append(HueJson.Quote(sound.File))
                .Append(",\"size\":").Append(sound.Size.ToString(CultureInfo.InvariantCulture))
                .Append(",\"sum\":").Append(HueJson.Quote(sound.Sum)).Append('}');
        }
        Write((SoundOffersKey, json.Append('}').ToString()));
    }

    public void SaveSound(string showId, ShowSound? sound) => Write(
        (SoundName + showId, sound?.FileName),
        (SoundVolume + showId, sound?.Volume.ToString("R", CultureInfo.InvariantCulture)));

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
