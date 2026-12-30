namespace LightOfHuedot.Core;

/// <summary>How things are between the app and one paired bridge.</summary>
public enum BridgeState
{
    /// <summary>It answers.</summary>
    Reachable,

    /// <summary>It does not answer at the address the app has for it.</summary>
    Unreachable,

    /// <summary>It answers, but no longer accepts this app, or is not the bridge that was paired.</summary>
    NeedsPairing,
}

/// <summary>One paired bridge as the screens list it. <c>Name</c> is its name as it is written among the others.</summary>
public sealed record BridgeInfo(PairedBridge Bridge, string Name, BridgeState State, string? Problem, int Lights, bool CarryRefused = false);

/// <summary>
/// What plays in one place, as the screens and the window's title tell it. <c>Engine</c> is null and
/// <c>OnTheBridge</c> true while the bridge carries the show on by itself.
/// </summary>
public sealed record PlayingPlace(HueGroup Place, string PlaceName, ShowConfig Config, long StartedAtMs, ShowEngine? Engine, bool OnTheBridge);

/// <summary>
/// The part of the model that knows the paired bridges (spec/bridges.md), their places, and the shows playing
/// in them (spec/rooms.md).
/// </summary>
public sealed partial class AppModel
{
    private const string AppKeyName = "bridge.appKey";
    private const int MaxFailures = 8;

    /// <summary>One paired bridge: what the app keeps about it, its connection, its own queue and its own budget.</summary>
    private sealed class BridgeLink(PairedBridge bridge, string? key)
    {
        public PairedBridge Bridge = bridge;
        public string? Key = key;
        public HueApi? Api;
        public CommandQueue? Queue;
        public IReadOnlyList<HueLight> Lights = [];
        public IReadOnlyList<HueGroup> Places = [];
        public BridgeState State = key is null ? BridgeState.NeedsPairing : BridgeState.Reachable;
        public string? Problem = key is null ? L10n.HueErrorNotAccepted : null;
        public bool Refreshing;
        public int FailureStreak;

        /// <summary>The app's scenes on this bridge, by the room or zone each is in; null until the bridge was asked.</summary>
        public Dictionary<string, string>? Scenes;
        public Task<bool>? ReadingScenes;

        /// <summary>The mark last seen in the app's scene of each room or zone, and what the app wrote over there.</summary>
        public readonly Dictionary<string, string> Marks = new(StringComparer.Ordinal);
        public readonly Dictionary<string, GivingWay.Replaced> Replaced = new(StringComparer.Ordinal);
        public bool TakingOver;

        /// <summary>The app is looking at the scenes of this bridge; and it was asked to look again since it began.</summary>
        public bool Looking;
        public bool LookAgain;

        /// <summary>The next look, while one is waiting for its time.</summary>
        public IDisposable? NextLook;

        /// <summary>Who waits to hear whether the bridge took a command, by the command's key.</summary>
        public readonly Dictionary<string, List<TaskCompletionSource<bool>>> Awaited = new(StringComparer.Ordinal);

        public string Id => Bridge.Id;
    }

    private readonly List<BridgeLink> _links = [];
    private readonly PlayingPlaces _playing;
    private readonly Func<long> _wallClock;
    private readonly int _demoBridges;
    private PlaceList? _places;

    /// <summary>The place that was chosen on a real bridge, and the one chosen in demo mode, which is not kept.</summary>
    private string? _chosenPlace;
    private string? _demoPlace;

    /// <summary>The queues that still have something to say to a bridge after a show has stopped.</summary>
    private readonly HashSet<CommandQueue> _draining = [];

    // region Bridges

    /// <summary>The name a bridge's key is kept under in the secret store.</summary>
    public static string KeyName(string bridgeId) => $"{AppKeyName}.{bridgeId}";

    /// <summary>The paired bridges in the order they were paired; in demo mode, the bridges that are not there.</summary>
    public IReadOnlyList<BridgeInfo> Bridges
    {
        get
        {
            if (Demo)
            {
                return DemoPlaces.Bridges(_demoBridges)
                    .Select(bridge => new BridgeInfo(
                        new PairedBridge(bridge.Id, "", bridge.Name, ""),
                        bridge.Name,
                        BridgeState.Reachable,
                        null,
                        bridge.Places.Sum(place => place.LightIds.Count)))
                    .ToList();
            }
            var names = PlaceList.BridgeNames(_links.Select(link => (link.Id, link.Bridge.Name)).ToList());
            return _links
                .Select(link => new BridgeInfo(
                    link.Bridge, names[link.Id], link.State, link.Problem,
                    // The lights a show can use: a plug that only switches is none.
                    link.Lights.Count(light => light.SupportsDimming),
                    CarryOn && _storage.CarryRefused(link.Id)))
                .ToList();
        }
    }

    /// <summary>The bridge that was paired first, or null when none is.</summary>
    public PairedBridge? Bridge => _links.FirstOrDefault()?.Bridge;

    /// <summary>Every light of every bridge that answers.</summary>
    public IReadOnlyList<HueLight> Lights => _links.SelectMany(link => link.Lights).ToList();

    /// <summary>True while a bridge is being asked for its lights and places.</summary>
    public bool Refreshing => _links.Any(link => link.Refreshing);

    /// <summary>
    /// A problem worth showing on the home screen, or null. With several bridges a problem of one of them has
    /// that bridge's name before it.
    /// </summary>
    public string? ErrorMessage
    {
        get
        {
            if (_errorMessage is not null) return _errorMessage;
            if (Demo) return null;
            return ProblemLink() is { Problem: { } problem } link ? Named(link, problem) : null;
        }
        private set => Set(ref _errorMessage, value);
    }

    /// <summary>The bridge <see cref="ErrorMessage"/> is about has stopped accepting this app (or is no longer the paired one): only pairing again helps.</summary>
    public bool NeedsPairing => !Demo && _errorMessage is null && ProblemLink()?.State == BridgeState.NeedsPairing;

    /// <summary>The bridge <see cref="ErrorMessage"/> is about, or null when it is about none.</summary>
    public PairedBridge? ProblemBridge => !Demo && _errorMessage is null ? ProblemLink()?.Bridge : null;

    /// <summary>Whether a bridge that was found is one this device is paired with and need not be paired again.</summary>
    public bool IsPaired(string bridgeId) => LinkOf(bridgeId) is { State: not BridgeState.NeedsPairing };

    private BridgeLink? LinkOf(string? bridgeId) => _links.FirstOrDefault(link => link.Id == bridgeId);

    private BridgeLink? ProblemLink() => _links.FirstOrDefault(link => link.Problem is not null);

    private string Named(BridgeLink link, string message) =>
        _links.Count > 1 ? L10n.BridgeNamedMessage(BridgeNameOf(link), message) : message;

    private string BridgeNameOf(BridgeLink link) =>
        PlaceList.BridgeNames(_links.Select(each => (each.Id, each.Bridge.Name)).ToList())[link.Id];

    /// <summary>Reads the bridges this device is paired with, each with its key.</summary>
    private void ReadBridges()
    {
        var saved = _storage.LoadBridges().Select(bridge => new BridgeLink(bridge, KeyOf(bridge.Id))).ToList();
        // Without a single key there is nothing to show: the app starts with the search, as when it is new.
        if (saved.All(link => link.Key is null)) return;
        _links.AddRange(saved);
        foreach (var link in saved) Connect(link);
        _chosenPlace = _storage.CurrentPlace;
    }

    private string? KeyOf(string bridgeId)
    {
        if (_secrets.Get(KeyName(bridgeId)) is { } key) return key;
        // The one bridge of earlier versions had its key kept without the bridge being named. It moves to the
        // bridge's own name; where the store refuses, it is read from where it is.
        if (bridgeId != _storage.FormerBridgeId || _secrets.Get(AppKeyName) is not { } former) return null;
        if (_secrets.Put(KeyName(bridgeId), former)) _secrets.Remove(AppKeyName);
        return former;
    }

    private void SaveBridges() => _storage.SaveBridges(_links.Select(link => link.Bridge).ToList());

    /// <summary>Opens the connection to a bridge at the address the app has for it, with a queue and a budget of its own.</summary>
    private void Connect(BridgeLink link)
    {
        link.Queue?.Clear();
        AnswerNone(link);
        link.FailureStreak = 0;
        if (link.Key is not { } key)
        {
            link.Api = null;
            link.Queue = null;
            return;
        }
        var client = new HueApi(_transportTo(link.Bridge.Host, new BridgeTrust(link.Bridge.Fingerprint)), key);
        link.Api = client;
        link.Queue = new CommandQueue(
            _scheduler,
            command => SendTo(link, client, command),
            (command, error) =>
            {
                OnCommandFailed(link, command, error);
                Answer(link, command.Key, taken: false);
            },
            command =>
            {
                link.FailureStreak = 0;
                _playing.CommandSent(command, link.Id);
                Answer(link, command.Key, taken: true);
            });
    }

    private void FinishPairing(DiscoveredBridge target, string key, string fingerprint)
    {
        if (!_secrets.Put(KeyName(target.Id), key))
        {
            PairState = new PairState.Failed(L10n.PairKeyNotStored);
            return;
        }
        var paired = new PairedBridge(target.Id, target.Host, target.Name ?? L10n.HueBridge, fingerprint);
        var first = _links.Count == 0;
        if (Demo) _playing.StopAll(restore: false);
        var link = LinkOf(target.Id);
        if (link is null)
        {
            link = new BridgeLink(paired, key);
            _links.Add(link);
        }
        else
        {
            // Paired again: it keeps its place in the list.
            link.Bridge = paired;
            link.Key = key;
        }
        link.State = BridgeState.Reachable;
        link.Problem = null;
        Connect(link);
        SaveBridges();
        _storage.Demo = false;
        CancelScan();
        Demo = false;
        ErrorMessage = null;
        // The first bridge opens the home screen. One more goes back to Settings, where it is listed now.
        Stack = first ? [] : [.. Stack.Where(screen => screen is Screen.Settings)];
        PairState = new PairState.Idle();
        PairTarget = null;
        Phase = Phase.Ready;
        Touch();
        RefreshOne(link);
    }

    /// <summary>
    /// Disconnects one bridge and forgets its key. Only the shows of its places stop; the others play on. The
    /// current place, when it was one of its places, becomes the first place of the first bridge that is left.
    /// </summary>
    public void DisconnectBridge(string bridgeId)
    {
        if (LinkOf(bridgeId) is not { } link) return;
        _playing.StopBridge(bridgeId, RestoreOnStop);
        // Its queue is left to finish putting the lights back, and to delete the scenes the app kept on it;
        // it is just no longer ours.
        _links.Remove(link);
        HoldUntilSent(link.Queue);
        _ = DeleteScenes(link);
        _storage.SetCarryRefused(bridgeId, false);
        _secrets.Remove(KeyName(bridgeId));
        if (_storage.FormerBridgeId == bridgeId) _secrets.Remove(AppKeyName);
        SaveBridges();
        if (_chosenPlace is { } chosen && PlaceKey.BridgeOf(chosen) == bridgeId)
        {
            _chosenPlace = null;
            _storage.CurrentPlace = null;
        }
        Touch();
        if (_links.Count > 0) return;
        CancelScan();
        ErrorMessage = null;
        ClearStack();
        Phase = Phase.Connect;
        StartScan();
    }

    // endregion

    // region Demo mode

    public void EnterDemo()
    {
        CancelScan();
        CancelPairing();
        _demoPlace = null;
        Demo = true;
        _storage.Demo = true;
        ClearStack();
        Phase = Phase.Ready;
    }

    public void LeaveDemo()
    {
        _playing.StopAll(restore: false);
        Demo = false;
        _storage.Demo = false;
        ClearStack();
        if (_links.Count > 0)
        {
            Phase = Phase.Ready;
            Refresh();
        }
        else
        {
            Phase = Phase.Connect;
            StartScan();
        }
    }

    // endregion

    // region Places

    /// <summary>The places of every bridge, and what each is called; in demo mode, the demo places.</summary>
    public PlaceList Places => _places ??= new PlaceList(Demo
        ? DemoPlaces.Bridges(_demoBridges)
        : _links.Select(link => new BridgePlaces(link.Id, link.Bridge.Name, link.Places)).ToList());

    /// <summary>Every place, bridge by bridge.</summary>
    public IReadOnlyList<HueGroup> Groups => Places.All;

    /// <summary>
    /// The current place: the one the screens act on, and the one a show starts in when nothing says where.
    /// Choosing another never stops anything.
    /// </summary>
    public HueGroup? CurrentPlace => Places.Current(Demo ? _demoPlace : _chosenPlace);

    public void SelectPlace(string placeKey)
    {
        if (Places.Place(placeKey) is null) return;
        if (Demo)
        {
            _demoPlace = placeKey;
        }
        else if (_chosenPlace != placeKey)
        {
            _chosenPlace = placeKey;
            _storage.CurrentPlace = placeKey;
        }
        Touch();
    }

    /// <summary>The lights of a place in dot order.</summary>
    public IReadOnlyList<HueLight> LightsOf(HueGroup place)
    {
        if (LinkOf(place.BridgeId) is not { } link) return [];
        var byId = new Dictionary<string, HueLight>(StringComparer.Ordinal);
        foreach (var light in link.Lights) byId[light.Id] = light;
        return place.LightIds.Where(byId.ContainsKey).Select(id => byId[id]).ToList();
    }

    /// <summary>The lights a show would run on in the current place, in dot order.</summary>
    public IReadOnlyList<HueLight> TargetLights => CurrentPlace is { } place ? LightsOf(place) : [];

    /// <summary>How many dots a show has in a place.</summary>
    public int CountIn(HueGroup place) => Demo ? place.LightIds.Count : LightsOf(place).Count;

    public int TargetCount => CurrentPlace is { } place ? CountIn(place) : 0;

    /// <summary>Whether "all dots at once" can be sent as a single room command in the current place.</summary>
    public bool GroupAvailable => CurrentPlace?.GroupedLightId is not null;

    public string TargetLabel
    {
        get
        {
            if (CurrentPlace is { } place) return PlaceLabel(place);
            return Refreshing ? L10n.HomeLoadingLights : L10n.HomeNoLightsFound;
        }
    }

    /// <summary>A place by its name where it stands alone, with how many lights it has.</summary>
    public string PlaceLabel(HueGroup place) => L10n.CommonTwoParts(
        Places.NameAlone(place),
        Demo ? L10n.CountDots(place.LightIds.Count) : LightCount(place.LightIds.Count));

    public static string LightCount(int count) => L10n.CountLights(count);

    public void Refresh()
    {
        if (Demo) return;
        foreach (var link in _links.ToList()) RefreshOne(link);
    }

    private void RefreshOne(BridgeLink link)
    {
        if (link.Refreshing || link.Api is null) return;
        link.Refreshing = true;
        Touch();
        _ = RunRefresh(link);
    }

    private async Task RunRefresh(BridgeLink link)
    {
        try
        {
            try
            {
                await LoadLights(link);
            }
            catch (HueException.Unreachable)
            {
                // The router may have given the bridge a new address: look for it by its id.
                if (!await Relocate(link)) throw;
                await LoadLights(link);
            }
            // It answers: what it was given to carry is asked about.
            await TakeOverOn(link);
        }
        catch (HueException error)
        {
            if (_links.Contains(link)) Report(link, error);
            // Its places are shown as playing on the bridge, and it is asked again later.
            if (_carried.Keys.Any(session => session.Place.BridgeId == link.Id))
            {
                _scheduler.After(TakeOverRetryMs, () =>
                {
                    if (_links.Contains(link) && !Demo) RefreshOne(link);
                });
            }
        }
        finally
        {
            link.Refreshing = false;
            Touch();
        }
    }

    private async Task LoadLights(BridgeLink link)
    {
        if (link.Api is not { } client) return;
        var freshLights = await client.FetchLights();
        var freshGroups = await client.FetchGroups(freshLights);
        // Disconnected, or paired again, while this one was answering.
        if (!ReferenceEquals(link.Api, client) || !_links.Contains(link)) return;
        link.Lights = freshLights;
        link.Places = freshGroups.Select(place => place with { BridgeId = link.Id }).ToList();
        link.State = BridgeState.Reachable;
        link.Problem = null;
        if (_links.Count == 1) ErrorMessage = null;
        Touch();
    }

    private async Task<bool> Relocate(BridgeLink link)
    {
        if (link.Key is null) return false;
        var before = link.Bridge;
        var found = await FindById(link.Id, RelocateMs);
        if (found is null || found.Host == before.Host) return false;
        if (!_links.Contains(link) || !ReferenceEquals(link.Bridge, before)) return false;
        link.Bridge = before with { Host = found.Host };
        SaveBridges();
        // The pinned certificate still has to match at the new address.
        Connect(link);
        Touch();
        return true;
    }

    /// <summary>
    /// Keeps what went wrong with a bridge. One that cannot be reached, or has to be paired again, has no
    /// places until it answers (spec/bridges.md, section 4).
    /// </summary>
    private void Report(BridgeLink link, HueException error)
    {
        link.Problem = error.Message;
        if (error is HueException.Unauthorized or HueException.CertificateChanged)
        {
            link.State = BridgeState.NeedsPairing;
        }
        else if (error is HueException.Unreachable)
        {
            link.State = BridgeState.Unreachable;
        }
        if (link.State != BridgeState.Reachable)
        {
            link.Places = [];
            link.Lights = [];
        }
        Touch();
    }

    // endregion

    // region Playing

    /// <summary>What plays where, in the order the shows were started.</summary>
    public IReadOnlyList<PlayingPlace> Playing => _playing.Sessions
        .Select(session => new PlayingPlace(
            session.Place, Places.NameAlone(session.Place), session.Config, session.StartedAtMs,
            session.Carried ? null : session.Engine, OnTheBridge: session.Carried))
        .ToList();

    /// <summary>What plays in a place, or null.</summary>
    public PlayingPlace? PlayingIn(string? placeKey) => Playing.FirstOrDefault(playing => playing.Place.Key == placeKey);

    /// <summary>The show that plays in the current place, or null.</summary>
    public string? ActiveShowId => PlayingIn(CurrentPlace?.Key)?.Config.Id;

    /// <summary>The engine of the show in the current place while the app itself plays it, or null.</summary>
    public ShowEngine? ActiveEngine => _playing.SessionIn(CurrentPlace?.Key) is { Carried: false } session ? session.Engine : null;

    /// <summary>Starts a show in the current place.</summary>
    public void StartShow(ShowConfig config) => StartShow(config, CurrentPlace?.Key);

    /// <summary>
    /// Starts a show in a place, in place of the show that plays there and of the shows of the places that
    /// share a light with it. The shows of every other place play on.
    /// </summary>
    public void StartShow(ShowConfig config, string? placeKey)
    {
        if (Starting) return;
        if (config.Listens && !_microphone.IsAllowed)
        {
            // Without the microphone the show would sit in the dark; its screen says how to allow it.
            MicrophoneBlocked = true;
            return;
        }
        var tuning = TuningFor(config.Id);
        var place = Places.Place(placeKey);

        if (Demo)
        {
            if (place is null) return;
            _ = RunStart(new PlayingPlaces.Start(place, config, tuning, Lights: null, Restore: false, SoundSource: _microphone.Reading), null);
            return;
        }

        if (_links.Count == 0) return;
        var link = place is null ? null : LinkOf(place.BridgeId);
        var targets = place is null ? [] : LightsOf(place);
        if (place is null || link?.Api is not { } client || targets.Count == 0)
        {
            ErrorMessage = L10n.ErrorNoPlayableLights;
            return;
        }

        Starting = true;
        var request = new PlayingPlaces.Start(
            place,
            config,
            tuning,
            targets,
            RestoreOnStop,
            Fetch: async () =>
            {
                var fresh = await client.FetchLights();
                if (ReferenceEquals(link.Api, client))
                {
                    link.Lights = fresh;
                    Touch();
                }
                return fresh;
            },
            SoundSource: _microphone.Reading);
        _ = RunStart(request, link);
    }

    private async Task RunStart(PlayingPlaces.Start request, BridgeLink? link)
    {
        try
        {
            if (await _playing.StartIn(request) is { } session)
            {
                ErrorMessage = null;
                if (link is not null) link.FailureStreak = 0;
                TellLater(session);
            }
        }
        catch (HueException error)
        {
            if (link is not null && _links.Contains(link)) Report(link, error);
        }
        finally
        {
            Starting = false;
            // The shows this one was to replace are gone even when this one could not start.
            Settle();
        }
    }

    /// <summary>Ends the show of the current place and puts its lights back the way they were, when the setting says so.</summary>
    public void StopShow() => StopShow(RestoreOnStop);

    /// <summary>Ends the show of the current place and, when asked, puts its lights back the way they were.</summary>
    public void StopShow(bool restore)
    {
        if (CurrentPlace is { } place) StopIn(place.Key, restore);
    }

    /// <summary>Ends the show of one place. The shows of the other places play on.</summary>
    public void StopIn(string placeKey) => StopIn(placeKey, RestoreOnStop);

    public void StopIn(string placeKey, bool restore)
    {
        _playing.Stop(placeKey, restore);
        HoldUntilSent(LinkOf(PlaceKey.BridgeOf(placeKey))?.Queue);
    }

    /// <summary>Ends every show, in every place of every bridge.</summary>
    public void StopAll()
    {
        _playing.StopAll(RestoreOnStop);
        foreach (var link in _links) HoldUntilSent(link.Queue);
    }

    /// <summary>Ends a show wherever it plays: it was deleted, or changed under the places that play it.</summary>
    private void StopEverywhere(string showId)
    {
        foreach (var playing in Playing.Where(playing => playing.Config.Id == showId).ToList()) StopIn(playing.Place.Key);
    }

    /// <summary>
    /// Keeps <see cref="Sending"/> true until what is queued for the bridges has gone out. Without it a show
    /// stopped by closing the window could leave the lights as they were at that moment.
    /// </summary>
    private void HoldUntilSent(CommandQueue? sender)
    {
        if (sender is not null) _draining.Add(sender);
        var turn = ++_drainTurn;
        var waited = 0L;
        Sending = true;

        void Poll()
        {
            if (turn != _drainTurn) return;
            _draining.RemoveWhere(queue => queue.IsIdle);
            if ((_draining.Count == 0 && _handingOver == 0) || waited >= MaxDrainMs)
            {
                _draining.Clear();
                Sending = false;
                foreach (var waiting in _waitingForSent.ToArray()) waiting.TrySetResult();
                _waitingForSent.Clear();
                return;
            }
            waited += DrainPollMs;
            _scheduler.After(DrainPollMs, Poll);
        }

        Poll();
    }

    /// <summary>Done once nothing is on its way to a bridge any more; at once when nothing is.</summary>
    public Task WhenSent()
    {
        if (!Sending) return Task.CompletedTask;
        var waiting = new TaskCompletionSource();
        _waitingForSent.Add(waiting);
        return waiting.Task;
    }

    private void OnPlayingChanged()
    {
        Settle();
        Touch();
    }

    /// <summary>
    /// Brings everything that hangs on whether the shows may run into line with how things are now: each
    /// engine runs or waits, and the microphone is open or closed. It is called whenever one of the things it
    /// looks at has changed.
    /// </summary>
    private void Settle()
    {
        // What the bridge carries is not the app's to run: it has no engine going and no sound.
        var sessions = _playing.Sessions.Where(session => !session.Carried).ToList();
        foreach (var playing in _sceneWrites.Keys.Where(session => !sessions.Contains(session) && !_carried.ContainsKey(session)).ToList())
        {
            _sceneWrites.Remove(playing);
        }
        foreach (var gone in _watches.Keys.Except(_playing.Sessions).ToList()) _watches.Remove(gone);
        foreach (var session in sessions)
        {
            var mayRun = !_asleep && PlaybackRules.ShowMayRun(onScreen: !_minimised, stopIsVisible: true, listens: session.Config.Listens);
            if (!mayRun)
            {
                session.Engine.Pause();
                if (_watches.TryGetValue(session, out var watch)) watch.Waiting = watch.Cleared = false;
            }
            else if (!LooksFirst(session))
            {
                session.Engine.Resume();
            }
        }
        _playing.ShareTheBudget();
        Touch();

        var listening = sessions.Where(session => session.Config.Listens).Select(session => session.Place.Key).ToList();
        if (listening.Count > 0 && !_minimised)
        {
            MicrophoneBlocked = false;
            if (!_microphone.Start())
            {
                foreach (var placeKey in listening) StopIn(placeKey);
                ErrorMessage = L10n.ShowMicrophoneUnavailable;
            }
        }
        else
        {
            _microphone.Stop();
        }
        SettleSound();
    }

    private void OnCommandFailed(BridgeLink link, HueCommand command, Exception error)
    {
        _playing.CommandFailed(command, link.Id);
        if (!_links.Contains(link)) return;
        if (error is HueException.Unauthorized or HueException.CertificateChanged)
        {
            LoseBridge(link);
            Report(link, (HueException)error);
            return;
        }
        link.FailureStreak += 1;
        if (link.FailureStreak < MaxFailures) return;
        // Eight in a row: every show on this bridge stops, and the shows on the other bridges play on.
        link.FailureStreak = 0;
        var stopped = LoseBridge(link);
        link.Problem = stopped > 0 ? L10n.ErrorBridgeLost : L10n.HueErrorUnreachable;
        link.State = BridgeState.Unreachable;
        link.Places = [];
        link.Lights = [];
        Touch();
    }

    /// <summary>A bridge is gone for now: its shows stop and nothing more is sent to it. Returns how many shows stopped.</summary>
    private int LoseBridge(BridgeLink link)
    {
        var stopped = _playing.StopPlayedOn(link.Id, restore: false);
        _playing.Records(link.Id).ForgetLeaving();
        return stopped;
    }

    // endregion
}
