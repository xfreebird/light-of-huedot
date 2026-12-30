using System.Text.Json;

namespace LightOfHuedot.Core.Tests;

/// <summary>
/// Two devices play in one room (spec/on-the-bridge.md, section 9): the show that was started last has the
/// lights. The decision runs against the shared cases, and the app against a made-up bridge.
/// </summary>
public class TwoDevicesTests
{
    private static readonly string[] Reading = ["GET"];

    private static ShowConfig Show(AppModel model, string id) => model.ShowFor(id)!;

    /// <summary>Aurora plays in the office and has been put into its scene, which has been looked at.</summary>
    private static (Net Net, FakeHome Home, AppModel Model) PlayingInTheOffice(Net? given = null)
    {
        var home = Net.First();
        var net = (given ?? new Net()).Paired(home);
        var model = net.Start();
        model.StartShow(Show(model, "aurora"), Net.Key(home, "r1"));
        net.Scheduler.AdvanceBy(3_000);
        Assert.Single(home.Scenes);
        return (net, home, model);
    }

    // region The shared cases

    [Fact]
    public void WhetherAPlaceGivesWayIsDecidedAsTheSharedCasesSay()
    {
        using var document = JsonDocument.Parse(Repo.Read("spec", "two-devices-vectors.json"));
        var cases = document.RootElement.GetProperty("cases").EnumerateArray().ToList();
        Assert.Equal(15, cases.Count);

        static List<string> Texts(JsonElement list) => list.EnumerateArray().Select(each => each.GetString()!).ToList();
        static Dictionary<string, string> Marks(JsonElement map) => map.EnumerateObject().ToDictionary(each => each.Name, each => each.Value.GetString()!);

        foreach (var each in cases)
        {
            var remembered = each.GetProperty("remembered");
            var (givesWay, _) = GivingWay.Decide(
                Texts(each.GetProperty("lights")),
                Texts(each.GetProperty("ownScenes")),
                Marks(each.GetProperty("written")),
                Texts(each.GetProperty("marksOfThisRun")).ToHashSet(),
                remembered.ValueKind == JsonValueKind.Null ? null : Marks(remembered),
                each.GetProperty("scenes").EnumerateArray()
                    .Select(scene => new GivingWay.SceneSeen(
                        scene.GetProperty("id").GetString()!, scene.GetProperty("appdata").GetString(), Texts(scene.GetProperty("lights"))))
                    .ToList());
            Assert.True(each.GetProperty("givesWay").GetBoolean() == givesWay, each.GetProperty("name").GetString());
        }
    }

    [Fact]
    public void OnlyMarksOfScenesThatCountAreRememberedAndOneThatIsGoneIsNotForgotten()
    {
        GivingWay.SceneSeen Seen(string id, string? appdata, params string[] lights) => new(id, appdata, lights);
        var none = new Dictionary<string, string>();
        var ours = new HashSet<string> { "aaa" };
        var (_, first) = GivingWay.Decide(
            ["l1"], ["s1"], none, ours, null,
            [Seen("s1", "lohd.aaa", "l1"), Seen("s2", "lohd.old", "l1"), Seen("s3", "lohd.far", "l9"), Seen("s4", "other", "l1"), Seen("s5", null, "l1")]);
        Assert.Equal([("s1", "aaa"), ("s2", "old")], first.OrderBy(mark => mark.Key).Select(mark => (mark.Key, mark.Value)));

        // It comes back with the mark it had: nobody has started anything.
        var (gone, second) = GivingWay.Decide(["l1"], ["s1"], none, ours, first, [Seen("s1", "lohd.aaa", "l1")]);
        var (back, _) = GivingWay.Decide(["l1"], ["s1"], none, ours, second, [Seen("s1", "lohd.aaa", "l1"), Seen("s2", "lohd.old", "l1")]);
        Assert.False(gone);
        Assert.False(back);
    }

    // endregion

    // region Looking

    [Fact]
    public void ABridgeIsLookedAtOnceForAllItsPlacesAndEveryThreeSecondsFromItsAnswer()
    {
        var home = Net.First();
        var net = new Net().Paired(home);
        var looks = new List<long>();
        home.Answer = call =>
        {
            if (call.Method == "GET" && call.Path.EndsWith("/scene", StringComparison.Ordinal)) looks.Add(net.Scheduler.NowMs);
            return null;
        };
        var model = net.Start();
        Assert.Empty(looks);
        model.StartShow(Show(model, "aurora"), Net.Key(home, "r1"));
        net.Scheduler.AdvanceBy(1_000);
        model.StartShow(Show(model, "ocean"), Net.Key(home, "r2"));
        net.Scheduler.AdvanceBy(5_000);
        looks.Clear();
        net.Scheduler.AdvanceBy(12_000);

        Assert.Equal(4, looks.Count);
        Assert.All(looks.Zip(looks.Skip(1)), pair => Assert.Equal(AppModel.LookEveryMs, pair.Second - pair.First));
        Assert.Equal(2, model.Playing.Count);

        // With nothing playing there is nothing to look after.
        model.StopAll();
        net.Scheduler.AdvanceBy(1_000);
        looks.Clear();
        net.Scheduler.AdvanceBy(20_000);
        Assert.Empty(looks);
    }

    [Theory]
    [InlineData(0, 3_000)]
    [InlineData(750, 3_000)]
    [InlineData(751, 3_004)]
    [InlineData(2_000, 8_000)]
    public void ABridgeThatTakesLongToAnswerIsLookedAtLessOften(long tookMs, long pauseMs)
    {
        Assert.Equal(pauseMs, AppModel.PauseAfterLook(tookMs));

        var (net, home, model) = PlayingInTheOffice();
        var looks = new List<long>();
        home.Answer = call =>
        {
            if (call.Method == "GET" && call.Path.EndsWith("/scene", StringComparison.Ordinal)) looks.Add(net.Scheduler.NowMs);
            return null;
        };
        home.Delay = path => path.EndsWith("/scene", StringComparison.Ordinal) ? net.Scheduler.Delay(tookMs) : null;
        net.Scheduler.AdvanceBy(40_000);

        Assert.True(looks.Count >= 3);
        // The pause is counted from the answer.
        Assert.All(looks.Zip(looks.Skip(1)), pair => Assert.InRange(pair.Second - pair.First, tookMs + pauseMs, tookMs + pauseMs + 1));
        Assert.Single(model.Playing);
    }

    [Fact]
    public void ALookThatFailsChangesNothingAndTheNextOneFollows()
    {
        var (net, home, model) = PlayingInTheOffice();
        home.RefusesScenes = true;
        home.StartedElsewhere("r1");
        net.Scheduler.AdvanceBy(10_000);
        Assert.Single(model.Playing);
        Assert.Null(model.ErrorMessage);

        home.RefusesScenes = false;
        net.Scheduler.AdvanceBy(3_000);
        Assert.Empty(model.Playing);
    }

    [Fact]
    public void InDemoModeNothingIsLookedAt()
    {
        var home = Net.First();
        var net = new Net().Paired(home);
        var model = net.Start(demo: true);
        model.StartShow(Show(model, "aurora"), model.Groups[0].Key);
        net.Scheduler.AdvanceBy(30_000);

        Assert.Single(model.Playing);
        Assert.Empty(home.Calls);
    }

    // endregion

    // region Giving way

    [Fact]
    public void WhenAnotherDeviceStartsAShowThePlaceGivesWayAndTouchesNothing()
    {
        using var folder = new TempFolder();
        folder.File("aurora.mp3");
        var (net, home, model) = PlayingInTheOffice(new Net { SoundFolder = Path.Combine(folder.Path, "kept"), BuiltInFolder = folder.Path });
        model.StartShow(Show(model, "ocean"), Net.Key(home, "r2"));
        net.Scheduler.AdvanceBy(3_000);
        Assert.StartsWith("start aurora.mp3", net.Player.Log.Last());
        var written = home.Scenes.Select(scene => scene.Written).ToList();

        home.StartedElsewhere("r1");
        home.Calls.Clear();
        net.Scheduler.AdvanceBy(3_000);

        // The other place plays on.
        Assert.Equal("r2", Assert.Single(model.Playing).Place.Id);
        Assert.Equal("Another device started a show in Office, so this one stopped.", model.Notice);
        Assert.Equal("stop", net.Player.Log.Last());
        // Not a word to its lights any more, and none to any scene.
        var look = home.Calls.FindIndex(call => call.Path.EndsWith("/scene", StringComparison.Ordinal));
        net.Scheduler.AdvanceBy(20_000);
        Assert.DoesNotContain(home.Calls.Skip(look), call => call.Path.EndsWith("/l1", StringComparison.Ordinal) || call.Path.EndsWith("/l2", StringComparison.Ordinal) || call.Path.EndsWith("/g1", StringComparison.Ordinal));
        Assert.DoesNotContain(home.Calls, call => call.Body?.Contains("\"brightness\":40.0", StringComparison.Ordinal) == true);
        Assert.Empty(home.SceneWrites);
        Assert.Equal(written, home.Scenes.Select(scene => scene.Written));
        Assert.Equal("lohd.zzzzzzzzzzz", home.Scenes.First(scene => scene.Group == "r1").Appdata);

        // It is said once.
        model.ClearNotice();
        net.Scheduler.AdvanceBy(20_000);
        Assert.Null(model.Notice);

        // How the lights were before is forgotten: the next show here asks the bridge again.
        home.Calls.Clear();
        model.StartShow(Show(model, "ocean"), Net.Key(home, "r1"));
        net.Scheduler.AdvanceBy(10_000);
        Assert.Contains(home.Calls, call => call.Method == "GET" && call.Path.EndsWith("/light", StringComparison.Ordinal));
        Assert.Equal(2, model.Playing.Count);
        Assert.Null(model.Notice);
    }

    /// <summary>
    /// The office has the app's scene from an earlier evening, and the bridge says "done" to the new mark but
    /// goes on showing the old one, for a while or for good. Nobody else is there: the show plays on, is
    /// handed over when the computer sleeps, and is taken over again.
    /// </summary>
    [Theory]
    [InlineData(false, 4)]
    [InlineData(true, 0)]
    public void AMarkTheBridgeKeepsOrShowsLateIsNotAnotherDevice(bool ignores, int stale)
    {
        var home = Net.First();
        home.AddScene("s-office", "r1", "lohd.earlierrun0", "inactive", "l1", "l2");
        (home.IgnoresMarks, home.StaleReadings) = (ignores, stale);
        var net = new Net().Paired(home);
        var model = net.Start();
        model.StartShow(Show(model, "aurora"), Net.Key(home, "r1"));
        net.Scheduler.AdvanceBy(20_000);
        Assert.Single(model.Playing);
        Assert.Null(model.Notice);

        model.OnSuspend();
        net.Scheduler.AdvanceBy(5_000);
        Assert.Equal("dynamic_palette", home.Scenes.Single().Active);
        model.OnResume();
        net.Scheduler.AdvanceBy(20_000);
        Assert.False(Assert.Single(model.Playing).Engine!.IsPaused);
        Assert.Null(model.Notice);

        // The next show there is no other device's either, and another device is still seen.
        model.StartShow(Show(model, "ocean"), Net.Key(home, "r1"));
        net.Scheduler.AdvanceBy(20_000);
        Assert.Single(model.Playing);
        Assert.Null(model.Notice);
        home.StartedElsewhere("r1");
        net.Scheduler.AdvanceBy(3_000);
        Assert.Empty(model.Playing);
        Assert.Equal(L10n.PlayingGaveWay("Office"), model.Notice);
    }

    /// <summary>A mark another device wrote since the last look at the bridge is replaced knowingly by the next start.</summary>
    [Fact]
    public void WhatAnotherDeviceWroteBeforeAStartIsReplacedKnowingly()
    {
        var (net, home, model) = PlayingInTheOffice();
        model.StopAll();
        net.Scheduler.AdvanceBy(5_000);
        home.StartedElsewhere("r1");
        home.IgnoresMarks = true;
        model.StartShow(Show(model, "ocean"), Net.Key(home, "r1"));
        net.Scheduler.AdvanceBy(20_000);
        Assert.Single(model.Playing);
        Assert.Null(model.Notice);
    }

    [Fact]
    public void TheNextRunKnowsAnOldMarkTheBridgeStillShows()
    {
        var home = Net.First();
        home.AddScene("s-office", "r1", "lohd.earlierrun0", "inactive", "l1", "l2");
        home.IgnoresMarks = true;
        var net = new Net().Paired(home);
        var first = net.Start();
        first.StartShow(Show(first, "aurora"), Net.Key(home, "r1"));
        net.Scheduler.AdvanceBy(3_000);
        first.OnSuspend();
        net.Scheduler.AdvanceBy(5_000);
        first.Close();

        var second = net.Start();
        net.Scheduler.AdvanceBy(20_000);
        var playing = Assert.Single(second.Playing);
        Assert.False(playing.Engine!.IsPaused);
        Assert.Null(second.Notice);
    }

    [Fact]
    public void SeveralPlacesThatGiveWayAtOnceAreAllNamed()
    {
        var (net, home, model) = PlayingInTheOffice();
        model.StartShow(Show(model, "ocean"), Net.Key(home, "r2"));
        net.Scheduler.AdvanceBy(3_000);
        home.StartedElsewhere("r1");
        home.StartedElsewhere("r2");
        net.Scheduler.AdvanceBy(3_000);

        Assert.Empty(model.Playing);
        Assert.Equal([L10n.PlayingGaveWay("Office"), L10n.PlayingGaveWay("Hall")], model.Notice!.Split('\n'));
    }

    [Fact]
    public void WhatWaitsForTheLightsIsDroppedAndNothingElse()
    {
        var time = new VirtualScheduler();
        var sent = new List<string>();
        var queue = new CommandQueue(time, command =>
        {
            sent.Add(command.Key);
            return Task.CompletedTask;
        });
        var playing = new PlayingPlaces(time, (_, command) => queue.Submit(command), (_, keys) => queue.Drop(keys));
        static HueLight Lamp(string id) => new(id, id, $"d-{id}", true, true, true, 153, 500, true, 30.0, 0.3, 0.3);
        var office = new HueGroup("office", "Office", GroupKind.Room, ["a", "b", "c", "d"], "g-office", "b1");
        var hall = new HueGroup("hall", "Hall", GroupKind.Room, ["e", "f"], "g-hall", "b1");
        var aurora = ShowCatalog.ById("aurora")!;
        foreach (var place in new[] { office, hall })
        {
            var lamps = place.LightIds.Select(Lamp).ToList();
            _ = playing.StartIn(new PlayingPlaces.Start(place, aurora, new ShowTuning(), lamps, Restore: true, Fetch: () => Task.FromResult<IReadOnlyList<HueLight>>(lamps)));
        }
        foreach (var id in office.LightIds.Concat(hall.LightIds)) queue.Submit(new HueCommand(HueCommand.Light, id, new JsonMap { ["x"] = 1.0 }));
        queue.Submit(new HueCommand(HueCommand.GroupedLight, "g-office", new JsonMap()));
        Assert.True(queue.PendingCount >= 5);

        playing.GiveWay([playing.SessionIn(office.Key)!]);
        // One command had left the queue before.
        var before = sent.Count;
        time.AdvanceBy(1_000);
        Assert.Equal("hall", Assert.Single(playing.Sessions).Place.Id);
        Assert.DoesNotContain(sent.Skip(before + 1), key => key.EndsWith("office", StringComparison.Ordinal) || office.LightIds.Any(id => key.StartsWith($"light/{id}", StringComparison.Ordinal)));
        Assert.Contains("light/e", sent);
        Assert.Contains("light/f", sent);
        Assert.Null(playing.Records("b1").Of("a"));
        Assert.NotNull(playing.Records("b1").Of("e"));
    }

    [Fact]
    public void AtTheFirstLookAnotherMarkThanTheOneJustWrittenMeansGivingWayAtOnce()
    {
        var home = Net.First();
        var net = new Net().Paired(home);
        home.Answer = call =>
        {
            // Another device writes right after this one.
            if (call.Method == "GET" && call.Path.EndsWith("/scene", StringComparison.Ordinal) && home.Scenes.Count > 0) home.StartedElsewhere("r1");
            return null;
        };
        var model = net.Start();
        model.StartShow(Show(model, "aurora"), Net.Key(home, "r1"));
        net.Scheduler.AdvanceBy(2_500);

        Assert.Empty(model.Playing);
        Assert.Equal(L10n.PlayingGaveWay("Office"), model.Notice);
    }

    [Fact]
    public void AZoneThatSharesALightCountsAndOneThatSharesNoneDoesNot()
    {
        var (net, home, model) = PlayingInTheOffice();
        // Another device plays in the hall, which shares no light with the office.
        home.AddScene("s-hall", "r2", "lohd.yyyyyyyyyyy", "inactive", "l3");
        net.Scheduler.AdvanceBy(4_000);
        Assert.Single(model.Playing);

        // And then on the desk, a zone inside the office that had no scene yet.
        home.AddScene("s-desk", "z1", "lohd.xxxxxxxxxxx", "inactive", "l1");
        net.Scheduler.AdvanceBy(4_000);
        Assert.Empty(model.Playing);
    }

    [Fact]
    public void AllTheLightsOfABridgeGiveWayWhenAnotherDeviceStartsInOneRoom()
    {
        var home = Net.First();
        var net = new Net().Paired(home);
        var model = net.Start();
        model.StartShow(Show(model, "aurora"), Net.Key(home, "home"));
        net.Scheduler.AdvanceBy(5_000);
        Assert.Single(model.Playing);

        home.StartedElsewhere("r2");
        net.Scheduler.AdvanceBy(3_000);
        Assert.Empty(model.Playing);
    }

    [Fact]
    public void AShowOfOurOwnInASecondPlaceNeverMakesTheFirstGiveWay()
    {
        var home = Net.First();
        // The hall's scene still names a light that has since moved to the office.
        var hall = home.AddScene("s-hall", "r2", "lohd.aaaaaaaaaaa", "inactive", "l1", "l3");
        var net = new Net { Microphone = new HearingMicrophone() }.Paired(home);
        var model = net.Start();
        model.StartShow(Show(model, "aurora"), Net.Key(home, "r1"));
        net.Scheduler.AdvanceBy(5_000);

        // Live Sound writes its mark and leaves the lights the scene names as they are.
        model.StartShow(Show(model, "sound"), Net.Key(home, "r2"));
        net.Scheduler.AdvanceBy(10_000);
        Assert.NotEqual("lohd.aaaaaaaaaaa", hall.Appdata);
        Assert.Equal(["l1", "l3"], hall.Lights);
        Assert.Equal(2, model.Playing.Count);
        Assert.Null(model.Notice);

        // Another show in the same place does not either.
        model.StartShow(Show(model, "ocean"), Net.Key(home, "r1"));
        net.Scheduler.AdvanceBy(10_000);
        Assert.Equal(2, model.Playing.Count);
        Assert.Null(model.Notice);
    }

    [Fact]
    public void WithTheSwitchOffTheAppStillLooksAndGivesWay()
    {
        var home = Net.First();
        home.AddScene("s-office", "r1", "lohd.aaaaaaaaaaa", "inactive", "l1", "l2");
        var net = new Net { Microphone = new HearingMicrophone() }.Paired(home);
        var model = net.Start();
        model.UpdateCarryOn(false);
        model.StartShow(Show(model, "aurora"), Net.Key(home, "r1"));
        net.Scheduler.AdvanceBy(4_000);
        Assert.Single(model.Playing);

        home.StartedElsewhere("r1");
        net.Scheduler.AdvanceBy(3_000);
        Assert.Empty(model.Playing);

        // Live Sound says nothing either while the switch is off.
        model.StartShow(Show(model, "sound"), Net.Key(home, "r1"));
        net.Scheduler.AdvanceBy(3_000);
        Assert.Single(model.Playing);
        Assert.Empty(home.SceneWrites);
    }

    // endregion

    // region Held, handed over, asleep

    private static (Net Net, FakeHome Home, AppModel Model) LiveSoundInTheOffice()
    {
        var home = Net.First();
        home.AddScene("s-office", "r1", "lohd.aaaaaaaaaaa", "inactive", "l1", "l2");
        var net = new Net { Microphone = new HearingMicrophone() }.Paired(home);
        var model = net.Start();
        model.StartShow(Show(model, "sound"), Net.Key(home, "r1"));
        net.Scheduler.AdvanceBy(3_000);
        return (net, home, model);
    }

    [Fact]
    public void LiveSoundWritesOnlyTheMarkIntoASceneThatIsThereAndMakesNone()
    {
        var (net, home, model) = LiveSoundInTheOffice();
        var write = Assert.Single(home.SceneWrites);
        Assert.Equal(("PUT", "/clip/v2/resource/scene/s-office"), (write.Method, write.Path));
        using var said = JsonDocument.Parse(write.Body!);
        Assert.Equal("metadata", Assert.Single(said.RootElement.EnumerateObject()).Name);
        Assert.Equal("Light of Huedot", said.RootElement.GetProperty("metadata").GetProperty("name").GetString());
        Assert.Matches("^lohd\\.[a-z0-9]{11}$", said.RootElement.GetProperty("metadata").GetProperty("appdata").GetString());

        // The hall has no scene of the app's, and gets none.
        model.StartShow(Show(model, "sound"), Net.Key(home, "r2"));
        net.Scheduler.AdvanceBy(5_000);
        Assert.Single(home.Scenes);
        Assert.Single(home.SceneWrites);

        home.StartedElsewhere("r1");
        net.Scheduler.AdvanceBy(3_000);
        Assert.Equal("r2", Assert.Single(model.Playing).Place.Id);
    }

    [Fact]
    public void AShowThatIsHeldIsLookedAfterToo()
    {
        var (net, home, model) = LiveSoundInTheOffice();
        model.OnMinimised();
        net.Scheduler.AdvanceBy(10_000);
        Assert.True(Assert.Single(model.Playing).Engine!.IsPaused);

        home.StartedElsewhere("r1");
        net.Scheduler.AdvanceBy(3_000);
        Assert.Empty(model.Playing);
        Assert.Equal(L10n.PlayingGaveWay("Office"), model.Notice);
    }

    [Fact]
    public void AShowThatIsHeldCarriesOnOnlyAfterALook()
    {
        var (net, home, model) = LiveSoundInTheOffice();
        model.OnMinimised();
        net.Scheduler.AdvanceBy(4_000);
        home.Calls.Clear();
        model.OnRestored();
        Assert.True(Assert.Single(model.Playing).Engine!.IsPaused);
        net.Scheduler.RunCurrent();
        Assert.False(Assert.Single(model.Playing).Engine!.IsPaused);
        Assert.Equal("/clip/v2/resource/scene", home.Calls[0].Path);

        // It cannot be asked: the show carries on as if nothing had happened.
        model.OnMinimised();
        home.RefusesScenes = true;
        model.OnRestored();
        net.Scheduler.RunCurrent();
        Assert.False(Assert.Single(model.Playing).Engine!.IsPaused);
        home.RefusesScenes = false;
        net.Scheduler.AdvanceBy(4_000);

        // Another device was faster: not one command goes out.
        model.OnMinimised();
        net.Scheduler.AdvanceBy(1_000);
        home.StartedElsewhere("r1");
        home.Calls.Clear();
        model.OnRestored();
        net.Scheduler.AdvanceBy(5_000);
        Assert.Empty(model.Playing);
        Assert.Equal(Reading, home.Calls.Select(call => call.Method).Distinct());
    }

    [Fact]
    public void BeforeAPlaceIsHandedOverItsSceneIsReadOnceMore()
    {
        var (net, home, model) = PlayingInTheOffice();
        model.StartShow(Show(model, "ocean"), Net.Key(home, "r2"));
        net.Scheduler.AdvanceBy(3_100);
        home.StartedElsewhere("r1");
        home.Calls.Clear();

        model.Close();
        net.Scheduler.AdvanceBy(4_000);

        // One reading for both places, and the hall alone is handed over.
        Assert.Single(home.Calls, call => call.Method == "GET");
        var recall = Assert.Single(home.Calls, call => call.Method != "GET");
        Assert.Equal("/clip/v2/resource/scene/" + home.Scenes.First(scene => scene.Group == "r2").Id, recall.Path);
        Assert.Equal("r2", Assert.Single(model.Playing).Place.Id);
        Assert.Equal("r2", Assert.Single(net.Storage.LoadCarried()).Place.Id);
        Assert.Equal(L10n.PlayingGaveWay("Office"), model.Notice);
        // That says nothing against the bridge.
        Assert.False(Assert.Single(model.Bridges).CarryRefused);
        Assert.False(model.Sending);
    }

    [Fact]
    public void AllTheLightsGiveWayAsOneBeforeTheyAreHandedOverAndNoLightIsPutBack()
    {
        var home = Net.First().Light("l7", on: true, brightness: 33.0);
        var net = new Net().Paired(home);
        var model = net.Start();
        model.StartShow(Show(model, "aurora"), Net.Key(home, "home"));
        net.Scheduler.AdvanceBy(5_100);
        home.StartedElsewhere("r2");
        home.Calls.Clear();

        model.Close();
        net.Scheduler.AdvanceBy(4_000);

        Assert.Equal(Reading, home.Calls.Select(call => call.Method));
        Assert.Empty(model.Playing);
        Assert.Empty(net.Storage.LoadCarried());
        Assert.Equal(L10n.PlayingGaveWay(model.Places.NameAlone(model.Places.Place(Net.Key(home, "home"))!)), model.Notice);
    }

    [Fact]
    public void AfterSleepAPlaceThatWasNotHandedOverGivesWayBeforeItPlaysOn()
    {
        var (net, home, model) = PlayingInTheOffice();
        home.SilentAboutScenes = true;
        model.OnSuspend();
        net.Scheduler.AdvanceBy(1_500);

        // Meanwhile somebody started a show there with another device.
        home.SilentAboutScenes = false;
        home.StartedElsewhere("r1");
        home.Calls.Clear();
        model.OnResume();
        net.Scheduler.AdvanceBy(10_000);

        Assert.Empty(model.Playing);
        Assert.Empty(net.Storage.LoadCarried());
        Assert.Equal(L10n.PlayingGaveWay("Office"), model.Notice);
        Assert.Equal(Reading, home.Calls.Select(call => call.Method).Distinct());
    }

    [Fact]
    public void WithTheSwitchOffAShowWaitsWhileTheComputerSleepsAndLooksBeforeItCarriesOn()
    {
        var home = Net.First();
        home.AddScene("s-office", "r1", "lohd.aaaaaaaaaaa", "inactive", "l1", "l2");
        var net = new Net().Paired(home);
        var model = net.Start();
        model.UpdateCarryOn(false);
        model.StartShow(Show(model, "aurora"), Net.Key(home, "r1"));
        net.Scheduler.AdvanceBy(4_000);

        model.OnSuspend();
        Assert.True(Assert.Single(model.Playing).Engine!.IsPaused);
        model.OnResume();
        net.Scheduler.RunCurrent();
        Assert.False(Assert.Single(model.Playing).Engine!.IsPaused);

        net.Scheduler.AdvanceBy(1_000);
        model.OnSuspend();
        net.Scheduler.AdvanceBy(500);
        home.StartedElsewhere("r1");
        home.Calls.Clear();
        model.OnResume();
        net.Scheduler.AdvanceBy(5_000);
        Assert.Empty(model.Playing);
        Assert.Equal(Reading, home.Calls.Select(call => call.Method).Distinct());
    }

    // endregion

    // region Telling the lights again

    /// <summary>One step that lasts a minute, and takes its time to get there.</summary>
    private static ShowConfig Slow(AppModel model, double fadeMs)
    {
        model.SaveCustomShow(new CustomShow("custom-slow", "Slow", [new TimelineStep(60_000, fadeMs, [new StepColor(0.6, 0.8, 0.7)])]));
        return Show(model, "custom-slow");
    }

    private static List<FakeBridge.Call> ToLights(FakeHome home) =>
        home.Puts.Where(call => call.Path.Contains("/light/", StringComparison.Ordinal)).ToList();

    [Theory]
    [InlineData(500.0, 400)]
    [InlineData(20_000.0, 12_000)]
    public void EightSecondsAfterAStartEachLightIsToldOnceMoreCompletely(double fadeMs, int left)
    {
        var home = Net.First();
        var net = new Net().Paired(home);
        var model = net.Start();
        model.StartShow(Slow(model, fadeMs), Net.Key(home, "r1"));
        net.Scheduler.AdvanceBy(PlayingPlaces.RepeatAfterMs - 1);
        // The show was in its scene long before its second step, so another device can see that it started.
        Assert.Single(home.Scenes);
        home.Calls.Clear();

        net.Scheduler.AdvanceBy(2_000);
        var told = ToLights(home);
        Assert.Equal(["/clip/v2/resource/light/l1", "/clip/v2/resource/light/l2"], told.Select(call => call.Path));
        foreach (var call in told)
        {
            using var body = JsonDocument.Parse(call.Body!);
            Assert.True(body.RootElement.GetProperty("on").GetProperty("on").GetBoolean());
            Assert.Equal(70.0, body.RootElement.GetProperty("dimming").GetProperty("brightness").GetDouble());
            Assert.True(body.RootElement.GetProperty("color").TryGetProperty("xy", out _));
            Assert.Equal(left, body.RootElement.GetProperty("dynamics").GetProperty("duration").GetInt32());
        }

        // Once.
        home.Calls.Clear();
        net.Scheduler.AdvanceBy(30_000);
        Assert.Empty(ToLights(home));
    }

    [Fact]
    public void AShowThatWasStoppedHeldOrTakenOverAgainDoesNotRepeatItself()
    {
        // Taken over again: the engine starts anew, and nothing follows its first changes.
        var home = Net.First();
        var net = new Net().Paired(home);
        var model = net.Start();
        model.StartShow(Slow(model, 500.0), Net.Key(home, "r1"));
        net.Scheduler.AdvanceBy(3_000);
        model.OnSuspend();
        net.Scheduler.AdvanceBy(2_000);
        Assert.True(Assert.Single(model.Playing).OnTheBridge);
        model.OnResume();
        net.Scheduler.AdvanceBy(1_000);
        Assert.False(Assert.Single(model.Playing).OnTheBridge);
        home.Calls.Clear();
        net.Scheduler.AdvanceBy(20_000);
        Assert.Empty(ToLights(home));

        // Held by then, and carrying on later.
        var (net2, home2, model2) = LiveSoundInTheOffice();
        model2.OnMinimised();
        net2.Scheduler.AdvanceBy(1_000);
        home2.Calls.Clear();
        net2.Scheduler.AdvanceBy(20_000);
        Assert.Empty(ToLights(home2));

        // Stopped by then.
        var home3 = Net.First();
        var net3 = new Net().Paired(home3);
        var model3 = net3.Start();
        model3.UpdateRestoreOnStop(false);
        model3.StartShow(Slow(model3, 500.0), Net.Key(home3, "r1"));
        net3.Scheduler.AdvanceBy(3_000);
        model3.StopIn(Net.Key(home3, "r1"));
        home3.Calls.Clear();
        net3.Scheduler.AdvanceBy(20_000);
        Assert.Empty(ToLights(home3));
    }

    // endregion
}
