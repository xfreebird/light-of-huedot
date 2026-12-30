using System.Globalization;
using System.Text;

namespace LightOfHuedot.Core.Tests;

/// <summary>A made-up bridge with lights, rooms and zones. It answers what a bridge answers and keeps what was asked.</summary>
internal sealed class FakeHome(string id, string host, string name)
{
    public sealed class Lamp(string id, bool on, double brightness, bool colour)
    {
        public string Id { get; } = id;
        public bool On { get; set; } = on;
        public double Brightness { get; } = brightness;
        public bool Colour { get; } = colour;

        /// <summary>Whether the light moves through a scene's colours by itself now, and whether it can.</summary>
        public bool Drifts { get; set; }
        public bool CanDrift { get; set; } = true;
    }

    /// <summary>A scene as this bridge keeps it.</summary>
    public sealed class Scene(string id, string group)
    {
        public string Id { get; } = id;
        public string Group { get; } = group;
        public string? Name { get; set; }
        public string? Appdata { get; set; }
        public string Active { get; set; } = "inactive";
        public List<string> Lights { get; set; } = [];
        public string? Written { get; set; }
    }

    private sealed record Group(string Id, string Name, string Grouped, string[] Lights);

    private readonly List<Group> _rooms = [];
    private readonly List<Group> _zones = [];

    public string Id { get; } = id;
    public string Host { get; } = host;
    public string Name { get; } = name;
    public string Key { get; } = $"key-of-{id}";
    public byte[] Certificate { get; } = [0x30, .. Encoding.ASCII.GetBytes(id)];
    public List<Lamp> Lamps { get; } = [];
    public List<Scene> Scenes { get; } = [];

    /// <summary>It answers every request about a scene with an error.</summary>
    public bool RefusesScenes { get; set; }

    /// <summary>A mark written into a scene that exists is answered as done, and is not kept.</summary>
    public bool IgnoresMarks { get; set; }

    /// <summary>After a scene that exists was written, so many readings still show the mark it had before.</summary>
    public int StaleReadings { get; set; }

    private readonly Dictionary<string, (string? Mark, int Left)> _stale = [];

    private string? ShownMark(Scene scene)
    {
        if (!_stale.TryGetValue(scene.Id, out var old) || old.Left == 0) return scene.Appdata;
        _stale[scene.Id] = (old.Mark, old.Left - 1);
        return old.Mark;
    }

    /// <summary>It takes what is asked about scenes and never answers.</summary>
    public bool SilentAboutScenes { get; set; }

    /// <summary>What has to be over before it answers a request to a path; null when it answers at once.</summary>
    public Func<string, Task?>? Delay { get; set; }

    public IEnumerable<FakeBridge.Call> SceneCalls => Calls.Where(call => call.Path.Contains("/scene", StringComparison.Ordinal));

    /// <summary>What was asked about scenes except to list them, which the app does every few seconds while it plays.</summary>
    public IEnumerable<FakeBridge.Call> SceneWrites => SceneCalls.Where(call => call.Method != "GET");

    /// <summary>Another device started a show in a room: it wrote a mark of its own into the scene there.</summary>
    public void StartedElsewhere(string group, string mark = "zzzzzzzzzzz") => Scenes.First(scene => scene.Group == group).Appdata = "lohd." + mark;

    public Lamp LampOf(string lightId) => Lamps.First(lamp => lamp.Id == lightId);

    /// <summary>A scene somebody else made in a room, as the Hue app does.</summary>
    public Scene AddScene(string sceneId, string group, string? appdata = null, string active = "inactive", params string[] lights)
    {
        var scene = new Scene(sceneId, group) { Appdata = appdata, Active = active, Lights = [.. lights] };
        Scenes.Add(scene);
        return scene;
    }
    public List<FakeBridge.Call> Calls { get; } = [];

    /// <summary>Nothing answers at its address.</summary>
    public bool Unreachable { get; set; }

    /// <summary>It answers, and takes the app's key for one it does not know.</summary>
    public bool Refuses { get; set; }

    /// <summary>What it answers instead of its own answer, where this gives one.</summary>
    public Func<FakeBridge.Call, HttpResponse?>? Answer { get; set; }

    public PairedBridge Paired => new(Id, Host, Name, BridgeTrust.FingerprintOf(Certificate));

    public DiscoveredBridge Found => new(Id, Host, Name, "BSB002");

    public IEnumerable<FakeBridge.Call> Puts => Calls.Where(call => call.Method == "PUT");

    /// <summary>The ids of the lights and rooms that commands went to, in the order they went.</summary>
    public IEnumerable<string> PutIds => Puts.Select(call => call.Path[(call.Path.LastIndexOf('/') + 1)..]);

    public FakeHome Light(string lightId, bool on = true, double brightness = 50.0, bool colour = true)
    {
        Lamps.Add(new Lamp(lightId, on, brightness, colour));
        return this;
    }

    public FakeHome Room(string roomId, string roomName, string grouped, params string[] lights)
    {
        _rooms.Add(new Group(roomId, roomName, grouped, lights));
        return this;
    }

    public FakeHome Zone(string zoneId, string zoneName, string grouped, params string[] lights)
    {
        _zones.Add(new Group(zoneId, zoneName, grouped, lights));
        return this;
    }

    private sealed class MaybeSilent(IHueTransport inner, Func<string, bool> silent, Func<string, Task?> delay) : IHueTransport
    {
        public string Host => inner.Host;

        public Task<HttpResponse> Request(
            string method,
            string path,
            string? body = null,
            IReadOnlyDictionary<string, string>? headers = null,
            int readTimeoutMs = HueTimeouts.DefaultReadMs,
            CancellationToken cancel = default)
        {
            var answer = inner.Request(method, path, body, headers, readTimeoutMs, cancel);
            if (!silent(path)) return delay(path) is { } wait ? Later(wait, answer) : answer;
            var never = new TaskCompletionSource<HttpResponse>();
            cancel.Register(() => never.TrySetCanceled(cancel));
            return never.Task;
        }

        private static async Task<HttpResponse> Later(Task wait, Task<HttpResponse> answer)
        {
            await wait;
            return await answer;
        }
    }

    public IHueTransport Transport(BridgeTrust trust) => new MaybeSilent(
        Answering(trust),
        path => SilentAboutScenes && path.Contains("/scene", StringComparison.Ordinal),
        path => Delay?.Invoke(path));

    private FakeBridge Answering(BridgeTrust trust) => new FakeBridge(call =>
    {
        Calls.Add(call);
        if (Unreachable) throw new HueException.Unreachable();
        if (!trust.Accepts(Certificate)) throw new HueException.CertificateChanged();
        if (Answer?.Invoke(call) is { } answer) return answer;
        if (!Refuses && call.Headers.GetValueOrDefault("hue-application-key") == Key && AboutScenesAndLights(call) is { } done) return done;
        if (call.Path == "/api") return new HttpResponse(200, "[{\"success\":{\"username\":\"" + Key + "\"}}]");
        if (Refuses || call.Headers.GetValueOrDefault("hue-application-key") != Key) return new HttpResponse(403, "");
        return call.Path switch
        {
            "/clip/v2/resource/light" => Data(Lamps.Select(LampJson)),
            "/clip/v2/resource/room" => Data(_rooms.Select(room => GroupJson(room, "device", "d-"))),
            "/clip/v2/resource/zone" => Data(_zones.Select(zone => GroupJson(zone, "light", ""))),
            "/clip/v2/resource/bridge_home" => Data([$$"""{"id":"h","children":[],"services":[{"rid":"all-{{Id}}","rtype":"grouped_light"}]}"""]),
            _ => Data([]),
        };
    }) { Host = Host };

    /// <summary>What a real bridge was seen to do with scenes, and with a light that is told something while it drifts.</summary>
    private HttpResponse? AboutScenesAndLights(FakeBridge.Call call)
    {
        const string scenes = "/clip/v2/resource/scene";
        const string lights = "/clip/v2/resource/light/";
        if (call.Method == "PUT" && call.Path.StartsWith(lights, StringComparison.Ordinal))
        {
            var lamp = Lamps.FirstOrDefault(each => each.Id == call.Path[lights.Length..]);
            if (lamp is null) return null;
            using var said = System.Text.Json.JsonDocument.Parse(call.Body ?? "{}");
            if (said.RootElement.TryGetProperty("on", out var on)) lamp.On = on.GetProperty("on").GetBoolean();
            // A command to one light ends the drift in that light and makes the scene inactive.
            lamp.Drifts = false;
            foreach (var scene in Scenes.Where(scene => scene.Lights.Contains(lamp.Id) && scene.Active == "dynamic_palette")) scene.Active = "inactive";
            return null;
        }
        if (!call.Path.StartsWith(scenes, StringComparison.Ordinal)) return null;
        if (RefusesScenes) return new HttpResponse(400, """{"errors":[{"description":"no"}],"data":[]}""");
        if (call.Method == "GET")
        {
            return Data(Scenes.Select(scene => (scene, mark: ShownMark(scene))).Select(each => Listed(each.scene, each.mark)));
            static string Listed(Scene scene, string? mark) =>
                "{\"id\":\"" + scene.Id + "\",\"group\":{\"rid\":\"" + scene.Group + "\",\"rtype\":\"room\"}," +
                "\"metadata\":{\"name\":\"" + scene.Name + "\"" + (mark is null ? "" : ",\"appdata\":\"" + mark + "\"") + "}," +
                "\"actions\":[" + string.Join(",", scene.Lights.Select(light => "{\"target\":{\"rid\":\"" + light + "\",\"rtype\":\"light\"}}")) + "]," +
                "\"status\":{\"active\":\"" + scene.Active + "\"}}";
        }
        using var body = System.Text.Json.JsonDocument.Parse(string.IsNullOrEmpty(call.Body) ? "{}" : call.Body);
        var root = body.RootElement;
        if (call.Method == "POST")
        {
            var made = new Scene($"scene-{Scenes.Count + 1:D2}-{Id[^4..]}", root.GetProperty("group").GetProperty("rid").GetString()!);
            Write(made, root, call.Body);
            Scenes.Add(made);
            return Data(["{\"rid\":\"" + made.Id + "\",\"rtype\":\"scene\"}"]);
        }
        var known = Scenes.FirstOrDefault(scene => scene.Id == call.Path[(scenes.Length + 1)..]);
        if (known is null) return new HttpResponse(404, """{"errors":[{"description":"Not Found"}],"data":[]}""");
        if (call.Method == "DELETE")
        {
            // Deleting a scene while it plays does not stop the lights.
            Scenes.Remove(known);
            return Data([]);
        }
        if (root.TryGetProperty("recall", out var recall))
        {
            if (root.EnumerateObject().Count() > 1)
            {
                return new HttpResponse(400, """{"errors":[{"description":"Recall cannot be combined with modifying 'speed'"}],"data":[]}""");
            }
            var moving = recall.GetProperty("action").GetString() == "dynamic_palette";
            // Recalling a scene of the room ends what another scene was doing with those lights.
            foreach (var other in Scenes.Where(other => other != known && other.Lights.Intersect(known.Lights).Any() && other.Active != "inactive")) other.Active = "inactive";
            known.Active = moving ? "dynamic_palette" : "static";
            foreach (var lamp in Lamps.Where(lamp => known.Lights.Contains(lamp.Id)))
            {
                lamp.On = true;
                lamp.Drifts = moving && lamp.CanDrift;
            }
            return Data([]);
        }
        // Writing into a playing scene makes it inactive, while the lights drift on.
        var old = known.Appdata;
        Write(known, root, call.Body);
        if (IgnoresMarks) known.Appdata = old;
        if (StaleReadings > 0) _stale[known.Id] = (old, StaleReadings);
        if (known.Active == "dynamic_palette") known.Active = "inactive";
        return Data([]);
    }

    private static void Write(Scene scene, System.Text.Json.JsonElement root, string? body)
    {
        scene.Written = body;
        if (root.TryGetProperty("metadata", out var metadata))
        {
            if (metadata.TryGetProperty("name", out var name)) scene.Name = name.GetString();
            if (metadata.TryGetProperty("appdata", out var appdata)) scene.Appdata = appdata.GetString();
        }
        if (root.TryGetProperty("actions", out var actions))
        {
            scene.Lights = actions.EnumerateArray().Select(action => action.GetProperty("target").GetProperty("rid").GetString()!).ToList();
        }
    }

    private static HttpResponse Data(IEnumerable<string> items) => new(200, $$"""{"errors":[],"data":[{{string.Join(",", items)}}]}""");

    private static string LampJson(Lamp lamp)
    {
        var brightness = lamp.Brightness.ToString(CultureInfo.InvariantCulture);
        var colour = lamp.Colour ? ""","color":{"xy":{"x":0.4,"y":0.3}}""" : "";
        return "{\"id\":\"" + lamp.Id + "\",\"owner\":{\"rid\":\"d-" + lamp.Id + "\",\"rtype\":\"device\"}," +
            "\"metadata\":{\"name\":\"Lamp " + lamp.Id + "\"}," +
            "\"on\":{\"on\":" + (lamp.On ? "true" : "false") + "},\"dimming\":{\"brightness\":" + brightness + "}," +
            "\"color_temperature\":{\"mirek\":null,\"mirek_schema\":{\"mirek_minimum\":153,\"mirek_maximum\":500}}," +
            "\"dynamics\":{\"status\":\"" + (lamp.Drifts ? "dynamic_palette" : "none") + "\"," +
            "\"status_values\":[\"none\"" + (lamp.CanDrift ? ",\"dynamic_palette\"" : "") + "]}" +
            colour + "}";
    }

    private static string GroupJson(Group group, string childType, string childPrefix)
    {
        var children = string.Join(",", group.Lights.Select(light => $$"""{"rid":"{{childPrefix}}{{light}}","rtype":"{{childType}}"}"""));
        return $$"""
            {"id":"{{group.Id}}","metadata":{"name":"{{group.Name}}"},"children":[{{children}}],
             "services":[{"rid":"{{group.Grouped}}","rtype":"grouped_light"}]}
            """;
    }
}

/// <summary>The app with however many made-up bridges, a made-up network and a clock the test moves by hand.</summary>
internal sealed class Net
{
    private sealed class Finder(Net net) : IBridgeFinder
    {
        public Task<DiscoveredBridge> Probe(string rawHost, CancellationToken cancel = default) =>
            net.Homes.FirstOrDefault(home => home.Host == HueHost.Normalise(rawHost)) is { Unreachable: false } home
                ? Task.FromResult(home.Found)
                : Task.FromException<DiscoveredBridge>(new HueException.Unreachable());

        public Task Search(Action<DiscoveredBridge> found, CancellationToken cancel)
        {
            net.Searches.Add((found, cancel));
            return Task.CompletedTask;
        }
    }

    public VirtualScheduler Scheduler { get; } = new();
    public MemorySettings Settings { get; } = new();
    public MemorySecrets Secrets { get; } = new();
    public List<FakeHome> Homes { get; } = [];
    public List<(Action<DiscoveredBridge> Found, CancellationToken Cancel)> Searches { get; } = [];
    public Storage Storage => new(Settings);

    /// <summary>The time of day, which the tests set; it moves with the scheduler's clock.</summary>
    public long WallStartMs { get; set; } = 1_800_000_000_000;

    public long WallMs => WallStartMs + Scheduler.NowMs;

    /// <summary>The first bridge: an office with two lights and a desk zone inside it, and a hall with one.</summary>
    public static FakeHome First() => new FakeHome("001788fffe1a2b3c", "192.0.2.20", "Hue Bridge")
        .Light("l1", on: true, brightness: 40.0)
        .Light("l2", on: false, brightness: 10.0)
        .Light("l3", on: true, brightness: 75.0, colour: false)
        .Room("r1", "Office", "g1", "l1", "l2")
        .Room("r2", "Hall", "g2", "l3")
        .Zone("z1", "Desk", "gz1", "l1");

    /// <summary>
    /// A second bridge that was never renamed either. Its office has the ids the first one's has, which is
    /// what two bridges set up the same way can look like.
    /// </summary>
    public static FakeHome Second() => new FakeHome("001788fffe4d5e6f", "192.0.2.21", "Hue Bridge")
        .Light("l1", on: true, brightness: 60.0)
        .Light("l2", on: true, brightness: 60.0)
        .Light("l9", on: true, brightness: 20.0)
        .Room("r1", "Office", "g1", "l1", "l2")
        .Room("r9", "Garden", "g9", "l9");

    /// <summary>The bridges exist on the network.</summary>
    public Net With(params FakeHome[] homes)
    {
        Homes.AddRange(homes);
        return this;
    }

    /// <summary>The bridges exist, and the app was paired with them on an earlier day, in this order.</summary>
    public Net Paired(params FakeHome[] homes)
    {
        With(homes);
        Storage.SaveBridges(homes.Select(home => home.Paired).ToList());
        foreach (var home in homes) Secrets.Put(AppModel.KeyName(home.Id), home.Key);
        return this;
    }

    /// <summary>Where the copies of the shows' sounds are kept, when a test has sounds.</summary>
    public string? SoundFolder { get; set; }

    public FakePlayer Player { get; } = new();

    public IMicrophone Microphone { get; set; } = new NoMicrophone();

    /// <summary>Where the sounds the built-in shows come with are, when a test has them.</summary>
    public string? BuiltInFolder { get; set; }

    /// <summary>What stands in for the website. No test ever asks the real one.</summary>
    public FakeFetcher Fetcher { get; } = new();

    public AppModel Start(bool demo = false, int demoBridges = 1)
    {
        // Whatever is awaited finishes on the thread that moves the clock, in the order the test says.
        SynchronizationContext.SetSynchronizationContext(null);
        var model = new AppModel(
            Scheduler,
            new Storage(Settings),
            Secrets,
            new Finder(this),
            Microphone,
            (host, trust) => Homes.First(home => home.Host == host).Transport(trust),
            startInDemo: demo,
            demoBridges: demoBridges,
            wallClock: () => WallMs,
            sounds: SoundFolder is null ? null : new SoundFiles(SoundFolder, inBackground: false),
            soundPlayer: Player,
            builtInSounds: BuiltInFolder,
            soundFetcher: Fetcher);
        Scheduler.RunCurrent();
        return model;
    }

    /// <summary>A bridge shows up for every search that is still looking.</summary>
    public void Announce(FakeHome home)
    {
        foreach (var (found, cancel) in Searches.ToArray())
        {
            if (!cancel.IsCancellationRequested) found(home.Found);
        }
        Scheduler.RunCurrent();
    }

    public static string Key(FakeHome home, string placeId) => PlaceKey.Of(home.Id, placeId);
}

/// <summary>A microphone that is there and hears one steady tone.</summary>
internal sealed class HearingMicrophone : IMicrophone
{
    public bool IsAllowed => true;

    public bool Start() => true;

    public void Stop()
    {
    }

    public SoundReading Reading() => new(1.0, 220.0, 1.0);
}

/// <summary>A player that plays nothing and writes down what it was told.</summary>
internal sealed class FakePlayer : ISoundPlayer
{
    private Action? _failed;

    public List<string> Log { get; } = [];

    /// <summary>Which files this device can play: everything but text, unless a test says otherwise.</summary>
    public Func<string, bool> Plays { get; set; } = path => !path.EndsWith(".txt", StringComparison.Ordinal);

    public Task<bool> CanPlay(string path) => Task.FromResult(Plays(path));

    public void Start(string path, double volume, Action failed)
    {
        _failed = failed;
        Log.Add($"start {Path.GetFileName(path)} {volume.ToString(System.Globalization.CultureInfo.InvariantCulture)}");
    }

    public void Pause() => Log.Add("pause");

    public void Resume() => Log.Add("resume");

    public void SetVolume(double volume) => Log.Add($"volume {volume.ToString(System.Globalization.CultureInfo.InvariantCulture)}");

    public void Stop(bool atOnce) => Log.Add(atOnce ? "let go" : "stop");

    /// <summary>The file that plays turns out to be damaged.</summary>
    public void Fail() => _failed?.Invoke();
}

/// <summary>A website that is not there: it writes down what it was asked for and answers what a test says.</summary>
internal sealed class FakeFetcher : ISoundFetcher
{
    /// <summary>Every address asked for, with the limit given.</summary>
    public List<string> Asked { get; } = [];

    /// <summary>What the website answers; until a test says otherwise, that the file is not there.</summary>
    public Func<string, Task<byte[]>> Answer { get; set; } = _ => throw new SoundFetchRefused(SoundFetchRefused.Reason.NotFound);

    public Task<byte[]> Fetch(string address, int limit, CancellationToken cancel = default)
    {
        Asked.Add($"{address} {limit}");
        try
        {
            return Answer(address);
        }
        catch (SoundFetchRefused refused)
        {
            return Task.FromException<byte[]>(refused);
        }
    }
}

/// <summary>A folder of its own for one test, gone when the test is over.</summary>
internal sealed class TempFolder : IDisposable
{
    public string Path { get; } = System.IO.Path.Combine(System.IO.Path.GetTempPath(), "lohd-tests-" + Guid.NewGuid().ToString("N"));

    public TempFolder() => Directory.CreateDirectory(Path);

    public string File(string name, int bytes = 64)
    {
        var path = System.IO.Path.Combine(Path, name);
        System.IO.File.WriteAllBytes(path, new byte[bytes]);
        return path;
    }

    public void Dispose()
    {
        try
        {
            Directory.Delete(Path, recursive: true);
        }
        catch (IOException)
        {
            // The system clears its temporary folder by itself.
        }
    }
}
