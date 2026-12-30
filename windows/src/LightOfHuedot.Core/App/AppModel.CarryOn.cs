namespace LightOfHuedot.Core;

/// <summary>
/// The part of the model that lets a show go on without the app (spec/on-the-bridge.md): the scene the app
/// keeps in each room, handing a place over to the bridge when the app is quit or the computer goes to sleep,
/// and taking it over again when the app starts or wakes.
/// </summary>
public sealed partial class AppModel
{
    /// <summary>The name of the one scene the app keeps in a room. It is the same in every language.</summary>
    public const string SceneName = "Light of Huedot";

    private const int RecallDurationMs = 2_000;
    private const string RecallLane = "recall";
    private const string StaticLane = "static";
    private const long TakeOverRetryMs = 10_000;

    private bool _carryOn = true;

    /// <summary>What the app remembers about each place the bridge carries, or is being asked to carry.</summary>
    private readonly Dictionary<PlaceSession, CarriedPlace> _carried = [];

    /// <summary>For each show the app plays: the writing of its scene, done or still on its way.</summary>
    private readonly Dictionary<PlaceSession, Task<bool>> _sceneWrites = [];

    /// <summary>
    /// Places that were being handed over when the computer went to sleep, and whose bridge was never heard to
    /// take them: the app plays on in them as soon as their bridge answers again.
    /// </summary>
    private readonly HashSet<PlaceSession> _playOn = [];

    /// <summary>Called off when the computer wakes: whoever was still handing over stops.</summary>
    private CancellationTokenSource _awake = new();

    private enum Handing
    {
        /// <summary>The bridge carries the show.</summary>
        Taken,

        /// <summary>It does not: it refused, or was not heard to take it.</summary>
        NotTaken,

        /// <summary>Another device had started a show there, so there was nothing to hand over.</summary>
        GaveWay,
    }

    /// <summary>How many places are being handed over right now; the app does not exit before they are.</summary>
    private int _handingOver;

    /// <summary>"Shows go on without the app": on by default.</summary>
    public bool CarryOn { get => _carryOn; private set => Set(ref _carryOn, value); }

    public void UpdateCarryOn(bool enabled)
    {
        CarryOn = enabled;
        _storage.CarryOn = enabled;
    }

    // region The scene the app keeps in a room

    /// <summary>The rooms or the zone whose scenes hold the show of a place: the place itself, or, for all the lights of a bridge, its rooms.</summary>
    private static IReadOnlyList<HueGroup> ScenePlaces(BridgeLink link, HueGroup place) =>
        place.Kind == GroupKind.Home ? link.Places.Where(room => room.Kind == GroupKind.Room).ToList() : [place];

    /// <summary>
    /// Reads the bridge's scenes once, to find the ones the app keeps: the scene of a room or zone whose
    /// <c>appdata</c> begins with <c>lohd.</c>. Where a room has several, the one whose id comes first is
    /// kept and the others are deleted.
    /// </summary>
    private Task<bool> ReadScenes(BridgeLink link)
    {
        if (link.Scenes is not null) return Task.FromResult(true);
        return link.ReadingScenes ??= Read();

        async Task<bool> Read()
        {
            try
            {
                if (link.Api is not { } client) return false;
                var scenes = await FetchScenes(link, client);
                if (!ReferenceEquals(link.Api, client)) return false;
                KeepScenes(link, scenes, tidy: true);
                return true;
            }
            catch (HueException)
            {
                return false;
            }
            finally
            {
                link.ReadingScenes = null;
            }
        }
    }

    private static void KeepScenes(BridgeLink link, IReadOnlyList<HueScene> scenes, bool tidy)
    {
        var kept = new Dictionary<string, string>(StringComparer.Ordinal);
        foreach (var scene in scenes.Where(IsOurs).OrderBy(scene => scene.Id, StringComparer.Ordinal))
        {
            if (kept.TryAdd(scene.GroupId, scene.Id) || !tidy) continue;
            // Two devices made one at the same moment.
            link.Queue?.Submit(new HueCommand(HueCommand.Scene, scene.Id, new JsonMap(), HueCommand.Delete));
        }
        // A scene the app made a moment ago may not be in what the bridge listed.
        foreach (var (group, id) in link.Scenes ?? []) kept.TryAdd(group, id);
        link.Scenes = kept;
    }

    private static bool IsOurs(HueScene scene) => scene.Appdata?.StartsWith(TakeOver.AppdataPrefix, StringComparison.Ordinal) == true;

    /// <summary>The writing of a show's scene: the one under way or done, or a new one when there is none or the last one failed.</summary>
    private Task<bool> SceneWrite(PlaceSession session, BridgeLink link)
    {
        if (!_sceneWrites.TryGetValue(session, out var writing) || writing is { IsCompletedSuccessfully: true, Result: false } || writing.IsFaulted)
        {
            _sceneWrites[session] = writing = WriteScenes(session, link);
        }
        return writing;
    }

    private async Task<bool> WriteScenes(PlaceSession session, BridgeLink link)
    {
        var written = await PutIntoScenes(session, link);
        LookAfter(session, link);
        return written;
    }

    /// <summary>
    /// Puts a show into the scene of its place, in one request for each room: one action for each light the
    /// show drives, the show's colours and pace, and the name and the show's mark. A room that has no scene of
    /// the app's yet gets one made with the same content.
    /// </summary>
    private async Task<bool> PutIntoScenes(PlaceSession session, BridgeLink link)
    {
        if (BridgeShow.Of(session.Config) is not { } listed) return false;
        var watch = WatchOf(session);
        var show = listed.Tuned(TuningFor(session.Config.Id));
        if (!await ReadBeforeWriting(link, session.Place) || link.Scenes is not { } scenes) return false;
        var written = true;
        foreach (var room in ScenePlaces(link, session.Place))
        {
            var body = SceneBody(show, session, room);
            // Before it is sent: a look may see it before the answer to this is here.
            _marks.Add(session.Mark);
            if (scenes.TryGetValue(room.Id, out var sceneId))
            {
                var before = link.Marks.GetValueOrDefault(room.Id);
                if (await Submit(link, new HueCommand(HueCommand.Scene, sceneId, body)))
                {
                    WroteOver(link, room.Id, before, session.Mark);
                    watch.Written[sceneId] = session.Mark;
                    continue;
                }
                written = false;
                // The scene may be gone, deleted in another app: the bridge is asked again before the next try.
                if (ReferenceEquals(link.Scenes, scenes)) link.Scenes = null;
            }
            else
            {
                body["group"] = new JsonMap { ["rid"] = room.Id, ["rtype"] = room.Kind == GroupKind.Zone ? "zone" : "room" };
                body["auto_dynamic"] = false;
                var made = await Submit(link, new HueCommand(HueCommand.Scene, "", body, HueCommand.Post, Lane: room.Id));
                if (made && link.Scenes?.GetValueOrDefault(room.Id) is { } madeId) watch.Written[madeId] = session.Mark;
                written &= made;
            }
        }
        return written;
    }

    private static JsonMap SceneBody(BridgeShow show, PlaceSession session, HueGroup room)
    {
        static JsonMap Xy(BridgeColour colour)
        {
            var xy = DotColor.ToXy(colour.Rgb);
            return new JsonMap { ["xy"] = new JsonMap { ["x"] = Math.Round(xy.X, 4), ["y"] = Math.Round(xy.Y, 4) } };
        }

        var mean = HueShowOutput.Percent(show.MeanBrightness);
        var known = session.Lights.ToDictionary(light => light.Id, StringComparer.Ordinal);
        var actions = new List<object?>();
        for (var number = 0; number < session.Place.LightIds.Count; number++)
        {
            var id = session.Place.LightIds[number];
            if (!room.LightIds.Contains(id)) continue;
            var action = new JsonMap { ["on"] = new JsonMap { ["on"] = true } };
            var light = known.GetValueOrDefault(id);
            if (light?.SupportsDimming != false) action["dimming"] = new JsonMap { ["brightness"] = mean };
            // A light without colour gets the brightness alone.
            if (light?.SupportsColor != false) action["color"] = Xy(show.Colours[number % show.Colours.Count]);
            actions.Add(new JsonMap
            {
                ["target"] = new JsonMap { ["rid"] = id, ["rtype"] = HueCommand.Light },
                ["action"] = action,
            });
        }
        return new JsonMap
        {
            ["actions"] = actions,
            ["palette"] = new JsonMap
            {
                ["color"] = show.Colours
                    .Select(colour => (object?)new JsonMap
                    {
                        ["color"] = Xy(colour),
                        ["dimming"] = new JsonMap { ["brightness"] = HueShowOutput.Percent(colour.Brightness) },
                    })
                    .ToList(),
                ["dimming"] = new List<object?> { new JsonMap { ["brightness"] = mean } },
                ["color_temperature"] = new List<object?>(),
                ["effects"] = new List<object?>(),
            },
            ["speed"] = show.SceneSpeed,
            ["metadata"] = Metadata(session),
        };
    }

    private static JsonMap Metadata(PlaceSession session) =>
        new() { ["name"] = SceneName, ["appdata"] = TakeOver.AppdataPrefix + session.Mark };

    /// <summary>
    /// Hands a command to the bridge's queue, where a request about a scene waits its turn among the group
    /// commands, and says afterwards whether the bridge took it.
    /// </summary>
    private static Task<bool> Submit(BridgeLink link, HueCommand command)
    {
        if (link.Queue is not { } queue) return Task.FromResult(false);
        var done = new TaskCompletionSource<bool>();
        if (!link.Awaited.TryGetValue(command.Key, out var waiting)) link.Awaited[command.Key] = waiting = [];
        waiting.Add(done);
        queue.Submit(command);
        return done.Task;
    }

    private static void Answer(BridgeLink link, string commandKey, bool taken)
    {
        if (!link.Awaited.Remove(commandKey, out var waiting)) return;
        foreach (var done in waiting) done.TrySetResult(taken);
    }

    /// <summary>Nothing that waits for this bridge will be answered: its connection was opened anew, or let go.</summary>
    private static void AnswerNone(BridgeLink link)
    {
        var waiting = link.Awaited.Values.SelectMany(each => each).ToList();
        link.Awaited.Clear();
        foreach (var done in waiting) done.TrySetResult(false);
    }

    private async Task SendTo(BridgeLink link, HueApi client, HueCommand command)
    {
        var made = await client.Send(command);
        // A scene was made: from now on it is the app's scene of that room.
        if (made is not null && command.Resource == HueCommand.Scene && command.Lane is { } room)
        {
            (link.Scenes ??= new Dictionary<string, string>(StringComparer.Ordinal))[room] = made;
        }
    }

    /// <summary>Disconnecting a bridge deletes the app's scenes on it. Nothing else deletes them.</summary>
    private async Task DeleteScenes(BridgeLink link)
    {
        if (link.Queue is not { } queue) return;
        _handingOver += 1;
        try
        {
            if (!await ReadScenes(link) || link.Scenes is not { } scenes) return;
            foreach (var sceneId in scenes.Values.Distinct().ToList())
            {
                queue.Submit(new HueCommand(HueCommand.Scene, sceneId, new JsonMap(), HueCommand.Delete));
            }
            scenes.Clear();
        }
        finally
        {
            _handingOver -= 1;
            HoldUntilSent(queue);
        }
    }

    // endregion

    // region Handing over

    /// <summary>
    /// Whether the bridge can carry this show: the switch is on, there is a bridge, and the show is not one
    /// that follows sound. A show that is paused is not handed over; it stays paused.
    /// </summary>
    private bool CanBeCarried(PlaceSession session) =>
        CarryOn && !Demo && !session.Carried && session.Lights.Count > 0 && BridgeShow.Of(session.Config) is not null;

    /// <summary>
    /// The computer is going to sleep: every playing place is handed over to its bridge, and
    /// <see cref="WhenSent"/> is done once the bridges have answered. What could not be handed over in the time
    /// the system leaves simply carries on when the computer wakes. What is not handed over at all is held
    /// until then.
    /// </summary>
    public void OnSuspend()
    {
        if (Demo) return;
        if (CarryOn) _ = Leave(quitting: false);
        _asleep = true;
        Settle();
    }

    /// <summary>
    /// The computer woke: the app takes the places over again that the bridge still has. A bridge is asked as
    /// soon as it can be reached, which after a sleep is often a few seconds later than the waking. Another
    /// device may have started a show meanwhile, so nothing carries on before its bridge was looked at.
    /// </summary>
    public void OnResume()
    {
        _asleep = false;
        if (Demo) return;
        foreach (var (session, record) in _carried.ToList())
        {
            if (record.Handed || LinkOf(session.Place.BridgeId) is not { } link) continue;
            // The bridge was never heard to take this one: the time before sleeping ran out. Whatever reached
            // it, the app simply plays on there, as it did before all this. What was still waiting is not sent.
            _playOn.Add(session);
            foreach (var key in SceneKeys(link, session.Place))
            {
                link.Queue?.Drop([key]);
                Answer(link, key, taken: false);
            }
        }
        // A place whose scene was still being read before handing it over is not handed over any more.
        _awake.Cancel();
        _awake = new CancellationTokenSource();
        foreach (var link in _links.ToList()) _ = TakeOverOn(link);
        Settle();
    }

    private static IReadOnlyList<string> SceneKeys(BridgeLink link, HueGroup place)
    {
        var keys = new List<string> { $"{HueCommand.Scene}/#{place.Id}" };
        if (link.Scenes?.GetValueOrDefault(place.Id) is { } sceneId)
        {
            keys.Add($"{HueCommand.Scene}/{sceneId}");
            keys.Add($"{HueCommand.Scene}/{sceneId}#{RecallLane}");
        }
        return keys;
    }

    /// <summary>
    /// Hands every playing place over, each on its own bridge. When the app is being quit, a place the bridge
    /// did not take stops as Stop would stop it, which is what closing the window did before.
    /// </summary>
    private async Task Leave(bool quitting)
    {
        _handingOver += 1;
        HoldUntilSent(null);
        try
        {
            var handing = new List<Task<Handing>>();
            var parts = new List<IReadOnlyList<PlaceSession>>();
            var bridges = new List<string>();
            // One request for a bridge tells how all the scenes are that were written before this began.
            var read = new Dictionary<string, Task<IReadOnlyList<HueScene>?>>(StringComparer.Ordinal);
            foreach (var session in _playing.Sessions.Where(session => !session.Carried).ToList())
            {
                if (!CanBeCarried(session) || session.Engine.IsPaused || LinkOf(session.Place.BridgeId) is not { Queue: not null } link)
                {
                    if (quitting) StopIn(session.Place.Key);
                    continue;
                }
                // If the show has not been put into its scene yet, that is done first.
                var written = SceneWrite(session, link);
                var before = written.IsCompleted;
                var watch = WatchOf(session);
                var carried = Carry(session, watch, link);
                parts.Add(carried);
                bridges.Add(link.Id);
                handing.Add(HandOver(session.Place, watch, written, carried, link, () =>
                {
                    if (before && read.TryGetValue(link.Id, out var under)) return under;
                    var reading = ReadBeforeHandingOver(link);
                    if (before) read[link.Id] = reading;
                    return reading;
                }));
            }
            var taken = await Task.WhenAll(handing);
            // Settings says so when a bridge could not take a show, until it takes every show it is given. A
            // place the app plays on in (the computer woke before the bridge had answered) says nothing about
            // its bridge.
            foreach (var bridgeId in bridges.Distinct())
            {
                var judged = Enumerable.Range(0, taken.Length)
                    .Where(at => bridges[at] == bridgeId && taken[at] != Handing.GaveWay &&
                        (taken[at] == Handing.Taken || quitting || parts[at].Any(part => _carried.ContainsKey(part) && !_playOn.Contains(part))))
                    .ToList();
                if (judged.Count > 0) _storage.SetCarryRefused(bridgeId, judged.Any(at => taken[at] != Handing.Taken));
            }
            Touch();
            if (!quitting) return;
            for (var at = 0; at < taken.Length; at++)
            {
                if (taken[at] != Handing.NotTaken) continue;
                foreach (var part in parts[at]) StopIn(part.Place.Key);
            }
        }
        finally
        {
            _handingOver -= 1;
            foreach (var link in _links) HoldUntilSent(link.Queue);
            HoldUntilSent(null);
        }
    }

    /// <summary>
    /// The app stops playing in a place, which it remembers at once: the place, the show, the mark, when it
    /// started, and what the lights were before. All the lights of a bridge become its rooms.
    /// </summary>
    private IReadOnlyList<PlaceSession> Carry(PlaceSession session, Watch watch, BridgeLink link)
    {
        var records = _playing.Records(link.Id);
        IReadOnlyList<PlaceSession> parts;
        if (session.Place.Kind == GroupKind.Home)
        {
            parts = _playing.CarryAsRooms(session, ScenePlaces(link, session.Place));
        }
        else
        {
            _playing.Carry(session);
            parts = [session];
        }
        foreach (var part in parts)
        {
            _carried[part] = new CarriedPlace(
                part.Place, part.Config.Id, part.Mark, part.StartedAtMs, records.HeldOf(part.Place.LightIds),
                link.Scenes?.GetValueOrDefault(part.Place.Id), Replaced: OldMarks(link, part.Place));
            _watches[part] = watch;
        }
        SaveCarried();
        return parts;
    }

    /// <summary>
    /// Handing a place over is one request: its scene is recalled as a moving palette, and nothing else in
    /// that request. If the show has not been put into the scene yet, that is done first. Then the scenes are
    /// read once more: recalling one that another device has written would start the wrong show.
    /// </summary>
    private async Task<Handing> HandOver(
        HueGroup place, Watch watch, Task<bool> written, IReadOnlyList<PlaceSession> parts, BridgeLink link,
        Func<Task<IReadOnlyList<HueScene>?>> read)
    {
        // Lights that are in no room, which nothing would carry.
        var alone = place.LightIds.Except(parts.SelectMany(part => part.Place.LightIds)).ToList();
        var taken = await written && parts.Count > 0;
        if (taken && await read() is { } scenes && MustGiveWay(place, watch, link, scenes))
        {
            _playing.LeaveOut(place.BridgeId, alone, restore: false);
            // Those that were stopped while the bridge was answering are over already.
            GiveWay(parts.Where(_carried.ContainsKey).ToList(), [place]);
            return Handing.GaveWay;
        }
        _playing.LeaveOut(place.BridgeId, alone, RestoreOnStop);
        foreach (var part in parts)
        {
            if (!taken) break;
            // Stopped while the bridge was answering.
            if (!_carried.ContainsKey(part)) continue;
            // The computer woke meanwhile, and the app plays on there.
            if (_playOn.Contains(part))
            {
                taken = false;
                break;
            }
            if (link.Scenes?.GetValueOrDefault(part.Place.Id) is not { } sceneId)
            {
                taken = false;
                break;
            }
            var recall = new JsonMap { ["recall"] = new JsonMap { ["action"] = HueScene.DynamicPalette, ["duration"] = RecallDurationMs } };
            taken = await Submit(link, new HueCommand(HueCommand.Scene, sceneId, recall, Lane: RecallLane));
            // Stopped, or taken back because the computer woke, while the bridge was answering.
            if (taken && _carried.TryGetValue(part, out var record))
            {
                _carried[part] = record with { SceneId = sceneId, Handed = true, Replaced = OldMarks(link, part.Place) };
            }
        }
        SaveCarried();
        Touch();
        return taken ? Handing.Taken : Handing.NotTaken;
    }

    /// <summary>The bridge's scenes as they are now, or null when it does not say, or the computer woke first.</summary>
    private async Task<IReadOnlyList<HueScene>?> ReadBeforeHandingOver(BridgeLink link)
    {
        if (link.Api is not { } client) return null;
        try
        {
            return await FetchScenes(link, client, _awake.Token);
        }
        catch (Exception error) when (error is HueException or OperationCanceledException)
        {
            return null;
        }
    }

    private static IReadOnlyList<string> OldMarks(BridgeLink link, HueGroup place) =>
        link.Replaced.GetValueOrDefault(place.Id)?.Old.Order(StringComparer.Ordinal).ToList() ?? [];

    private void SaveCarried() => _storage.SaveCarried(_carried.Values.ToList());

    // endregion

    // region Taking over

    /// <summary>What was handed over on an earlier day is in the list of playing places from the first moment on.</summary>
    private void ReadCarried()
    {
        _carryOn = _storage.CarryOn;
        if (_demo)
        {
            // There is no bridge to carry anything: what was playing when the app was left plays again.
            foreach (var record in _storage.LoadCarried(demo: true))
            {
                if (Places.Place(record.Place.Key) is not { } place || ShowFor(record.ShowId) is not { Listens: false } config) continue;
                var waiting = _playing.Adopt(place, config, record.StartedAtMs, record.Mark, []);
                _playing.TakeBack(waiting, TuningFor(config.Id), lights: null);
            }
            _storage.SaveCarried([], demo: true);
            return;
        }
        foreach (var record in _storage.LoadCarried())
        {
            if (LinkOf(record.Place.BridgeId) is not { } link || ShowFor(record.ShowId) is not { } config) continue;
            // The bridge may still show a mark that an earlier run of the app wrote over.
            if (record.Replaced is { Count: > 0 } old)
            {
                link.Replaced.TryAdd(record.Place.Id, new GivingWay.Replaced(old.ToHashSet(StringComparer.Ordinal), record.Mark));
            }
            _carried[_playing.Adopt(record.Place, config, record.StartedAtMs, record.Mark, record.Before)] = record;
        }
        SaveCarried();
    }

    /// <summary>
    /// Asks a bridge about the places it was given: its scenes and its lights, two requests whatever the
    /// number of places, and decides for each place whether its show still plays. A bridge that cannot be
    /// reached is asked again later; until then its places are shown as playing on the bridge.
    /// </summary>
    private async Task TakeOverOn(BridgeLink link)
    {
        if (link.TakingOver || link.Api is not { } client || !_carried.Keys.Any(Waiting)) return;
        link.TakingOver = true;
        try
        {
            IReadOnlyList<HueScene> scenes = [];
            var listed = true;
            try
            {
                scenes = await FetchScenes(link, client);
            }
            catch (HueException.Api)
            {
                // It answers, and will not list its scenes. Then no scene is seen, and what the lights do decides.
                listed = false;
            }
            var lights = await client.FetchLights();
            if (!ReferenceEquals(link.Api, client) || !_links.Contains(link)) return;
            link.Lights = lights;
            if (listed) KeepScenes(link, scenes, tidy: false);
            var byId = lights.ToDictionary(light => light.Id, StringComparer.Ordinal);
            var makingWay = new List<PlaceSession>();
            foreach (var session in _carried.Keys.Where(Waiting).ToList())
            {
                if (_playOn.Remove(session))
                {
                    // The app would play on here, unless another device started a show in the meantime.
                    if (listed && _watches.TryGetValue(session, out var watch) && MustGiveWay(session.Place, watch, link, scenes)) makingWay.Add(session);
                    else TakeBack(session, link);
                    continue;
                }
                var record = _carried[session];
                var place = session.Place;
                var mine = scenes.Where(scene => scene.GroupId == place.Id && IsOurs(scene))
                    .OrderBy(scene => scene.Id, StringComparer.Ordinal)
                    .FirstOrDefault();
                var other = scenes.Any(scene =>
                    scene.Id != mine?.Id && scene.Active == HueScene.DynamicPalette && scene.LightIds.Any(place.LightIds.Contains));
                // A light the bridge no longer has is no light of the place.
                var seen = place.LightIds.Where(byId.ContainsKey).Select(id => byId[id]).ToList();
                var (result, still) = TakeOver.Decide(
                    record.Mark,
                    mine is null ? null : new TakeOver.SceneSeen(mine.Appdata, mine.Active),
                    other,
                    seen.Select(light => new TakeOver.LightSeen(light.IsOn, light.Drifts, light.CanDrift)).ToList());
                if (result == TakeOver.Result.Playing && seen.Count > 0)
                {
                    TakeBack(session, link);
                }
                else
                {
                    FoundOver(session, link, still.Select(at => seen[at].Id).ToList());
                }
            }
            GiveWay(makingWay);
            Touch();
        }
        catch (HueException)
        {
            _scheduler.After(TakeOverRetryMs, () =>
            {
                if (_links.Contains(link)) _ = TakeOverOn(link);
            });
        }
        finally
        {
            link.TakingOver = false;
        }

        bool Waiting(PlaceSession session) => session.Place.BridgeId == link.Id && session.Carried;
    }

    /// <summary>The app plays the show again as it is written, from its beginning; it is shown as having played all along.</summary>
    private void TakeBack(PlaceSession carried, BridgeLink link)
    {
        _carried.Remove(carried);
        SaveCarried();
        var lights = LightsOf(carried.Place);
        if (lights.Count == 0)
        {
            _playing.Stop(carried.Place.Key, restore: false);
            return;
        }
        if (_playing.TakeBack(carried, TuningFor(carried.Config.Id), lights, _microphone.Reading) is { } playing)
        {
            link.FailureStreak = 0;
            TellLater(playing);
        }
        Settle();
    }

    /// <summary>
    /// Someone has used the lights since: the record is forgotten and the scene stays. A light that still
    /// drifts is given the colour and the brightness it had before the show, without being switched on or
    /// off; a light that was switched off keeps drifting inside, and would drift again when switched on.
    /// </summary>
    private void FoundOver(PlaceSession carried, BridgeLink link, IReadOnlyList<string> stillDrifting)
    {
        var records = _playing.Records(link.Id);
        foreach (var id in stillDrifting)
        {
            if (records.Of(id) is { } before && HueShowOutput.StateCommand(before) is { } command) link.Queue?.Submit(command);
        }
        _carried.Remove(carried);
        _playing.Forget(carried);
        SaveCarried();
    }

    /// <summary>
    /// A show the bridge carried was ended from here: by Stop, or by a show that started on its lights. When
    /// the lights are not put back, the drift is ended all the same and the lights keep the show's colours.
    /// </summary>
    private void OnCarriedEnded(PlaceSession session, IReadOnlyList<string> left, bool restore)
    {
        var known = _carried.Remove(session, out var record);
        _playOn.Remove(session);
        if (known) SaveCarried();
        if (restore || Demo || LinkOf(session.Place.BridgeId) is not { Queue: { } queue } link) return;
        // A place the bridge was never heard to take has nothing to end.
        if (!known || record is not { Handed: true }) return;
        var sceneId = record.SceneId ?? link.Scenes?.GetValueOrDefault(session.Place.Id);
        if (left.Count == session.Place.LightIds.Count && sceneId is not null)
        {
            var still = new JsonMap { ["recall"] = new JsonMap { ["action"] = "static" } };
            queue.Submit(new HueCommand(HueCommand.Scene, sceneId, still, Lane: StaticLane));
            return;
        }
        // Another show took some of its lights. The ones it left are given the show's colours one by one,
        // because recalling the scene would reach into the lights of the show that has just started.
        if (BridgeShow.Of(session.Config)?.Tuned(TuningFor(session.Config.Id)) is not { } show) return;
        foreach (var id in left)
        {
            var number = Math.Max(0, session.Place.LightIds.ToList().IndexOf(id));
            var xy = DotColor.ToXy(show.Colours[number % show.Colours.Count].Rgb);
            queue.Submit(new HueCommand(HueCommand.Light, id, new JsonMap
            {
                ["dimming"] = new JsonMap { ["brightness"] = HueShowOutput.Percent(show.MeanBrightness) },
                ["color"] = new JsonMap { ["xy"] = new JsonMap { ["x"] = Math.Round(xy.X, 4), ["y"] = Math.Round(xy.Y, 4) } },
            }));
        }
    }

    // endregion
}
