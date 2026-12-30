namespace LightOfHuedot.Core;

/// <summary>
/// The part of the model that lets two devices share a home (spec/on-the-bridge.md, section 9): the show that
/// was started last has the lights. While the app plays, it looks at the scenes of the bridge every few
/// seconds, and where another device has written that it started a show, the show here gives way.
/// </summary>
public sealed partial class AppModel
{
    /// <summary>How long after the bridge's answer it is looked at again, at the least, on the scheduler's clock.</summary>
    public const long LookEveryMs = 3_000;

    /// <summary>
    /// The pause before the next look, for an answer that took <paramref name="tookMs"/>: four times as long,
    /// so that a bridge with hundreds of scenes is not kept busy, and never less than <see cref="LookEveryMs"/>.
    /// </summary>
    public static long PauseAfterLook(long tookMs) => Math.Max(LookEveryMs, 4 * tookMs);

    /// <summary>What the app knows about the scenes around one show it plays.</summary>
    private sealed class Watch
    {
        /// <summary>The mark this start wrote into each of the place's own scenes, by the scene's id.</summary>
        public readonly Dictionary<string, string> Written = new(StringComparer.Ordinal);

        /// <summary>The marks seen at the last look; null before the first.</summary>
        public IReadOnlyDictionary<string, string>? Remembered;

        /// <summary>The show has been put into its scene, or has turned out not to go into one: it is looked after from now on.</summary>
        public bool Settled;

        /// <summary>The show is held and may carry on, once the bridge has been looked at.</summary>
        public bool Waiting;

        /// <summary>That look is done, and the show did not have to give way.</summary>
        public bool Cleared;
    }

    private readonly Dictionary<PlaceSession, Watch> _watches = [];

    /// <summary>Every mark this run of the app has written, for whichever of its places.</summary>
    private readonly HashSet<string> _marks = new(StringComparer.Ordinal);

    /// <summary>The computer is asleep, or about to be: no show can go on.</summary>
    private bool _asleep;

    private Watch WatchOf(PlaceSession session)
    {
        if (!_watches.TryGetValue(session, out var watch)) _watches[session] = watch = new Watch();
        return watch;
    }

    // region Saying that a show has started

    /// <summary>
    /// Says in the scene of the place that a show has started, once its first changes have gone to the queue,
    /// and looks after the place from then on. A show never waits for this.
    /// </summary>
    private void TellLater(PlaceSession session)
    {
        if (Demo || LinkOf(session.Place.BridgeId) is not { } link) return;

        void First()
        {
            session.Engine.FrameApplied -= First;
            _scheduler.Post(() =>
            {
                if (!_playing.Sessions.Contains(session) || session.Carried) return;
                if (CanBeCarried(session)) _ = SceneWrite(session, link);
                else if (CarryOn && session.Config.Listens) _ = WriteMark(session, link);
                else LookAfter(session, link);
            });
        }

        if (session.Engine.HasBegun) First();
        else session.Engine.FrameApplied += First;
    }

    /// <summary>The show has been put into its scene, or has turned out not to go into one: from now on its bridge is looked at.</summary>
    private void LookAfter(PlaceSession session, BridgeLink link)
    {
        if (!_playing.Sessions.Contains(session) || session.Carried) return;
        WatchOf(session).Settled = true;
        _scheduler.Post(() => Look(link));
    }

    /// <summary>
    /// A show that listens is not put into a scene, and still says that it started: where the place has the
    /// app's scene already, its <c>metadata</c> is written with the new mark, and nothing else.
    /// </summary>
    private async Task WriteMark(PlaceSession session, BridgeLink link)
    {
        var watch = WatchOf(session);
        var scenes = await ReadBeforeWriting(link, session.Place) ? link.Scenes : null;
        foreach (var room in ScenePlaces(link, session.Place))
        {
            if (scenes is null || !scenes.TryGetValue(room.Id, out var sceneId)) continue;
            _marks.Add(session.Mark);
            var before = link.Marks.GetValueOrDefault(room.Id);
            if (await Submit(link, new HueCommand(HueCommand.Scene, sceneId, new JsonMap { ["metadata"] = Metadata(session) })))
            {
                WroteOver(link, room.Id, before, session.Mark);
                watch.Written[sceneId] = session.Mark;
            }
            else if (ReferenceEquals(link.Scenes, scenes))
            {
                // The scene may be gone, deleted in another app: the bridge is asked again before the next try.
                link.Scenes = null;
            }
        }
        LookAfter(session, link);
    }

    // endregion

    // region Old marks

    /// <summary>
    /// The scenes of a bridge as they are now, with the mark this app wrote where the bridge still shows one
    /// that was written over. No other device ever writes a mark a second time: every start makes a new one.
    /// </summary>
    private static async Task<IReadOnlyList<HueScene>> FetchScenes(BridgeLink link, HueApi client, CancellationToken cancel = default)
    {
        var scenes = (await client.FetchScenes(cancel)).Select(AsWritten).ToList();
        foreach (var group in scenes.Where(IsOurs).GroupBy(scene => scene.GroupId, StringComparer.Ordinal))
        {
            link.Marks[group.Key] = MarkOf(group.MinBy(scene => scene.Id, StringComparer.Ordinal)!);
        }
        return scenes;

        HueScene AsWritten(HueScene scene) =>
            IsOurs(scene) && link.Replaced.GetValueOrDefault(scene.GroupId) is { } own && own.Old.Contains(MarkOf(scene))
                ? scene with { Appdata = TakeOver.AppdataPrefix + own.Mark }
                : scene;

        static string MarkOf(HueScene scene) => scene.Appdata![TakeOver.AppdataPrefix.Length..];
    }

    /// <summary>
    /// Makes sure the app's scenes are known, and reads them again where a place has one already: what another
    /// device put there since is written over knowingly. A second reading that fails changes nothing.
    /// </summary>
    private async Task<bool> ReadBeforeWriting(BridgeLink link, HueGroup place)
    {
        var known = link.Scenes;
        if (!await ReadScenes(link)) return false;
        if (known is null || link.Api is not { } client || !ScenePlaces(link, place).Any(room => known.ContainsKey(room.Id))) return true;
        try
        {
            await FetchScenes(link, client);
        }
        catch (HueException)
        {
            // What was known before has to do.
        }
        return true;
    }

    /// <summary>The bridge took a mark into a scene that was there.</summary>
    private static void WroteOver(BridgeLink link, string roomId, string? before, string mark) =>
        link.Replaced[roomId] = GivingWay.Replaced.With(link.Replaced.GetValueOrDefault(roomId), before, mark);

    // endregion

    // region Looking

    /// <summary>Looks at a bridge now, and from then on every few seconds for as long as the app plays a show there.</summary>
    private void Look(BridgeLink link)
    {
        link.NextLook?.Dispose();
        link.NextLook = null;
        // A look that is under way began before what is asked for now: another one follows it.
        if (link.Looking) link.LookAgain = true;
        else _ = RunLook(link);
    }

    /// <summary>One request for a bridge, however many of its places play. A look that fails changes nothing.</summary>
    private async Task RunLook(BridgeLink link)
    {
        if (Demo || !_links.Contains(link) || link.Api is not { } client) return;
        var watched = _playing.Sessions
            .Where(session => session.Place.BridgeId == link.Id && !session.Carried && _watches.GetValueOrDefault(session) is { Settled: true })
            .ToList();
        if (watched.Count == 0) return;
        var waiting = watched.Select(WatchOf).Where(watch => watch.Waiting).ToList();
        link.Looking = true;
        link.LookAgain = false;
        IReadOnlyList<HueScene>? scenes = null;
        var askedAt = _scheduler.NowMs;
        var tookMs = 0L;
        try
        {
            scenes = await FetchScenes(link, client);
        }
        catch (HueException)
        {
            // The next look follows in its time.
        }
        finally
        {
            link.Looking = false;
            tookMs = _scheduler.NowMs - askedAt;
        }
        if (!_links.Contains(link)) return;
        if (scenes is not null)
        {
            // One that was stopped, or handed over, while the bridge was answering is no longer looked after.
            var playing = _playing.Sessions;
            GiveWay(watched
                .Where(session => playing.Contains(session) && !session.Carried && MustGiveWay(session.Place, WatchOf(session), link, scenes))
                .ToList());
        }
        if (waiting.Count > 0)
        {
            foreach (var watch in waiting) (watch.Waiting, watch.Cleared) = (false, watch.Waiting);
            Settle();
        }
        if (link.LookAgain)
        {
            Look(link);
            return;
        }
        link.NextLook?.Dispose();
        link.NextLook = _scheduler.After(PauseAfterLook(tookMs), () => Look(link));
    }

    /// <summary>
    /// Whether a show that is held has to wait a little longer before it carries on, because its bridge is
    /// looked at first. The show is let go when that look has come back, whether it succeeded or not.
    /// </summary>
    private bool LooksFirst(PlaceSession session)
    {
        if (Demo || !session.Engine.IsPaused || LinkOf(session.Place.BridgeId) is not { Api: not null } link) return false;
        if (_watches.GetValueOrDefault(session) is not { Settled: true } watch) return false;
        if (watch.Cleared)
        {
            watch.Cleared = false;
            return false;
        }
        if (!watch.Waiting)
        {
            watch.Waiting = true;
            _scheduler.Post(() => Look(link));
        }
        return true;
    }

    /// <summary>Compares what a look brought with what is remembered for a place, and remembers it.</summary>
    private bool MustGiveWay(HueGroup place, Watch watch, BridgeLink link, IReadOnlyList<HueScene> scenes)
    {
        var rooms = ScenePlaces(link, place).Select(room => room.Id).ToHashSet(StringComparer.Ordinal);
        var own = scenes.Where(scene => rooms.Contains(scene.GroupId)).Select(scene => scene.Id).Concat(watch.Written.Keys).ToHashSet(StringComparer.Ordinal);
        var (givesWay, remembered) = GivingWay.Decide(
            place.LightIds, own, watch.Written, _marks, watch.Remembered,
            scenes.Select(scene => new GivingWay.SceneSeen(scene.Id, scene.Appdata, scene.LightIds)).ToList());
        watch.Remembered = remembered;
        return givesWay;
    }

    // endregion

    /// <summary>
    /// The shows end in these places, with their sound, because another device started one there. No light is
    /// put back and no scene is touched: they are the other show's now. The person is told once.
    /// </summary>
    /// <param name="sessions">What gives way.</param>
    /// <param name="places">The places to name, where they are not those of the sessions: all the lights of a bridge that were being handed over as its rooms.</param>
    private void GiveWay(IReadOnlyList<PlaceSession> sessions, IReadOnlyList<HueGroup>? places = null)
    {
        if (sessions.Count == 0) return;
        var told = (places ?? sessions.Select(session => session.Place).ToList())
            .Select(place => L10n.PlayingGaveWay(Places.NameAlone(place)))
            .ToList();
        foreach (var session in sessions)
        {
            _carried.Remove(session);
            _playOn.Remove(session);
        }
        SaveCarried();
        _playing.GiveWay(sessions);
        Notice = string.Join("\n", told);
    }
}
