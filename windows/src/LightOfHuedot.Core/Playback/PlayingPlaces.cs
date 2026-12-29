namespace LightOfHuedot.Core;

/// <summary>A show playing in one place: a room or a zone of a bridge, or all the lights of one.</summary>
public sealed class PlaceSession
{
    internal PlaceSession(
        HueGroup place, ShowConfig config, ShowEngine engine, HueShowOutput? output, long startedAtMs, long order, string mark,
        IReadOnlyList<HueLight>? lights = null)
    {
        Place = place;
        Config = config;
        Engine = engine;
        Output = output;
        StartedAtMs = startedAtMs;
        Order = order;
        Mark = mark;
        Lights = lights ?? [];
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

    /// <summary>
    /// Eleven characters, chosen anew each time a show starts in a place. It goes into the scene the bridge
    /// is given, and tells the app later whether that scene still holds this show (spec/on-the-bridge.md).
    /// </summary>
    public string Mark { get; }

    /// <summary>The place's lights in dot order, as they were known when the show started; empty in demo mode.</summary>
    public IReadOnlyList<HueLight> Lights { get; }

    /// <summary>
    /// True while the bridge carries the show on by itself: the app sends nothing, and the engine stands
    /// still. The place counts as playing all the same.
    /// </summary>
    public bool Carried { get; internal set; }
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
/// and before a new show sends its first frame. <c>carriedEnded</c> is called when a show that the bridge
/// carries has been ended from here, with the lights no other show took and whether they were put back.
/// Everything here runs on the scheduler's one thread.
/// </summary>
public sealed class PlayingPlaces(
    IScheduler scheduler,
    Action<string, HueCommand>? submit = null,
    Action<string, IReadOnlyList<string>>? drop = null,
    Func<long>? clock = null,
    Action? onChange = null,
    Action<PlaceSession, IReadOnlyList<string>, bool>? carriedEnded = null)
{
    private const string MarkLetters = "abcdefghijklmnopqrstuvwxyz0123456789";
    private const int MarkLength = 11;

    /// <summary>How long after a show was started its lights are told once more, on the scheduler's clock.</summary>
    public const long RepeatAfterMs = 8_000;

    /// <summary>A mark for a show that starts in a place: eleven characters out of a…z and 0…9.</summary>
    public static string NewMark() =>
        string.Create(MarkLength, 0, (letters, _) =>
        {
            for (var at = 0; at < letters.Length; at++) letters[at] = MarkLetters[Random.Shared.Next(MarkLetters.Length)];
        });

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

        var session = NewSession(place, request.Config, request.Tuning, lights, request.SoundSource, _clock(), ++_starts);
        _playing.Add(session);
        ShareTheBudget();
        onChange?.Invoke();
        // Whoever was told may have ended the show again, or paused it before its first frame.
        if (!_playing.Contains(session)) return null;
        session.Engine.Start(scheduler);
        RepeatLater(session);
        return session;
    }

    /// <summary>
    /// The device whose show this one replaced may have sent a last colour after this one had begun
    /// (spec/on-the-bridge.md, section 9). So each light is told once more, unless the show is held, carried
    /// by the bridge or over by then.
    /// </summary>
    private void RepeatLater(PlaceSession session)
    {
        if (session.Output is not { } output) return;
        scheduler.After(RepeatAfterMs, () =>
        {
            if (_playing.Contains(session) && !session.Carried && !session.Engine.IsPaused) output.Repeat();
        });
    }

    private PlaceSession NewSession(
        HueGroup place, ShowConfig config, ShowTuning tuning, IReadOnlyList<HueLight>? lights, Func<SoundReading>? soundSource,
        long startedAtMs, long order)
    {
        var output = lights is null
            ? null
            : new HueShowOutput(lights, place.GroupedLightId, command => submit?.Invoke(place.BridgeId, command), () => scheduler.NowMs);
        var engine = new ShowEngine(
            config,
            lights?.Count ?? place.LightIds.Count,
            groupAvailable: place.GroupedLightId is not null,
            output: output is null ? null : frame => output.Apply(frame));
        engine.Speed = tuning.Speed;
        engine.Brightness = tuning.Brightness;
        if (config.Listens) engine.SoundSource = soundSource;
        return new PlaceSession(place, config, engine, output, startedAtMs, order, NewMark(), lights);
    }

    /// <summary>A session that stands for a show the bridge carries: it has an engine, which is never started.</summary>
    private static PlaceSession CarriedSession(HueGroup place, ShowConfig config, long startedAtMs, long order, string mark, IReadOnlyList<HueLight>? lights)
    {
        var engine = new ShowEngine(config, place.LightIds.Count, groupAvailable: place.GroupedLightId is not null);
        return new PlaceSession(place, config, engine, null, startedAtMs, order, mark, lights) { Carried = true };
    }

    /// <summary>
    /// The bridge carries the show of this place from now on: the app sends nothing more there, and what was
    /// waiting to be sent is dropped. The place stays in the list, and its lights keep their records.
    /// </summary>
    public bool Carry(PlaceSession session)
    {
        if (!_playing.Contains(session) || session.Carried) return false;
        session.Engine.Stop();
        session.Carried = true;
        drop?.Invoke(session.Place.BridgeId, session.Place.CommandKeys);
        ShareTheBudget();
        onChange?.Invoke();
        return true;
    }

    /// <summary>
    /// A place that is all the lights of a bridge is carried as its rooms: from now on it is its rooms, each a
    /// place of its own that plays that show, with the records of its own lights. A light that is in no room
    /// keeps its record until <see cref="LeaveOut"/>. Returns the rooms' sessions.
    /// </summary>
    public IReadOnlyList<PlaceSession> CarryAsRooms(PlaceSession whole, IReadOnlyList<HueGroup> rooms)
    {
        var index = _playing.IndexOf(whole);
        if (index < 0 || whole.Carried) return [];
        whole.Engine.Stop();
        _playing.RemoveAt(index);
        drop?.Invoke(whole.Place.BridgeId, whole.Place.CommandKeys);
        var parts = rooms
            .Select(room => CarriedSession(
                room, whole.Config, whole.StartedAtMs, whole.Order, whole.Mark,
                whole.Lights.Where(light => room.LightIds.Contains(light.Id)).ToList()))
            .ToList();
        _playing.InsertRange(index, parts);
        ShareTheBudget();
        onChange?.Invoke();
        return parts;
    }

    /// <summary>
    /// Lights that are in none of the rooms a place was carried as: nothing would carry them, so they are put
    /// back, or left as they are. One that another show has taken since is that show's.
    /// </summary>
    public void LeaveOut(string bridgeId, IReadOnlyList<string> lightIds, bool restore)
    {
        var taken = _playing.Select(session => session.Place).Append(_waiting?.Place)
            .Where(place => place?.BridgeId == bridgeId)
            .SelectMany(place => place!.LightIds)
            .ToHashSet(StringComparer.Ordinal);
        PutBack(bridgeId, lightIds.Where(id => !taken.Contains(id)).ToList(), restore);
    }

    /// <summary>
    /// Another device started a show on the lights of these places: the shows here end, what waits to be sent
    /// to their lights is dropped, and what was kept about the lights is forgotten. Nothing is put back.
    /// </summary>
    public void GiveWay(IReadOnlyList<PlaceSession> sessions)
    {
        var gone = false;
        foreach (var session in sessions)
        {
            if (!_playing.Remove(session)) continue;
            session.Engine.Stop();
            drop?.Invoke(session.Place.BridgeId, session.Place.CommandKeys);
            Records(session.Place.BridgeId).Forget(session.Place.LightIds);
            gone = true;
        }
        if (!gone) return;
        ShareTheBudget();
        onChange?.Invoke();
    }

    /// <summary>
    /// A place the bridge was given on an earlier run of the app. <paramref name="before"/> is what its lights
    /// were before the show, as it was kept then.
    /// </summary>
    public PlaceSession Adopt(HueGroup place, ShowConfig config, long startedAtMs, string mark, IReadOnlyList<HueLight> before)
    {
        Records(place.BridgeId).Take(place.LightIds, before);
        var session = CarriedSession(place, config, startedAtMs, ++_starts, mark, null);
        _playing.Add(session);
        ShareTheBudget();
        onChange?.Invoke();
        return session;
    }

    /// <summary>
    /// The app plays a carried show again as it is written, from its beginning. It keeps its place in the
    /// list and the time it started, so it is shown as having played all along. Returns the session that
    /// plays now, or null when the place is not carried any more.
    /// </summary>
    public PlaceSession? TakeBack(PlaceSession carried, ShowTuning tuning, IReadOnlyList<HueLight>? lights, Func<SoundReading>? soundSource = null)
    {
        var index = _playing.IndexOf(carried);
        if (index < 0 || !carried.Carried) return null;
        var session = NewSession(carried.Place, carried.Config, tuning, lights, soundSource, carried.StartedAtMs, carried.Order);
        _playing[index] = session;
        ShareTheBudget();
        onChange?.Invoke();
        if (!_playing.Contains(session)) return null;
        session.Engine.Start(scheduler);
        return session;
    }

    /// <summary>
    /// A carried show turned out to be over: someone has used the lights since. The place leaves the list and
    /// what was kept about its lights is forgotten; nothing is sent.
    /// </summary>
    public bool Forget(PlaceSession carried)
    {
        if (!carried.Carried || !_playing.Remove(carried)) return false;
        Records(carried.Place.BridgeId).Forget(carried.Place.LightIds);
        ShareTheBudget();
        onChange?.Invoke();
        return true;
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

    /// <summary>
    /// Stops the shows the app itself plays on one bridge, which has stopped answering. What the bridge
    /// carries there goes on: it needs nothing from the app.
    /// </summary>
    public int StopPlayedOn(string bridgeId, bool restore) => StopWhere(place => place.BridgeId == bridgeId, restore, carriedToo: false);

    /// <summary>Stops the shows of the places that <paramref name="which"/> picks. Returns how many there were.</summary>
    public int StopWhere(Func<HueGroup, bool> which, bool restore, bool carriedToo = true)
    {
        var stopped = 0;
        if (_waiting is { } pending && which(pending.Place))
        {
            GiveUp(pending, restore);
            stopped += 1;
        }
        foreach (var session in _playing.Where(session => which(session.Place) && (carriedToo || !session.Carried)).ToList())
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
    /// Tells every show how much its bridge has to do: all the lights of the places of that bridge that are
    /// sending, and how many of them send room commands. The bridges do not share a budget, so what plays on
    /// another bridge does not count. Call it after a show was paused or carried on.
    /// </summary>
    public void ShareTheBudget()
    {
        foreach (var onBridge in _playing.GroupBy(session => session.Place.BridgeId, StringComparer.Ordinal))
        {
            var sending = onBridge.Where(session => !session.Carried && !session.Engine.IsPaused).ToList();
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
            var left = session.Place.LightIds.Where(id => !taken.Contains(id)).ToList();
            PutBack(session.Place.BridgeId, left, restore);
            if (session.Carried) carriedEnded?.Invoke(session, left, restore);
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
        if (session.Carried) carriedEnded?.Invoke(session, session.Place.LightIds, restore);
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
