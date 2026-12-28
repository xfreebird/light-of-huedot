namespace LightOfHuedot.Core;

/// <summary>Whether the app still needs a bridge (or demo mode), or is ready to play shows.</summary>
public enum Phase { Connect, Ready }

/// <summary>Screens stacked on top of the root screen of the current <see cref="Phase"/>.</summary>
public abstract record Screen
{
    private Screen()
    {
    }

    public sealed record Pairing : Screen;

    public sealed record Settings : Screen;

    public sealed record Show(string ShowId) : Screen;

    /// <summary>The editor for a show the user makes; <c>ShowId</c> is null while the show is new and not yet saved.</summary>
    public sealed record Editor(string? ShowId) : Screen;
}

public abstract record PairState
{
    private PairState()
    {
    }

    public sealed record Idle : PairState;

    /// <summary>Waiting for the bridge's button. <c>Note</c> carries a passing problem, such as the bridge not answering.</summary>
    public sealed record Waiting(int SecondsLeft, string? Note = null) : PairState;

    public sealed record TimedOut : PairState;

    public sealed record Failed(string Message) : PairState;
}

/// <summary>What became of a link or a pasted text that may hold a show.</summary>
public enum ImportOutcome
{
    /// <summary>It holds a show the user does not have: the app asks whether to add it.</summary>
    Offered,

    /// <summary>The user already has this show: it was opened instead.</summary>
    AlreadyThere,

    /// <summary>It holds no show the app can read.</summary>
    Invalid,
}

/// <summary>
/// The app's state and everything that changes it. Screens read the properties and call the methods; all of it
/// runs on the scheduler's thread (the window's thread), with network calls waiting further down.
///
/// It is the same model as the Android app's view model, without what only a phone has: there is no
/// notification, so a show simply runs for as long as the app does.
/// </summary>
public sealed class AppModel
{
    public const int DemoDots = 6;
    private const string AppKeyName = "bridge.appKey";
    private const string FirstGenerationModel = "BSB001";
    private const int PairSeconds = 30;
    private const int PairPollSeconds = 2;
    private const long ScanMs = 12_000;
    private const long RelocateMs = 5_000;
    private const int MaxFailures = 8;

    /// <summary>Longer than putting fifty lights back takes; after it the app stops waiting for the bridge.</summary>
    private const long MaxDrainMs = 10_000;
    private const long DrainPollMs = 50;

    private readonly IScheduler _scheduler;
    private readonly Storage _storage;
    private readonly ISecretStore _secrets;
    private readonly IBridgeFinder _finder;
    private readonly IMicrophone _microphone;
    private readonly Func<string, BridgeTrust, IHueTransport> _transportTo;

    private Phase _phase = Phase.Connect;
    private bool _demo;
    private PairedBridge? _bridge;
    private IReadOnlyList<HueLight> _lights = [];
    private IReadOnlyList<HueGroup> _groups = [];
    private string? _selectedGroupId;
    private bool _refreshing;
    private string? _errorMessage;
    private bool _needsPairing;
    private IReadOnlyList<DiscoveredBridge> _discovered = [];
    private bool _scanning;
    private DiscoveredBridge? _pairTarget;
    private PairState _pairState = new PairState.Idle();
    private string? _activeShowId;
    private ShowEngine? _activeEngine;
    private bool _starting;
    private bool _microphoneBlocked;
    private bool _restoreOnStop = true;
    private bool _keepAwake = true;
    private Appearance _appearance = Appearance.System;
    private readonly Dictionary<string, ShowTuning> _tunings = new(StringComparer.Ordinal);
    private IReadOnlyList<Screen> _stack = [];
    private IReadOnlyList<CustomShow> _customShows = [];
    private CustomShow? _editorDraft;
    private bool _editorIsNew;
    private CustomShow? _editorOriginal;
    private CustomShow? _pendingImport;
    private string? _notice;
    private bool _sending;

    private string? _appKey;
    private HueApi? _api;
    private CommandQueue? _queue;
    private HueShowOutput? _output;

    /// <summary>The target lights as they were before the first show started; put back when the show stops.</summary>
    private IReadOnlyList<HueLight>? _snapshot;
    private int _failureStreak;

    /// <summary>Changes whenever a show is stopped, so a start that was still waiting for the bridge gives up.</summary>
    private int _startToken;
    private CancellationTokenSource? _scan;
    private CancellationTokenSource? _pair;
    private bool _minimised;

    /// <summary>A count that tells the latest wait for the last commands from older ones.</summary>
    private int _drainTurn;
    private readonly List<TaskCompletionSource> _waitingForSent = [];
    private bool _notifying;

    /// <param name="scheduler">The clock and the one thread everything here runs on.</param>
    /// <param name="storage">What the app remembers that is not secret.</param>
    /// <param name="secrets">Where the bridge key is kept.</param>
    /// <param name="finder">How bridges are found.</param>
    /// <param name="microphone">What Live Sound hears through.</param>
    /// <param name="transportTo">A connection to the bridge at an address, trusting what the trust says; HTTPS when left out.</param>
    /// <param name="startInDemo">This run is a demo, whatever is stored; nothing about that is stored.</param>
    public AppModel(
        IScheduler scheduler,
        Storage storage,
        ISecretStore secrets,
        IBridgeFinder finder,
        IMicrophone microphone,
        Func<string, BridgeTrust, IHueTransport>? transportTo = null,
        bool startInDemo = false)
    {
        _scheduler = scheduler;
        _storage = storage;
        _secrets = secrets;
        _finder = finder;
        _microphone = microphone;
        _transportTo = transportTo ?? ((host, trust) => new HttpsTransport(host, trust));

        _restoreOnStop = storage.RestoreOnStop;
        _keepAwake = storage.KeepAwake;
        _appearance = storage.Appearance;
        _customShows = storage.LoadCustomShows();
        foreach (var id in ShowCatalog.All.Select(show => show.Id).Concat(_customShows.Select(show => show.Id)))
        {
            if (storage.LoadTuning(id) is { } tuning) _tunings[id] = tuning;
        }
        var saved = storage.LoadBridge();
        var key = saved is not null ? secrets.Get(AppKeyName) : null;
        if (saved is not null && key is not null)
        {
            _bridge = saved;
            _appKey = key;
            _selectedGroupId = storage.SelectedGroupId;
            OpenSession(saved, key);
        }
        if (startInDemo || storage.Demo)
        {
            _demo = true;
            _phase = Phase.Ready;
        }
        else if (_bridge is not null)
        {
            _phase = Phase.Ready;
            Refresh();
        }
        else
        {
            _phase = Phase.Connect;
            StartScan();
        }
    }

    /// <summary>
    /// Raised on the scheduler's thread after something here has changed; several changes made in one go are
    /// reported once. The dots of a running show are not reported here: watch <see cref="ShowEngine.FrameApplied"/>.
    /// </summary>
    public event Action? Changed;

    // region State

    public Phase Phase { get => _phase; private set => Set(ref _phase, value); }

    public bool Demo { get => _demo; private set => Set(ref _demo, value); }

    public PairedBridge? Bridge { get => _bridge; private set => Set(ref _bridge, value); }

    public IReadOnlyList<HueLight> Lights { get => _lights; private set => Set(ref _lights, value); }

    public IReadOnlyList<HueGroup> Groups { get => _groups; private set => Set(ref _groups, value); }

    public string? SelectedGroupId { get => _selectedGroupId; private set => Set(ref _selectedGroupId, value); }

    public bool Refreshing { get => _refreshing; private set => Set(ref _refreshing, value); }

    /// <summary>A problem with the bridge worth showing on the home screen, or null.</summary>
    public string? ErrorMessage { get => _errorMessage; private set => Set(ref _errorMessage, value); }

    /// <summary>The bridge has stopped accepting this app (or is no longer the paired one): only pairing again helps.</summary>
    public bool NeedsPairing { get => _needsPairing; private set => Set(ref _needsPairing, value); }

    public IReadOnlyList<DiscoveredBridge> Discovered { get => _discovered; private set => Set(ref _discovered, value); }

    public bool Scanning { get => _scanning; private set => Set(ref _scanning, value); }

    public DiscoveredBridge? PairTarget { get => _pairTarget; private set => Set(ref _pairTarget, value); }

    public PairState PairState { get => _pairState; private set => Set(ref _pairState, value); }

    public string? ActiveShowId { get => _activeShowId; private set => Set(ref _activeShowId, value); }

    public ShowEngine? ActiveEngine { get => _activeEngine; private set => Set(ref _activeEngine, value); }

    public bool Starting { get => _starting; private set => Set(ref _starting, value); }

    /// <summary>Live Sound was asked to play but may not use the microphone; its screen says so until that changes.</summary>
    public bool MicrophoneBlocked { get => _microphoneBlocked; private set => Set(ref _microphoneBlocked, value); }

    public bool RestoreOnStop { get => _restoreOnStop; private set => Set(ref _restoreOnStop, value); }

    public bool KeepAwake { get => _keepAwake; private set => Set(ref _keepAwake, value); }

    /// <summary>Light, dark, or as the device is.</summary>
    public Appearance Appearance { get => _appearance; private set => Set(ref _appearance, value); }

    public IReadOnlyList<Screen> Stack { get => _stack; private set => Set(ref _stack, value); }

    /// <summary>The shows the user made in the editor, oldest first.</summary>
    public IReadOnlyList<CustomShow> CustomShows { get => _customShows; private set => Set(ref _customShows, value); }

    /// <summary>The show open in the editor with the user's unsaved changes, or null when the editor is closed.</summary>
    public CustomShow? EditorDraft { get => _editorDraft; private set => Set(ref _editorDraft, value); }

    /// <summary>True while the editor holds a show that has never been saved.</summary>
    public bool EditorIsNew { get => _editorIsNew; private set => Set(ref _editorIsNew, value); }

    /// <summary>A show that arrived in a link and waits for the user to say whether to add it, or null.</summary>
    public CustomShow? PendingImport { get => _pendingImport; private set => Set(ref _pendingImport, value); }

    /// <summary>One plain message about something that just happened, such as a link that could not be read, or null.</summary>
    public string? Notice { get => _notice; private set => Set(ref _notice, value); }

    /// <summary>
    /// True while commands are still on their way to the bridge after a show has stopped: the ones that put the
    /// lights back. The app does not exit before they are out.
    /// </summary>
    public bool Sending { get => _sending; private set => Set(ref _sending, value); }

    // endregion

    // region Target

    public HueGroup? SelectedGroup => Groups.FirstOrDefault(group => group.Id == SelectedGroupId) ?? DefaultGroup(Groups);

    /// <summary>The lights a show would run on, in dot order.</summary>
    public IReadOnlyList<HueLight> TargetLights
    {
        get
        {
            if (SelectedGroup is not { } group) return [];
            var byId = new Dictionary<string, HueLight>(StringComparer.Ordinal);
            foreach (var light in Lights) byId[light.Id] = light;
            return group.LightIds.Where(byId.ContainsKey).Select(id => byId[id]).ToList();
        }
    }

    public int TargetCount => Demo ? DemoDots : TargetLights.Count;

    /// <summary>Whether "all dots at once" can be sent as a single room command.</summary>
    public bool GroupAvailable => Demo || SelectedGroup?.GroupedLightId is not null;

    public string TargetLabel
    {
        get
        {
            if (Demo) return L10n.CommonTwoParts(L10n.DemoRoom, L10n.CountDots(DemoDots));
            if (SelectedGroup is { } group) return L10n.CommonTwoParts(group.Name, LightCount(group.LightIds.Count));
            return Refreshing ? L10n.HomeLoadingLights : L10n.HomeNoLightsFound;
        }
    }

    public static string LightCount(int count) => L10n.CountLights(count);

    public void SelectGroup(string id)
    {
        if (id == SelectedGroupId) return;
        // The dots belong to the old room, so a running (or just starting) show ends there first.
        if (ActiveShowId is not null || Starting) StopShow();
        SelectedGroupId = id;
        _storage.SelectedGroupId = id;
    }

    // endregion

    // region Navigation

    public void Open(Screen screen)
    {
        if (Stack.Count == 0 || Stack[^1] != screen) Stack = [.. Stack, screen];
    }

    /// <summary>
    /// Opens the screen of the show <paramref name="showId"/> on top of whatever is open, for a link. Returns
    /// false when there is no such show or the app has no lights or demo mode to show it on.
    /// </summary>
    public bool OpenShow(string showId)
    {
        if (Phase != Phase.Ready || ShowFor(showId) is null) return false;
        Stack = [.. Stack.Where(screen => screen is not Screen.Show), new Screen.Show(showId)];
        return true;
    }

    /// <summary>Leaves the top screen. Returns false when there was nothing to leave.</summary>
    public bool Back()
    {
        if (Stack.Count == 0) return false;
        var left = Stack[^1];
        Stack = [.. Stack.Take(Stack.Count - 1)];
        if (left is Screen.Pairing) CancelPairing();
        if (left is Screen.Editor) ForgetDraft();
        return true;
    }

    // endregion

    // region Finding and pairing a bridge

    public void StartScan()
    {
        _scan?.Cancel();
        Discovered = [];
        Scanning = true;
        var scan = new CancellationTokenSource();
        _scan = scan;
        _ = _finder.Search(
            found => _scheduler.Post(() =>
            {
                // A newer scan may already have taken over; what an older one still finds is not listed.
                if (ReferenceEquals(_scan, scan) && !scan.IsCancellationRequested) AddDiscovered(found);
            }),
            scan.Token);
        _scheduler.After(ScanMs, () =>
        {
            if (ReferenceEquals(_scan, scan)) CancelScan();
        });
    }

    private void CancelScan()
    {
        _scan?.Cancel();
        _scan = null;
        Scanning = false;
    }

    private void AddDiscovered(DiscoveredBridge found)
    {
        if (Discovered.All(known => known.Id != found.Id)) Discovered = [.. Discovered, found];
    }

    /// <summary>
    /// Checks a typed address. Gives null and moves on to pairing when a bridge answers there, or a message
    /// saying what went wrong.
    /// </summary>
    public async Task<string?> ConnectManually(string address)
    {
        try
        {
            var found = await _finder.Probe(address);
            AddDiscovered(found);
            BeginPairing(found);
            return null;
        }
        catch (HueException error)
        {
            return error is HueException.Api ? error.Message : L10n.ConnectNoBridgeAtAddress;
        }
    }

    public void BeginPairing(DiscoveredBridge target)
    {
        _pair?.Cancel();
        PairTarget = target;
        Open(new Screen.Pairing());
        if (target.ModelId == FirstGenerationModel)
        {
            PairState = new PairState.Failed(L10n.ConnectOldBridge);
            return;
        }
        PairState = new PairState.Waiting(PairSeconds);
        var pairing = new CancellationTokenSource();
        _pair = pairing;
        _ = RunPairing(target, pairing.Token);
    }

    private async Task RunPairing(DiscoveredBridge target, CancellationToken cancel)
    {
        var trust = new BridgeTrust(expectedFingerprint: null);
        var transport = _transportTo(target.Host, trust);
        var client = new HueApi(transport);
        string? note = null;
        try
        {
            for (var second = 0; second < PairSeconds; second++)
            {
                PairState = new PairState.Waiting(PairSeconds - second, note);
                if (second % PairPollSeconds == 0)
                {
                    try
                    {
                        var key = await client.CreateAppKey(cancel);
                        if (cancel.IsCancellationRequested) return;
                        if (trust.SeenFingerprint is { } fingerprint) FinishPairing(target, key, fingerprint);
                        else PairState = new PairState.Failed(L10n.PairNoIdentity);
                        return;
                    }
                    catch (HueException.LinkButtonNotPressed)
                    {
                        note = null;
                    }
                    catch (HueException error)
                    {
                        note = error.Message;
                    }
                    if (cancel.IsCancellationRequested) return;
                }
                await _scheduler.Delay(1_000, cancel);
            }
            PairState = new PairState.TimedOut();
        }
        catch (OperationCanceledException)
        {
            // The user left the pairing screen.
        }
        finally
        {
            (transport as IDisposable)?.Dispose();
        }
    }

    private void CancelPairing()
    {
        _pair?.Cancel();
        _pair = null;
        PairState = new PairState.Idle();
        PairTarget = null;
    }

    private void FinishPairing(DiscoveredBridge target, string key, string fingerprint)
    {
        if (!_secrets.Put(AppKeyName, key))
        {
            PairState = new PairState.Failed(L10n.PairKeyNotStored);
            return;
        }
        var paired = new PairedBridge(target.Id, target.Host, target.Name ?? L10n.HueBridge, fingerprint);
        _storage.SaveBridge(paired);
        _storage.Demo = false;
        CancelScan();
        Bridge = paired;
        _appKey = key;
        Demo = false;
        ErrorMessage = null;
        NeedsPairing = false;
        Lights = [];
        Groups = [];
        SelectedGroupId = null;
        OpenSession(paired, key);
        ClearStack();
        PairState = new PairState.Idle();
        PairTarget = null;
        Phase = Phase.Ready;
        Refresh();
    }

    public void DisconnectBridge()
    {
        StopShow();
        CancelScan();
        _secrets.Remove(AppKeyName);
        _storage.ClearBridge();
        // The old queue is left to finish putting the lights back; it is just no longer ours.
        _queue = null;
        _api = null;
        _appKey = null;
        Bridge = null;
        Lights = [];
        Groups = [];
        SelectedGroupId = null;
        ErrorMessage = null;
        NeedsPairing = false;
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
        Demo = true;
        _storage.Demo = true;
        ClearStack();
        Phase = Phase.Ready;
    }

    public void LeaveDemo()
    {
        StopShow();
        Demo = false;
        _storage.Demo = false;
        ClearStack();
        if (Bridge is not null && _appKey is not null)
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

    // region Lights and rooms

    public void Refresh()
    {
        if (Demo || Refreshing) return;
        if (Bridge is not { } current) return;
        Refreshing = true;
        _ = RunRefresh(current);
    }

    private async Task RunRefresh(PairedBridge current)
    {
        try
        {
            try
            {
                await LoadLights();
            }
            catch (HueException.Unreachable)
            {
                // The router may have given the bridge a new address: look for it by its id.
                if (!await Relocate(current)) throw;
                await LoadLights();
            }
            ErrorMessage = null;
            NeedsPairing = false;
        }
        catch (HueException error)
        {
            Report(error);
        }
        finally
        {
            Refreshing = false;
        }
    }

    private async Task LoadLights()
    {
        if (_api is not { } client) return;
        var freshLights = await client.FetchLights();
        var freshGroups = await client.FetchGroups(freshLights);
        // Disconnected, or paired with another bridge, while this one was answering.
        if (!ReferenceEquals(_api, client)) return;
        Lights = freshLights;
        Groups = freshGroups;
        if (freshGroups.All(group => group.Id != SelectedGroupId))
        {
            var fallback = DefaultGroup(freshGroups)?.Id;
            SelectedGroupId = fallback;
            _storage.SelectedGroupId = fallback;
        }
    }

    private async Task<bool> Relocate(PairedBridge current)
    {
        if (_appKey is not { } key) return false;
        var found = await FindById(current.Id, RelocateMs);
        if (found is null || found.Host == current.Host) return false;
        if (!ReferenceEquals(Bridge, current)) return false;
        var moved = current with { Host = found.Host };
        _storage.SaveBridge(moved);
        Bridge = moved;
        // The pinned certificate still has to match at the new address.
        OpenSession(moved, key);
        return true;
    }

    private Task<DiscoveredBridge?> FindById(string id, long timeoutMs)
    {
        var done = new TaskCompletionSource<DiscoveredBridge?>();
        var search = new CancellationTokenSource();
        _ = _finder.Search(
            found => _scheduler.Post(() =>
            {
                if (found.Id == id && done.TrySetResult(found)) search.Cancel();
            }),
            search.Token);
        _scheduler.After(timeoutMs, () =>
        {
            if (done.TrySetResult(null)) search.Cancel();
        });
        return done.Task;
    }

    private void OpenSession(PairedBridge target, string key)
    {
        _queue?.Clear();
        var client = new HueApi(_transportTo(target.Host, new BridgeTrust(target.Fingerprint)), key);
        _api = client;
        _failureStreak = 0;
        _queue = new CommandQueue(
            _scheduler,
            command => client.Put(command),
            OnCommandFailed,
            _ => _failureStreak = 0);
    }

    // endregion

    // region The user's own shows

    /// <summary>Every show there is: the built-in ones, then the user's own.</summary>
    public IReadOnlyList<ShowConfig> AllShows => [.. ShowCatalog.All, .. CustomShows.Select(show => show.ToConfig())];

    public ShowConfig? ShowFor(string id) =>
        ShowCatalog.ById(id) ?? CustomShows.FirstOrDefault(show => show.Id == id)?.ToConfig();

    public CustomShow? CustomShowFor(string id) => CustomShows.FirstOrDefault(show => show.Id == id);

    /// <summary>A fresh show to start editing from. It is not kept until <see cref="SaveCustomShow"/> is called with it.</summary>
    public CustomShow NewCustomShow()
    {
        var taken = CustomShows.Select(show => show.Name).ToHashSet(StringComparer.Ordinal);
        var name = CustomShow.DefaultName;
        var number = 2;
        while (taken.Contains(name))
        {
            name = L10n.CustomNumberedName(CustomShow.DefaultName, number);
            number += 1;
        }
        return new CustomShow(CustomShow.NewId(), name, CustomShow.StarterSteps());
    }

    public void SaveCustomShow(CustomShow show)
    {
        var clean = show.Sanitized();
        // The steps may have changed under a running show, so it ends first.
        if (ActiveShowId == clean.Id) StopShow();
        var shows = CustomShows.ToList();
        var index = shows.FindIndex(known => known.Id == clean.Id);
        if (index >= 0) shows[index] = clean;
        else shows.Add(clean);
        CustomShows = shows;
        _storage.SaveCustomShows(shows);
    }

    public void DeleteCustomShow(string id)
    {
        if (ActiveShowId == id) StopShow();
        if (CustomShows.All(show => show.Id != id)) return;
        CustomShows = CustomShows.Where(show => show.Id != id).ToList();
        if (_tunings.Remove(id)) Touch();
        _storage.RemoveTuning(id);
        _storage.SaveCustomShows(CustomShows);
    }

    /// <summary>Opens the editor on the user's show <paramref name="showId"/>, or on a new show when it is null or unknown.</summary>
    public void OpenEditor(string? showId)
    {
        var existing = CustomShows.FirstOrDefault(show => show.Id == showId);
        var draft = existing ?? NewCustomShow();
        _editorOriginal = draft;
        EditorDraft = draft;
        EditorIsNew = existing is null;
        Open(new Screen.Editor(existing?.Id));
    }

    public void UpdateDraft(CustomShow show)
    {
        if (EditorDraft is not null) EditorDraft = show;
    }

    /// <summary>Whether the editor holds changes that have not been saved.</summary>
    public bool EditorHasChanges => EditorDraft != _editorOriginal;

    /// <summary>Keeps the editor's show and moves on to its own screen, where it can be played.</summary>
    public void SaveDraft()
    {
        if (EditorDraft is not { } draft) return;
        SaveCustomShow(draft);
        CloseEditor();
        Open(new Screen.Show(draft.Id));
    }

    /// <summary>Deletes the show open in the editor and returns to the home screen.</summary>
    public void DeleteDraft()
    {
        if (EditorDraft is not { } draft) return;
        CloseEditor();
        Stack = [.. Stack.Where(screen => screen != new Screen.Show(draft.Id))];
        DeleteCustomShow(draft.Id);
    }

    private void CloseEditor()
    {
        Stack = [.. Stack.Where(screen => screen is not Screen.Editor)];
        ForgetDraft();
    }

    /// <summary>Back to the root screen of the phase, dropping an open editor's unsaved show with it.</summary>
    private void ClearStack()
    {
        Stack = [];
        ForgetDraft();
    }

    private void ForgetDraft()
    {
        EditorDraft = null;
        _editorOriginal = null;
        EditorIsNew = false;
    }

    // endregion

    // region Sharing a show and taking one from a link

    /// <summary>What Share hands to Windows for the user's show <paramref name="showId"/>, or null when it is not one of theirs.</summary>
    public string? ShareTextFor(string showId) =>
        CustomShowFor(showId) is { } show ? ShowLinkCodec.ShareText(show) : null;

    /// <summary>What Share hands to Windows for the show in the editor as it is right now, saved or not.</summary>
    public string? ShareTextForDraft() => EditorDraft is { } draft ? ShowLinkCodec.ShareText(draft.Sanitized()) : null;

    /// <summary>
    /// Takes a link that arrived from outside the app: a link to a show's screen opens that screen, and a link
    /// that holds a show is offered to be added. Nothing ever plays because a link arrived.
    /// </summary>
    public void OpenLink(string? link)
    {
        if (ShowLink.ShowId(link) is { } showId)
        {
            OpenShow(showId);
            return;
        }
        OfferImport(link);
    }

    /// <summary>
    /// Reads a web link, an app link or a bare token, with other text around it, and offers the show it holds
    /// in <see cref="PendingImport"/>. A show the user already has is opened instead, and a text that holds no
    /// show changes nothing; both say so in <see cref="Notice"/>.
    /// </summary>
    public ImportOutcome OfferImport(string? text)
    {
        CustomShow candidate;
        try
        {
            candidate = ShowLinkCodec.Decode(text).ToCustomShow(CustomShow.NewId());
        }
        catch (ShowLinkRefused)
        {
            Notice = L10n.ImportInvalid;
            return ImportOutcome.Invalid;
        }
        if (OpenIfAlreadyThere(candidate)) return ImportOutcome.AlreadyThere;
        Notice = null;
        PendingImport = candidate;
        return ImportOutcome.Offered;
    }

    /// <summary>
    /// Adds the offered show as a new one of the user's own and opens its screen. It never replaces a show.
    /// Before a bridge or demo mode is chosen there is no screen to open it on, and nothing on the Connect
    /// screen would tell that the show was kept; then <see cref="Notice"/> says so.
    /// </summary>
    public void AcceptImport()
    {
        if (PendingImport is not { } show) return;
        PendingImport = null;
        if (OpenIfAlreadyThere(show)) return;
        SaveCustomShow(show);
        if (!OpenShow(show.Id)) Notice = L10n.ImportNote;
    }

    public void DeclineImport() => PendingImport = null;

    public void ClearNotice() => Notice = null;

    private bool OpenIfAlreadyThere(CustomShow candidate)
    {
        if (CustomShows.FirstOrDefault(show => show.HasSameContentAs(candidate)) is not { } existing) return false;
        PendingImport = null;
        Notice = L10n.ImportAlready;
        OpenShow(existing.Id);
        return true;
    }

    // endregion

    // region Shows

    public ShowTuning TuningFor(string showId) => _tunings.TryGetValue(showId, out var tuning) ? tuning : new ShowTuning();

    public void SetSpeed(string showId, double speed)
    {
        var tuning = TuningFor(showId) with { Speed = Math.Clamp(speed, ShowTuning.MinSpeed, ShowTuning.MaxSpeed) };
        _tunings[showId] = tuning;
        if (ActiveShowId == showId && ActiveEngine is { } engine) engine.Speed = tuning.Speed;
        Touch();
    }

    public void SetBrightness(string showId, double brightness)
    {
        var tuning = TuningFor(showId) with
        {
            Brightness = Math.Clamp(brightness, ShowTuning.MinBrightness, ShowTuning.MaxBrightness),
        };
        _tunings[showId] = tuning;
        if (ActiveShowId == showId && ActiveEngine is { } engine) engine.Brightness = tuning.Brightness;
        Touch();
    }

    /// <summary>Remembers the show's tuning for next time; called when a slider is let go.</summary>
    public void SaveTuning(string showId) => _storage.SaveTuning(showId, TuningFor(showId));

    public void StartShow(ShowConfig config)
    {
        if (Starting) return;
        if (config.Listens && !_microphone.IsAllowed)
        {
            // Without the microphone the show would sit in the dark; its screen says how to allow it.
            MicrophoneBlocked = true;
            return;
        }
        var tuning = TuningFor(config.Id);

        if (Demo)
        {
            ActiveEngine?.Stop();
            LaunchEngine(new ShowEngine(config, DemoDots, groupAvailable: true), config, tuning);
            return;
        }

        if (_api is not { } client) return;
        var group = SelectedGroup;
        var targets = TargetLights;
        if (group is null || targets.Count == 0)
        {
            ErrorMessage = L10n.ErrorNoPlayableLights;
            return;
        }

        Starting = true;
        var token = ++_startToken;
        _ = RunStart(config, tuning, client, group, targets, token);
    }

    private async Task RunStart(
        ShowConfig config, ShowTuning tuning, HueApi client, HueGroup group, IReadOnlyList<HueLight> targets, int token)
    {
        try
        {
            // Switching shows keeps the original snapshot, so stopping still returns to how things were.
            ActiveEngine?.Stop();
            ActiveEngine = null;
            ActiveShowId = null;
            _queue?.Clear();
            if (_snapshot is null)
            {
                var fresh = await client.FetchLights();
                // Stopped, moved to another room or disconnected while the bridge was answering.
                if (token != _startToken) return;
                var wanted = targets.Select(light => light.Id).ToHashSet(StringComparer.Ordinal);
                Lights = fresh;
                _snapshot = fresh.Where(light => wanted.Contains(light.Id)).ToList();
            }
            _failureStreak = 0;
            var lightsOut = new HueShowOutput(targets, group.GroupedLightId, command => _queue?.Submit(command));
            _output = lightsOut;
            var engine = new ShowEngine(
                config,
                targets.Count,
                groupAvailable: group.GroupedLightId is not null,
                output: frame => lightsOut.Apply(frame));
            ErrorMessage = null;
            LaunchEngine(engine, config, tuning);
        }
        catch (HueException error)
        {
            if (token == _startToken) Report(error);
        }
        finally
        {
            Starting = false;
            // The show this one was to replace is gone even when this one could not start.
            if (ActiveEngine is null) Settle();
        }
    }

    private void LaunchEngine(ShowEngine engine, ShowConfig config, ShowTuning tuning)
    {
        engine.Speed = tuning.Speed;
        engine.Brightness = tuning.Brightness;
        if (config.Listens) engine.SoundSource = _microphone.Reading;
        ActiveEngine = engine;
        ActiveShowId = config.Id;
        MicrophoneBlocked = false;
        Settle();
        // Settling ends the show again when it listens and the microphone could not be opened.
        if (!ReferenceEquals(ActiveEngine, engine)) return;
        engine.Start(_scheduler);
    }

    /// <summary>Ends the running show and puts the lights back the way they were, when the setting says so.</summary>
    public void StopShow() => StopShow(RestoreOnStop);

    /// <summary>Ends the running show and, when asked, puts the lights back the way they were.</summary>
    public void StopShow(bool restore)
    {
        _startToken += 1;
        ActiveEngine?.Stop();
        ActiveEngine = null;
        ActiveShowId = null;
        Settle();
        if (Demo) return;
        var sender = _queue;
        sender?.Clear();
        var before = _snapshot;
        _snapshot = null;
        _output = null;
        if (restore && before is not null && sender is not null)
        {
            foreach (var light in before) sender.Submit(HueShowOutput.RestoreCommand(light));
        }
        if (sender is not null) HoldUntilSent(sender);
    }

    /// <summary>
    /// Keeps <see cref="Sending"/> true until what is queued for the bridge has gone out. Without it a show
    /// stopped by closing the window could leave the lights as they were at that moment.
    /// </summary>
    private void HoldUntilSent(CommandQueue sender)
    {
        var turn = ++_drainTurn;
        var waited = 0L;
        Sending = true;

        void Poll()
        {
            if (turn != _drainTurn) return;
            if (sender.IsIdle || waited >= MaxDrainMs)
            {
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

    /// <summary>Done once nothing is on its way to the bridge any more; at once when nothing is.</summary>
    public Task WhenSent()
    {
        if (!Sending) return Task.CompletedTask;
        var waiting = new TaskCompletionSource();
        _waitingForSent.Add(waiting);
        return waiting.Task;
    }

    /// <summary>
    /// Brings everything that hangs on whether the show may run into line with how things are now: the engine
    /// runs or waits, and the microphone is open or closed. It is called whenever one of the things it looks at
    /// has changed.
    /// </summary>
    private void Settle()
    {
        if (ActiveEngine is not { } engine)
        {
            _microphone.Stop();
            return;
        }
        var config = engine.Config;
        var mayRun = PlaybackRules.ShowMayRun(onScreen: !_minimised, stopIsVisible: true, listens: config.Listens);
        if (mayRun) engine.Resume();
        else engine.Pause();
        Touch();

        if (config.Listens && !_minimised)
        {
            if (!_microphone.Start())
            {
                StopShow();
                ErrorMessage = L10n.ShowMicrophoneUnavailable;
            }
        }
        else
        {
            _microphone.Stop();
        }
    }

    private void OnCommandFailed(HueCommand command, Exception error)
    {
        _output?.Forget(command);
        if (error is HueException.Unauthorized or HueException.CertificateChanged)
        {
            if (ActiveShowId is not null) StopShow(restore: false);
            Report((HueException)error);
            return;
        }
        _failureStreak += 1;
        if (_failureStreak >= MaxFailures)
        {
            _failureStreak = 0;
            if (ActiveShowId is not null)
            {
                StopShow(restore: false);
                ErrorMessage = L10n.ErrorBridgeLost;
            }
            else
            {
                ErrorMessage = L10n.HueErrorUnreachable;
            }
        }
    }

    // endregion

    // region Settings and the window

    public void UpdateRestoreOnStop(bool enabled)
    {
        RestoreOnStop = enabled;
        _storage.RestoreOnStop = enabled;
    }

    public void UpdateKeepAwake(bool enabled)
    {
        KeepAwake = enabled;
        _storage.KeepAwake = enabled;
    }

    public void UpdateAppearance(Appearance value)
    {
        Appearance = value;
        _storage.Appearance = value;
    }

    /// <summary>
    /// The window was minimised. A show carries on; Live Sound waits, because it only listens while the app is
    /// on screen.
    /// </summary>
    public void OnMinimised()
    {
        _minimised = true;
        Settle();
    }

    public void OnRestored()
    {
        _minimised = false;
        // The user may have allowed the microphone in the Windows settings in the meantime.
        if (_microphone.IsAllowed) MicrophoneBlocked = false;
        Settle();
    }

    /// <summary>
    /// The window is closing: the show ends as Stop would end it. The app waits for <see cref="WhenSent"/>
    /// before it exits, so the commands that put the lights back still go out.
    /// </summary>
    public void Close()
    {
        StopShow();
        CancelScan();
        _pair?.Cancel();
    }

    // endregion

    private void Report(HueException error)
    {
        ErrorMessage = error.Message;
        if (error is HueException.Unauthorized or HueException.CertificateChanged) NeedsPairing = true;
    }

    private static HueGroup? DefaultGroup(IReadOnlyList<HueGroup> candidates) =>
        candidates.FirstOrDefault(group => group.Kind == GroupKind.Room) ?? candidates.FirstOrDefault();

    private void Set<T>(ref T field, T value)
    {
        if (EqualityComparer<T>.Default.Equals(field, value)) return;
        field = value;
        Touch();
    }

    /// <summary>Says, once for everything changed in one go, that something here is different now.</summary>
    private void Touch()
    {
        if (_notifying) return;
        _notifying = true;
        _scheduler.Post(() =>
        {
            _notifying = false;
            Changed?.Invoke();
        });
    }
}
