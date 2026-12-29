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

    /// <summary>The search for one more bridge to pair, opened from Settings.</summary>
    public sealed record AddBridge : Screen;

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
/// It is the same model as the Android app's view model, without what only a phone has. What it knows about
/// bridges, places and the shows playing in them is in the other parts of this class.
/// </summary>
public sealed partial class AppModel
{
    public const int DemoDots = 6;
    private const string FirstGenerationModel = "BSB001";
    private const int PairSeconds = 30;
    private const int PairPollSeconds = 2;
    private const long ScanMs = 12_000;
    private const long RelocateMs = 5_000;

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
    private string? _errorMessage;
    private IReadOnlyList<DiscoveredBridge> _discovered = [];
    private bool _scanning;
    private DiscoveredBridge? _pairTarget;
    private PairState _pairState = new PairState.Idle();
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
    /// <param name="demoBridges">How many bridges demo mode has: one, or two for checks and pictures.</param>
    /// <param name="wallClock">The time of day in milliseconds since 1970; the device's clock when left out.</param>
    /// <param name="sounds">Where the copies of the shows' sounds are kept; without it no show can have a sound.</param>
    /// <param name="soundPlayer">What plays a show's sound.</param>
    /// <param name="builtInSounds">The folder that holds the sounds the built-in shows come with; null when there is none.</param>
    /// <param name="soundFetcher">What fetches the sound of a community show from the website; null when nothing may be fetched.</param>
    public AppModel(
        IScheduler scheduler,
        Storage storage,
        ISecretStore secrets,
        IBridgeFinder finder,
        IMicrophone microphone,
        Func<string, BridgeTrust, IHueTransport>? transportTo = null,
        bool startInDemo = false,
        int demoBridges = 1,
        Func<long>? wallClock = null,
        SoundFiles? sounds = null,
        ISoundPlayer? soundPlayer = null,
        string? builtInSounds = null,
        ISoundFetcher? soundFetcher = null)
    {
        _scheduler = scheduler;
        _storage = storage;
        _secrets = secrets;
        _finder = finder;
        _microphone = microphone;
        _transportTo = transportTo ?? ((host, trust) => new HttpsTransport(host, trust));
        _wallClock = wallClock ?? (() => DateTimeOffset.UtcNow.ToUnixTimeMilliseconds());
        _demoBridges = Math.Clamp(demoBridges, 1, DemoPlaces.MaxBridges);
        _soundFiles = sounds;
        _builtInSounds = sounds is null ? new Dictionary<string, string>() : BuiltInSounds.In(builtInSounds);
        _soundFetcher = soundFetcher;
        _soundPlayer = soundPlayer ?? new NoSoundPlayer();
        _playing = new PlayingPlaces(
            scheduler,
            (bridgeId, command) => LinkOf(bridgeId)?.Queue?.Submit(command),
            (bridgeId, keys) => LinkOf(bridgeId)?.Queue?.Drop(keys),
            _wallClock,
            OnPlayingChanged,
            OnCarriedEnded);

        _restoreOnStop = storage.RestoreOnStop;
        _keepAwake = storage.KeepAwake;
        _appearance = storage.Appearance;
        _customShows = storage.LoadCustomShows();
        foreach (var id in ShowCatalog.All.Select(show => show.Id).Concat(_customShows.Select(show => show.Id)))
        {
            if (storage.LoadTuning(id) is { } tuning) _tunings[id] = tuning;
        }
        ReadSounds();
        ReadBridges();
        _demo = startInDemo || storage.Demo;
        ReadCarried();
        if (_demo)
        {
            _phase = Phase.Ready;
        }
        else if (_links.Count > 0)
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

    public IReadOnlyList<DiscoveredBridge> Discovered { get => _discovered; private set => Set(ref _discovered, value); }

    public bool Scanning { get => _scanning; private set => Set(ref _scanning, value); }

    public DiscoveredBridge? PairTarget { get => _pairTarget; private set => Set(ref _pairTarget, value); }

    public PairState PairState { get => _pairState; private set => Set(ref _pairState, value); }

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
        if (left is Screen.AddBridge) CancelScan();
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

    // endregion

    // region Finding a bridge again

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
        StopEverywhere(clean.Id);
        var shows = CustomShows.ToList();
        var index = shows.FindIndex(known => known.Id == clean.Id);
        if (index >= 0) shows[index] = clean;
        else shows.Add(clean);
        CustomShows = shows;
        _storage.SaveCustomShows(shows);
    }

    public void DeleteCustomShow(string id)
    {
        StopEverywhere(id);
        if (CustomShows.All(show => show.Id != id)) return;
        CustomShows = CustomShows.Where(show => show.Id != id).ToList();
        if (_tunings.Remove(id)) Touch();
        _storage.RemoveTuning(id);
        // A show's sound goes with the show.
        RemoveSound(id);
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
        // Reading the link asks nobody anything: the sound is only named here, and fetched when the person says so.
        PendingImportSound = _soundFiles is not null && _soundFetcher is not null ? ShowLinkCodec.SoundOf(text) : null;
        PendingImport = candidate;
        return ImportOutcome.Offered;
    }

    /// <summary>
    /// Adds the offered show as a new one of the user's own and opens its screen. It never replaces a show.
    /// Before a bridge or demo mode is chosen there is no screen to open it on, and nothing on the Connect
    /// screen would tell that the show was kept; then <see cref="Notice"/> says so.
    /// </summary>
    /// <param name="withSound">Whether the sound the link names is fetched for the show; without one in the link it changes nothing.</param>
    public void AcceptImport(bool withSound = false)
    {
        if (PendingImport is not { } show) return;
        var sound = withSound ? PendingImportSound : null;
        PendingImport = null;
        PendingImportSound = null;
        if (OpenIfAlreadyThere(show)) return;
        SaveCustomShow(show);
        if (!OpenShow(show.Id)) Notice = L10n.ImportNote;
        if (sound is not null) _ = FetchSound(show.Id, sound);
    }

    public void DeclineImport()
    {
        PendingImportSound = null;
        PendingImport = null;
    }

    public void ClearNotice() => Notice = null;

    private bool OpenIfAlreadyThere(CustomShow candidate)
    {
        if (CustomShows.FirstOrDefault(show => show.HasSameContentAs(candidate)) is not { } existing) return false;
        PendingImport = null;
        PendingImportSound = null;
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
        foreach (var session in _playing.Sessions.Where(session => session.Config.Id == showId)) session.Engine.Speed = tuning.Speed;
        Touch();
    }

    public void SetBrightness(string showId, double brightness)
    {
        var tuning = TuningFor(showId) with
        {
            Brightness = Math.Clamp(brightness, ShowTuning.MinBrightness, ShowTuning.MaxBrightness),
        };
        _tunings[showId] = tuning;
        foreach (var session in _playing.Sessions.Where(session => session.Config.Id == showId)) session.Engine.Brightness = tuning.Brightness;
        Touch();
    }

    /// <summary>Remembers the show's tuning for next time; called when a slider is let go.</summary>
    public void SaveTuning(string showId) => _storage.SaveTuning(showId, TuningFor(showId));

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
    /// The window is closing, which quits the app. With "Shows go on without the app" every playing place is
    /// handed over to its bridge, which carries the show on; a place the bridge does not take, and every place
    /// when the switch is off, ends as Stop would end it. The app waits for <see cref="WhenSent"/> before it
    /// exits, so that what has to reach the bridges still goes out.
    /// </summary>
    public void Close()
    {
        CancelScan();
        _pair?.Cancel();
        if (Demo)
        {
            // No bridge carries anything here: what plays now plays again when the app is back.
            _storage.SaveCarried(
                CarryOn
                    ? _playing.Sessions
                        .Where(session => !session.Config.Listens)
                        .Select(session => new CarriedPlace(session.Place, session.Config.Id, session.Mark, session.StartedAtMs, [], Handed: true))
                        .ToList()
                    : [],
                demo: true);
            _playing.StopAll(restore: false);
            return;
        }
        if (!CarryOn)
        {
            StopAll();
            return;
        }
        _ = Leave(quitting: true);
    }

    // endregion

    private void Set<T>(ref T field, T value)
    {
        if (EqualityComparer<T>.Default.Equals(field, value)) return;
        field = value;
        Touch();
    }

    /// <summary>Says, once for everything changed in one go, that something here is different now.</summary>
    private void Touch()
    {
        // What the places are called hangs on most of what can change here.
        _places = null;
        if (_notifying) return;
        _notifying = true;
        _scheduler.Post(() =>
        {
            _notifying = false;
            Changed?.Invoke();
        });
    }
}
