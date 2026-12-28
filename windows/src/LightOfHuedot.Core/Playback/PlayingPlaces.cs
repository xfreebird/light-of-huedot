namespace LightOfHuedot.Core;

/// <summary>A show playing in one place: a room or a zone of a bridge, or all the lights of one.</summary>
public sealed class PlaceSession
{
    internal PlaceSession(HueGroup place, ShowConfig config, ShowEngine engine, HueShowOutput? output, long startedAtMs, long order)
    {
        Place = place;
        Config = config;
        Engine = engine;
        Output = output;
        StartedAtMs = startedAtMs;
        Order = order;
    }

    public HueGroup Place { get; }

    public ShowConfig Config { get; }

    public ShowEngine Engine { get; }

    /// <summary>What turns the show's frames into commands for the place's lights; null in demo mode.</summary>
    internal HueShowOutput? Output { get; }

    /// <summary>When the show started here, on the wall clock, in milliseconds since 1970.</summary>
    public long StartedAtMs { get; }

    /// <summary>Counts the starts, so a show started later has the higher number.</summary>
    public long Order { get; }
}

/// <summary>
/// The shows that are playing, one for each place at most (spec/rooms.md), on however many bridges the places
/// are (spec/bridges.md). It decides which show has to stop when one starts, what happens to the lights of a
/// show that stops, and how the shows of a bridge share that bridge.
///
/// The rules it keeps:
/// - a light is driven by one show at most, so starting a show in a place first stops the show of every other
///   place that shares a light with it;
/// - the lights of a stopped place that the new place did not take are put back; the ones it took keep the
///   record of how they were before any show, and are put back when the new place stops;
/// - starting or stopping in one place drops only the waiting commands of that place;
/// - every show paces itself by all the lights that are being driven on its own bridge, not only its own;
/// - each bridge is by itself: places of different bridges share no light, no queue and no budget, and what
///   is kept about a light is kept for its bridge.
///
/// <c>submit</c> hands a command to the queue of the bridge it names and <c>drop</c> takes waiting commands
/// out of that queue by their keys. <c>onChange</c> is called whenever the list of playing places has changed,
/// and before a new show sends its first frame. Everything here runs on the scheduler's one thread.
/// </summary>
public sealed class PlayingPlaces(
    IScheduler scheduler,
    Action<string, HueCommand>? submit = null,
    Action<string, IReadOnlyList<string>>? drop = null,
    Func<long>? clock = null,
    Action? onChange = null)
{
    /// <summary>What it takes to start a show in a place.</summary>
    public sealed record Start(
        HueGroup Place,
        ShowConfig Config,
        ShowTuning Tuning,
        // The lights of the place in dot order. Null in demo mode, which plays on the screen only.
        IReadOnlyList<HueLight>? Lights,
        // Whether the lights of a show that has to make way are put back.
        bool Restore,
        // Asks the bridge how every light is now. Called only when a light of the place has no record yet.
        Func<Task<IReadOnlyList<HueLight>>>? Fetch = null,
        // What a show that listens hears.
        Func<SoundReading>? SoundSource = null);

    private sealed record Waiting(HueGroup Place, int Turn);

    private readonly List<PlaceSession> _playing = [];
    private readonly Dictionary<string, LightRecords> _records = new(StringComparer.Ordinal);
    private readonly Func<long> _clock = clock ?? (() => DateTimeOffset.UtcNow.ToUnixTimeMilliseconds());
    private long _starts;
    private int _turns;

    /// <summary>A place whose show is waiting for the bridge to say how its lights are.</summary>
    private Waiting? _waiting;

    /// <summary>How the lights of one bridge were before any show, for as long as a show has them.</summary>
    public LightRecords Records(string bridgeId = "")
    {
        if (!_records.TryGetValue(bridgeId, out var records)) _records[bridgeId] = records = new LightRecords();
        return records;
    }

    /// <summary>The playing places in the order their shows were started.</summary>
    public IReadOnlyList<PlaceSession> Sessions => _playing.ToList();

    /// <summary>The place whose show is waiting for its bridge's answer, or null.</summary>
    public HueGroup? WaitingPlace => _waiting?.Place;

    /// <summary>The show of a place, which is named by its key (<see cref="HueGroup.Key"/>).</summary>
    public PlaceSession? SessionIn(string? placeKey) => _playing.FirstOrDefault(session => session.Place.Key == placeKey);

    /// <summary>The places whose shows stop when one starts in <paramref name="place"/>: every other place that shares a light with it.</summary>
    public IReadOnlyList<PlaceSession> InTheWayOf(HueGroup place) =>
        _playing.Where(session => session.Place.Key != place.Key && session.Place.SharesLightsWith(place)).ToList();

    /// <summary>
    /// Starts a show in a place, in place of the show that plays there and of every show that shares a light
    /// with it. Returns the new session, or null when the place was stopped again while the bridge was being
    /// asked about its lights. An error from the bridge is passed on; by then the shows that made way have
    /// stopped and their lights have been put back.
    /// </summary>
    public async Task<PlaceSession?> StartIn(Start request)
    {
        var place = request.Place;
        // One start at a time: a place still waiting for the bridge gives way to this one.
        if (_waiting is { } earlier) GiveUp(earlier, request.Restore);
        var mine = new Waiting(place, ++_turns);
        _waiting = mine;
        if (MakeWay(place, request.Restore))
        {
            ShareTheBudget();
            onChange?.Invoke();
        }

        var lights = request.Lights;
        if (lights is not null)
        {
            var records = Records(place.BridgeId);
            var ids = lights.Select(light => light.Id).ToList();
            IReadOnlyList<HueLight> fresh = [];
            if (records.Missing(ids).Count > 0)
            {
                try
                {
                    if (request.Fetch is { } fetch) fresh = await fetch();
                }
                catch
                {
                    if (!ReferenceEquals(_waiting, mine)) return null;
                    GiveUp(mine, request.Restore);
                    throw;
                }
                // Stopped, or another show started, while the bridge was answering.
                if (!ReferenceEquals(_waiting, mine)) return null;
            }
            records.Take(ids, fresh);
        }
        _waiting = null;

        var output = lights is null
            ? null
            : new HueShowOutput(lights, place.GroupedLightId, command => submit?.Invoke(place.BridgeId, command));
        var engine = new ShowEngine(
            request.Config,
            lights?.Count ?? place.LightIds.Count,
            groupAvailable: place.GroupedLightId is not null,
            output: output is null ? null : frame => output.Apply(frame));
        engine.Speed = request.Tuning.Speed;
        engine.Brightness = request.Tuning.Brightness;
        if (request.Config.Listens) engine.SoundSource = request.SoundSource;
        var session = new PlaceSession(place, request.Config, engine, output, _clock(), ++_starts);
        _playing.Add(session);
        ShareTheBudget();
        onChange?.Invoke();
        // Whoever was told may have ended the show again, or paused it before its first frame.
        if (!_playing.Contains(session)) return null;
        engine.Start(scheduler);
        return session;
    }

    /// <summary>Stops the show of one place and, when <paramref name="restore"/>, puts its lights back. Returns false when none played.</summary>
    public bool Stop(string placeKey, bool restore)
    {
        var stopped = false;
        if (_waiting is { } pending && pending.Place.Key == placeKey)
        {
            GiveUp(pending, restore);
            stopped = true;
        }
        if (SessionIn(placeKey) is { } session)
        {
            End(session, restore);
            stopped = true;
        }
        if (stopped)
        {
            ShareTheBudget();
            onChange?.Invoke();
        }
        return stopped;
    }

    /// <summary>Stops every show. Returns how many places were playing or about to.</summary>
    public int StopAll(bool restore) => StopWhere(_ => true, restore);

    /// <summary>
    /// Stops the shows of one bridge's places, and only those: the bridge was disconnected, or it stopped
    /// answering. The shows on the other bridges play on. Returns how many places were playing or about to.
    /// </summary>
    public int StopBridge(string bridgeId, bool restore) => StopWhere(place => place.BridgeId == bridgeId, restore);

    /// <summary>Stops the shows of the places that <paramref name="which"/> picks. Returns how many there were.</summary>
    public int StopWhere(Func<HueGroup, bool> which, bool restore)
    {
        var stopped = 0;
        if (_waiting is { } pending && which(pending.Place))
        {
            GiveUp(pending, restore);
            stopped += 1;
        }
        foreach (var session in _playing.Where(session => which(session.Place)).ToList())
        {
            End(session, restore);
            stopped += 1;
        }
        if (stopped > 0)
        {
            ShareTheBudget();
            onChange?.Invoke();
        }
        return stopped;
    }

    /// <summary>
    /// Takes the show of a place off the list without a word to its lights: something else carries it on, or
    /// has taken them. Returns the session, or null when none played there. What was recorded about its lights
    /// stays with <see cref="Records"/> until the caller forgets or releases it.
    /// </summary>
    public PlaceSession? Leave(string placeKey)
    {
        if (SessionIn(placeKey) is not { } session) return null;
        session.Engine.Stop();
        _playing.Remove(session);
        drop?.Invoke(session.Place.BridgeId, session.Place.CommandKeys);
        ShareTheBudget();
        onChange?.Invoke();
        return session;
    }

    /// <summary>
    /// Tells every show how much its bridge has to do: all the lights of the places of that bridge that are
    /// sending, and how many of them send room commands. The bridges do not share a budget, so what plays on
    /// another bridge does not count. Call it after a show was paused or carried on.
    /// </summary>
    public void ShareTheBudget()
    {
        foreach (var onBridge in _playing.GroupBy(session => session.Place.BridgeId, StringComparer.Ordinal))
        {
            var sending = onBridge.Where(session => !session.Engine.IsPaused).ToList();
            var load = new ShowLoad(
                sending.Sum(session => session.Engine.Count),
                sending.Count(session => session.Engine.GroupAvailable && session.Engine.Count > 1));
            foreach (var session in onBridge) session.Engine.Load = load;
        }
    }

    /// <summary>A command reached the bridge <paramref name="bridgeId"/>.</summary>
    public void CommandSent(HueCommand command, string bridgeId = "") => Records(bridgeId).Settled(command);

    /// <summary>
    /// A command did not reach the bridge <paramref name="bridgeId"/>: the show that sent it sends those lights
    /// their whole state next time.
    /// </summary>
    public void CommandFailed(HueCommand command, string bridgeId = "")
    {
        Records(bridgeId).Settled(command);
        var owner = _playing.FirstOrDefault(session =>
        {
            var place = session.Place;
            if (place.BridgeId != bridgeId) return false;
            return command.IsGroup ? place.GroupedLightId == command.Id : place.LightIds.Contains(command.Id);
        });
        owner?.Output?.Forget(command);
    }

    /// <summary>
    /// Stops the shows that are in the way of one in <paramref name="place"/>: the one playing there, which is
    /// replaced without its lights being put back in between, and those of the places that share a light with
    /// it. Returns whether any show stopped.
    /// </summary>
    private bool MakeWay(HueGroup place, bool restore)
    {
        var taken = place.LightIds.ToHashSet(StringComparer.Ordinal);
        var stopped = false;
        foreach (var session in _playing.ToList())
        {
            if (session.Place.Key != place.Key && !session.Place.SharesLightsWith(place)) continue;
            session.Engine.Stop();
            _playing.Remove(session);
            drop?.Invoke(session.Place.BridgeId, session.Place.CommandKeys);
            // What the new place does not take goes back to how it was. What it takes keeps its record.
            PutBack(session.Place.BridgeId, session.Place.LightIds.Where(id => !taken.Contains(id)).ToList(), restore);
            stopped = true;
        }
        // Whatever still waits for these lights is out of date, a command that was putting one back included.
        drop?.Invoke(place.BridgeId, place.CommandKeys);
        return stopped;
    }

    private void End(PlaceSession session, bool restore)
    {
        session.Engine.Stop();
        _playing.Remove(session);
        drop?.Invoke(session.Place.BridgeId, session.Place.CommandKeys);
        PutBack(session.Place.BridgeId, session.Place.LightIds, restore);
    }

    /// <summary>A place that was about to play does not: its lights go back, those it took from other places included.</summary>
    private void GiveUp(Waiting pending, bool restore)
    {
        if (ReferenceEquals(_waiting, pending)) _waiting = null;
        PutBack(pending.Place.BridgeId, pending.Place.LightIds, restore);
    }

    private void PutBack(string bridgeId, IReadOnlyList<string> lightIds, bool restore)
    {
        var records = Records(bridgeId);
        if (restore)
        {
            foreach (var command in records.Release(lightIds)) submit?.Invoke(bridgeId, command);
        }
        else
        {
            records.Forget(lightIds);
        }
    }
}
