using System.Text.Json;
using System.Text.RegularExpressions;

namespace LightOfHuedot.Core.Tests;

/// <summary>
/// A show goes on without the app (spec/on-the-bridge.md): the two functions every app shares, run against the
/// shared cases, and what the app does with a made-up bridge that behaves as a real one was seen to.
/// </summary>
public class OnTheBridgeTests
{
    private const double Close = 0.001;

    private static ShowConfig Show(AppModel model, string id) => model.ShowFor(id)!;

    // region The shared cases

    [Fact]
    public void EveryShowOfTheSharedCasesGivesTheBridgeTheSameColoursAndPace()
    {
        using var document = JsonDocument.Parse(Repo.Read("spec", "on-the-bridge-vectors.json"));
        var cases = document.RootElement.GetProperty("shows").EnumerateArray().ToList();
        Assert.Equal(10, cases.Count);
        foreach (var each in cases)
        {
            var name = each.GetProperty("name").GetString();
            var steps = each.GetProperty("steps").EnumerateArray()
                .Select(step => new TimelineStep(
                    step.GetProperty("durationMs").GetDouble(),
                    step.GetProperty("fadeMs").GetDouble(),
                    step.GetProperty("colors").EnumerateArray()
                        .Select(colour => new StepColor(colour.GetProperty("h").GetDouble(), colour.GetProperty("s").GetDouble(), colour.GetProperty("b").GetDouble()))
                        .ToList()))
                .ToList();
            var setting = each.TryGetProperty("speedSetting", out var said) ? said.GetDouble() : 1.0;
            var expect = each.GetProperty("expect");

            var colours = BridgeShow.ColoursOf(steps);
            var wanted = expect.GetProperty("colours").EnumerateArray().ToList();
            Assert.True(wanted.Count == colours.Count, name);
            for (var at = 0; at < wanted.Count; at++)
            {
                Assert.True(Math.Abs(wanted[at][0].GetDouble() - colours[at].Hue) <= Close, name);
                Assert.True(Math.Abs(wanted[at][1].GetDouble() - colours[at].Saturation) <= Close, name);
                Assert.True(Math.Abs(wanted[at][2].GetDouble() - colours[at].Brightness) <= Close, name);
            }
            Assert.True(Math.Abs(expect.GetProperty("speed").GetDouble() - BridgeShow.SpeedOf(steps, setting)) <= Close, name);
        }
    }

    [Fact]
    public void EveryPaceIsASpeedAtWhichTheLightsVisiblyMove()
    {
        using var document = JsonDocument.Parse(Repo.Read("spec", "on-the-bridge-vectors.json"));
        var paces = document.RootElement.GetProperty("paces").EnumerateArray().ToList();
        Assert.Equal(9, paces.Count);
        foreach (var each in paces)
        {
            var speed = new BridgeShow(each.GetProperty("pace").GetDouble(), []).SceneSpeed;
            Assert.True(Math.Abs(each.GetProperty("expect").GetProperty("speed").GetDouble() - speed) <= Close, each.GetProperty("name").GetString());
        }
        Assert.All(BridgeShow.BuiltIn, show => Assert.InRange(show.Value.SceneSpeed, 0.65, 1.0));
    }

    [Fact]
    public void EveryCaseOfTheSharedCasesIsDecidedTheSame()
    {
        using var document = JsonDocument.Parse(Repo.Read("spec", "on-the-bridge-vectors.json"));
        var cases = document.RootElement.GetProperty("cases").EnumerateArray().ToList();
        Assert.Equal(16, cases.Count);
        foreach (var each in cases)
        {
            var name = each.GetProperty("name").GetString();
            var scene = each.GetProperty("scene");
            var lights = each.GetProperty("lights").EnumerateArray()
                .Select(light => new TakeOver.LightSeen(light.GetProperty("on").GetBoolean(), light.GetProperty("drifts").GetBoolean(), light.GetProperty("can").GetBoolean()))
                .ToList();

            var (result, still) = TakeOver.Decide(
                each.GetProperty("mark").GetString()!,
                scene.ValueKind == JsonValueKind.Null
                    ? null
                    : new TakeOver.SceneSeen(scene.GetProperty("appdata").GetString(), scene.GetProperty("active").GetString()!),
                each.GetProperty("other").GetBoolean(),
                lights);

            var expect = each.GetProperty("expect");
            Assert.True(expect.GetProperty("result").GetString() == (result == TakeOver.Result.Playing ? "playing" : "over"), name);
            Assert.True(expect.GetProperty("still").EnumerateArray().Select(at => at.GetInt32()).SequenceEqual(still), name);
        }
    }

    [Fact]
    public void TheCataloguesColoursAndPaceForTheBridgeAreTheOnesInTheSharedFile()
    {
        using var document = JsonDocument.Parse(Repo.Read("spec", "bridge-shows.json"));
        var listed = document.RootElement.GetProperty("shows").EnumerateObject().ToList();
        var carried = ShowCatalog.All.Where(show => !show.Listens).ToList();
        Assert.Equal(carried.Select(show => show.Id).Order(), listed.Select(show => show.Name).Order());
        foreach (var each in listed)
        {
            var mine = BridgeShow.Of(ShowCatalog.ById(each.Name)!)!;
            Assert.True(Math.Abs(each.Value.GetProperty("speed").GetDouble() - mine.Speed) <= Close, each.Name);
            var colours = each.Value.GetProperty("colours").EnumerateArray().ToList();
            Assert.True(colours.Count == mine.Colours.Count && colours.Count is >= 1 and <= BridgeShow.MostColours, each.Name);
            for (var at = 0; at < colours.Count; at++)
            {
                Assert.True(Math.Abs(colours[at][0].GetDouble() - mine.Colours[at].Hue) <= Close, each.Name);
                Assert.True(Math.Abs(colours[at][1].GetDouble() - mine.Colours[at].Saturation) <= Close, each.Name);
                Assert.True(Math.Abs(colours[at][2].GetDouble() - mine.Colours[at].Brightness) <= Close, each.Name);
            }
        }
        // Live Sound needs the microphone, so there is nothing a bridge could carry.
        Assert.Null(BridgeShow.Of(ShowCatalog.ById("sound")!));
    }

    [Fact]
    public void AShowsOwnSettingsCountForTheBridgeToo()
    {
        var aurora = BridgeShow.Of(ShowCatalog.ById("aurora")!)!;
        var tuned = aurora.Tuned(new ShowTuning(Speed: 2.0, Brightness: 0.5));
        Assert.Equal(0.5, tuned.Speed, 3);
        Assert.Equal(aurora.Colours[0].Brightness * 0.5, tuned.Colours[0].Brightness, 6);
        Assert.Equal(aurora.Colours[0].Hue, tuned.Colours[0].Hue);
        // The speed stays between 0.05 and 1 whatever the setting.
        Assert.Equal(1.0, aurora.Tuned(new ShowTuning(Speed: 100.0, Brightness: 1.0)).Speed);
        Assert.Equal(0.05, aurora.Tuned(new ShowTuning(Speed: 0.01, Brightness: 1.0)).Speed);

        var mine = new CustomShow("custom-1", "Mine", [new TimelineStep(4_000, 800, [new StepColor(0.6, 0.8, 0.7)])]).ToConfig();
        var made = BridgeShow.Of(mine)!;
        Assert.Equal(0.6, made.Speed, 3);
        Assert.Equal([new BridgeColour(216.0, 0.8, 0.7)], made.Colours);
        Assert.Equal(0.7, made.MeanBrightness, 6);
    }

    // endregion

    // region The scene the app keeps in a room

    private static (Net Net, FakeHome Home, AppModel Model) PlayingInTheOffice(string show = "aurora")
    {
        var home = Net.First();
        var net = new Net().Paired(home);
        var model = net.Start();
        model.StartShow(Show(model, show), Net.Key(home, "r1"));
        net.Scheduler.AdvanceBy(3_000);
        return (net, home, model);
    }

    [Fact]
    public void AfterAShowsFirstChangesTheShowIsPutIntoTheOneSceneOfItsRoom()
    {
        var (net, home, model) = PlayingInTheOffice();

        var made = Assert.Single(home.SceneCalls, call => call.Method == "POST");
        Assert.Single(home.SceneWrites);
        // The show did not wait for it: its first changes went out before.
        Assert.True(home.Calls.IndexOf(made) > home.Calls.FindIndex(call => call.Method == "PUT"));

        using var document = JsonDocument.Parse(made.Body!);
        var scene = document.RootElement;
        Assert.Equal("r1", scene.GetProperty("group").GetProperty("rid").GetString());
        Assert.Equal("room", scene.GetProperty("group").GetProperty("rtype").GetString());
        Assert.False(scene.GetProperty("auto_dynamic").GetBoolean());
        Assert.Equal("Light of Huedot", scene.GetProperty("metadata").GetProperty("name").GetString());
        Assert.Matches("^lohd\\.[a-z0-9]{11}$", scene.GetProperty("metadata").GetProperty("appdata").GetString());

        var aurora = BridgeShow.Of(ShowCatalog.ById("aurora")!)!;
        Assert.Equal(aurora.SceneSpeed, scene.GetProperty("speed").GetDouble(), 3);
        var palette = scene.GetProperty("palette");
        Assert.Equal(aurora.Colours.Count, palette.GetProperty("color").GetArrayLength());
        Assert.Equal(
            aurora.Colours.Select(colour => colour.Brightness * 100.0),
            palette.GetProperty("color").EnumerateArray().Select(colour => colour.GetProperty("dimming").GetProperty("brightness").GetDouble()));
        Assert.Equal(aurora.MeanBrightness * 100.0, Assert.Single(palette.GetProperty("dimming").EnumerateArray()).GetProperty("brightness").GetDouble(), 6);
        Assert.Equal(0, palette.GetProperty("color_temperature").GetArrayLength());
        Assert.Equal(0, palette.GetProperty("effects").GetArrayLength());

        // One action for each light the show drives: on, the mean brightness, and colour number k.
        var actions = scene.GetProperty("actions").EnumerateArray().ToList();
        Assert.Equal(["l1", "l2"], actions.Select(action => action.GetProperty("target").GetProperty("rid").GetString()));
        Assert.All(actions, action => Assert.True(action.GetProperty("action").GetProperty("on").GetProperty("on").GetBoolean()));
        Assert.All(actions, action => Assert.Equal(aurora.MeanBrightness * 100.0, action.GetProperty("action").GetProperty("dimming").GetProperty("brightness").GetDouble(), 6));
        var second = DotColor.ToXy(aurora.Colours[1].Rgb);
        Assert.Equal(second.X, actions[1].GetProperty("action").GetProperty("color").GetProperty("xy").GetProperty("x").GetDouble(), 3);

        // The next show there is written into the same scene, with a mark of its own. Nothing is recalled
        // while the app plays, and no second scene is ever made.
        var first = home.Scenes.Single().Appdata;
        model.StartShow(Show(model, "ocean"), Net.Key(home, "r1"));
        net.Scheduler.AdvanceBy(3_000);
        var written = Assert.Single(home.SceneCalls, call => call.Method == "PUT");
        Assert.Equal("/clip/v2/resource/scene/" + home.Scenes.Single().Id, written.Path);
        Assert.DoesNotContain("group", written.Body);
        Assert.DoesNotContain("recall", written.Body);
        Assert.NotEqual(first, home.Scenes.Single().Appdata);
        Assert.Equal(2, home.SceneWrites.Count());
    }

    [Fact]
    public void ALightWithoutColourGetsTheBrightnessAloneAndAllTheLightsUseTheScenesOfTheRooms()
    {
        var home = Net.First();
        var net = new Net().Paired(home);
        var model = net.Start();
        model.StartShow(Show(model, "aurora"), Net.Key(home, "home"));
        net.Scheduler.AdvanceBy(5_000);

        // All the lights of a bridge have no scene of their own: one in each room, all with the same mark.
        Assert.Equal(["r2", "r1"], home.Scenes.Select(scene => scene.Group));
        Assert.Single(home.Scenes.Select(scene => scene.Appdata).Distinct());
        var hall = home.Scenes.Single(scene => scene.Group == "r2");
        Assert.Equal(["l3"], hall.Lights);
        using var document = JsonDocument.Parse(hall.Written!);
        var action = document.RootElement.GetProperty("actions")[0].GetProperty("action");
        Assert.True(action.TryGetProperty("dimming", out _));
        Assert.False(action.TryGetProperty("color", out _));

        // The light's number is its number in the place the show plays in, not in its room.
        var office = home.Scenes.Single(scene => scene.Group == "r1");
        using var written = JsonDocument.Parse(office.Written!);
        var aurora = BridgeShow.Of(ShowCatalog.ById("aurora")!)!;
        var place = model.Places.Place(Net.Key(home, "home"))!;
        var number = place.LightIds.ToList().IndexOf("l2");
        var xy = DotColor.ToXy(aurora.Colours[number % aurora.Colours.Count].Rgb);
        var l2 = written.RootElement.GetProperty("actions").EnumerateArray().Single(each => each.GetProperty("target").GetProperty("rid").GetString() == "l2");
        Assert.Equal(xy.X, l2.GetProperty("action").GetProperty("color").GetProperty("xy").GetProperty("x").GetDouble(), 3);
    }

    [Fact]
    public void RequestsAboutScenesCountAsGroupCommandsOneASecond()
    {
        var home = Net.First();
        var net = new Net().Paired(home);
        var groups = new List<long>();
        home.Answer = call =>
        {
            var counts = call.Method != "GET" && (call.Path.Contains("/scene", StringComparison.Ordinal) || call.Path.Contains("/grouped_light/", StringComparison.Ordinal));
            if (counts) groups.Add(net.Scheduler.NowMs);
            return null;
        };
        var model = net.Start();
        model.StartShow(Show(model, "thunder"), Net.Key(home, "r1"));
        net.Scheduler.AdvanceBy(300);
        model.StartShow(Show(model, "disco"), Net.Key(home, "r1"));
        net.Scheduler.AdvanceBy(300);
        model.StartShow(Show(model, "thunder"), Net.Key(home, "r1"));
        net.Scheduler.AdvanceBy(20_000);
        model.Close();
        net.Scheduler.AdvanceBy(5_000);

        Assert.Contains(home.SceneCalls, call => call.Method == "POST");
        Assert.Contains(home.SceneCalls, call => call.Body?.Contains("recall") == true);
        Assert.True(groups.Count >= 2);
        for (var at = 1; at < groups.Count; at++) Assert.True(groups[at] - groups[at - 1] >= 1_000);
    }

    [Fact]
    public void WhereARoomHasSeveralOfTheAppsScenesTheFirstIsKeptAndNoOtherSceneIsEverTouched()
    {
        var home = Net.First();
        home.AddScene("b-ours", "r1", "lohd.aaaaaaaaaaa");
        home.AddScene("a-ours", "r1", "lohd.bbbbbbbbbbb");
        home.AddScene("theirs", "r1", "someone.else");
        home.AddScene("plain", "r1");
        var net = new Net().Paired(home);
        var model = net.Start();
        model.StartShow(Show(model, "aurora"), Net.Key(home, "r1"));
        net.Scheduler.AdvanceBy(5_000);

        Assert.Equal(["a-ours", "theirs", "plain"], home.Scenes.Select(scene => scene.Id));
        Assert.Matches("^lohd\\.[a-z0-9]{11}$", home.Scenes[0].Appdata);
        Assert.NotEqual("lohd.bbbbbbbbbbb", home.Scenes[0].Appdata);
        Assert.Equal("someone.else", home.Scenes[1].Appdata);
        Assert.DoesNotContain(home.SceneCalls, call => call.Method == "POST");
        Assert.DoesNotContain(home.SceneCalls, call => call.Path.EndsWith("/theirs", StringComparison.Ordinal) || call.Path.EndsWith("/plain", StringComparison.Ordinal));
    }

    [Fact]
    public void WithTheSwitchOffNoSceneIsMadeOrWrittenAndNothingIsHandedOver()
    {
        var home = Net.First();
        var net = new Net().Paired(home);
        var model = net.Start();
        Assert.True(model.CarryOn);
        model.UpdateCarryOn(false);
        Assert.False(net.Start().CarryOn);

        model.StartShow(Show(model, "aurora"), Net.Key(home, "r1"));
        net.Scheduler.AdvanceBy(3_000);
        model.Close();
        net.Scheduler.AdvanceBy(3_000);

        Assert.Empty(home.SceneWrites);
        Assert.Empty(model.Playing);
        Assert.Empty(net.Storage.LoadCarried());
        // The lights were put back, as closing the window always did.
        Assert.Contains(home.Puts, call => call.Body!.Contains("\"brightness\":40"));
    }

    // endregion

    // region Handing over

    [Fact]
    public void QuittingHandsEveryPlayingPlaceOverWithOneRecallAndPutsNoLightBack()
    {
        var (net, home, model) = PlayingInTheOffice();
        model.StartShow(Show(model, "ocean"), Net.Key(home, "r2"));
        net.Scheduler.AdvanceBy(3_000);
        home.Calls.Clear();

        model.Close();
        var sent = model.WhenSent();
        Assert.False(sent.IsCompleted);
        // The places are shown as playing on the bridge at once.
        Assert.Equal([true, true], model.Playing.Select(playing => playing.OnTheBridge));
        Assert.All(model.Playing, playing => Assert.Null(playing.Engine));
        net.Scheduler.AdvanceBy(4_000);

        Assert.True(sent.IsCompletedSuccessfully);
        Assert.False(model.Sending);
        // The scenes are read once more, and then there is one request for each place, and nothing else in it.
        Assert.Equal(3, home.Calls.Count);
        Assert.Equal(("GET", "/clip/v2/resource/scene"), (home.Calls[0].Method, home.Calls[0].Path));
        home.Calls.RemoveAt(0);
        Assert.All(home.Calls, call => Assert.Equal("""{"recall":{"action":"dynamic_palette","duration":2000}}""", call.Body));
        Assert.Equal(home.Scenes.Select(scene => "/clip/v2/resource/scene/" + scene.Id).Order(), home.Calls.Select(call => call.Path).Order());
        Assert.All(home.Scenes, scene => Assert.Equal("dynamic_palette", scene.Active));
        Assert.All(home.Lamps, lamp => Assert.True(lamp.Drifts));

        // What was handed over is remembered on the device: the place, the show, the mark, when it started,
        // and what the lights were before.
        var kept = net.Storage.LoadCarried();
        Assert.Equal([("r1", "aurora"), ("r2", "ocean")], kept.Select(place => (place.Place.Id, place.ShowId)));
        Assert.All(kept, place => Assert.True(place.Handed));
        Assert.Equal(net.WallStartMs, kept[0].StartedAtMs);
        Assert.Equal("lohd." + kept[0].Mark, home.Scenes.Single(scene => scene.Group == "r1").Appdata);
        Assert.Equal([(true, 40.0), (false, 10.0)], kept[0].Before.Select(light => (light.IsOn, light.Brightness)));
        Assert.All(model.Bridges, bridge => Assert.False(bridge.CarryRefused));
    }

    [Fact]
    public void AShowQuitWithinItsFirstMomentsIsPutIntoTheSceneFirstAndThenHandedOver()
    {
        var home = Net.First();
        var net = new Net().Paired(home);
        var model = net.Start();
        model.StartShow(Show(model, "aurora"), Net.Key(home, "r1"));
        net.Scheduler.RunCurrent();
        Assert.DoesNotContain(home.SceneCalls, call => call.Method != "GET");

        model.Close();
        net.Scheduler.AdvanceBy(5_000);

        Assert.Equal(["GET", "POST", "GET", "PUT"], home.SceneCalls.Select(call => call.Method));
        Assert.Contains("recall", home.SceneCalls.Last().Body);
        Assert.Equal("dynamic_palette", home.Scenes.Single().Active);
        Assert.True(Assert.Single(net.Storage.LoadCarried()).Handed);
    }

    [Fact]
    public void AllTheLightsOfABridgeAreHandedOverAsItsRoomsAndALightInNoRoomIsPutBack()
    {
        var home = Net.First().Light("l7", on: true, brightness: 33.0);
        var net = new Net().Paired(home);
        var model = net.Start();
        model.StartShow(Show(model, "aurora"), Net.Key(home, "home"));
        net.Scheduler.AdvanceBy(5_000);
        Assert.Equal(4, Assert.Single(model.Playing).Place.LightIds.Count);
        home.Calls.Clear();

        model.Close();
        net.Scheduler.AdvanceBy(5_000);

        // From now on the place is its rooms, each a place of its own that plays that show.
        Assert.Equal(["r2", "r1"], model.Playing.Select(playing => playing.Place.Id));
        Assert.All(model.Playing, playing => Assert.True(playing.OnTheBridge));
        Assert.Equal(2, home.SceneWrites.Count(call => call.Body!.Contains("recall")));
        var kept = net.Storage.LoadCarried();
        Assert.Equal(["r2", "r1"], kept.Select(place => place.Place.Id));
        Assert.Single(kept.Select(place => place.Mark).Distinct());
        Assert.Equal([["l3"], ["l1", "l2"]], kept.Select(place => place.Before.Select(light => light.Id).ToList()));
        // Nothing would carry the light that is in no room.
        var back = Assert.Single(home.Puts, call => call.Path.EndsWith("/light/l7", StringComparison.Ordinal));
        Assert.Contains("\"brightness\":33", back.Body);
        Assert.DoesNotContain(home.Puts, call => call.Path.EndsWith("/light/l1", StringComparison.Ordinal));
    }

    [Fact]
    public void ABridgeThatRefusesIsNotHandedToTheShowStopsAsBeforeAndSettingsSaysSo()
    {
        var (net, home, model) = PlayingInTheOffice();
        home.RefusesScenes = true;
        home.Calls.Clear();

        model.Close();
        net.Scheduler.AdvanceBy(5_000);

        Assert.Empty(model.Playing);
        Assert.Empty(net.Storage.LoadCarried());
        Assert.False(model.Sending);
        // As before all this: closing the window puts the lights back.
        Assert.Contains(home.Puts, call => call.Path.EndsWith("/light/l1", StringComparison.Ordinal) && call.Body!.Contains("\"brightness\":40"));
        Assert.True(Assert.Single(model.Bridges).CarryRefused);
        Assert.True(Assert.Single(net.Start().Bridges).CarryRefused);

        // It says so until that bridge takes a show.
        home.RefusesScenes = false;
        var next = net.Start();
        next.StartShow(Show(next, "aurora"), Net.Key(home, "r1"));
        net.Scheduler.AdvanceBy(3_000);
        next.Close();
        net.Scheduler.AdvanceBy(5_000);
        Assert.False(Assert.Single(next.Bridges).CarryRefused);
    }

    // endregion

    // region Taking over

    private static (Net Net, FakeHome Home) OfficeHandedOver()
    {
        var (net, home, model) = PlayingInTheOffice();
        model.Close();
        net.Scheduler.AdvanceBy(5_000);
        Assert.True(Assert.Single(net.Storage.LoadCarried()).Handed);
        home.Calls.Clear();
        return (net, home);
    }

    [Fact]
    public void BackAgainTheAppPlaysAShowTheBridgeStillHasFromItsBeginningAsIfItHadPlayedAllAlong()
    {
        var (net, home) = OfficeHandedOver();
        net.Scheduler.AdvanceBy(3_600_000);

        var model = net.Start();
        // Its scenes and its lights: two requests, after the four that list the lights and the places.
        Assert.Equal(
            ["light", "room", "zone", "bridge_home", "scene", "light"],
            home.Calls.Take(6).Select(call => call.Path[(call.Path.LastIndexOf('/') + 1)..]));
        var playing = Assert.Single(model.Playing);
        Assert.False(playing.OnTheBridge);
        Assert.NotNull(playing.Engine);
        Assert.Equal("aurora", playing.Config.Id);
        Assert.Equal(net.WallStartMs, playing.StartedAtMs);
        Assert.Empty(net.Storage.LoadCarried());

        net.Scheduler.AdvanceBy(3_000);
        // The app's own commands end the drift in each light, and the show is in the scene again with a new mark.
        Assert.All(home.Lamps.Where(lamp => lamp.Id != "l3"), lamp => Assert.False(lamp.Drifts));
        Assert.Single(home.SceneCalls, call => call.Method == "PUT");

        // Stop still knows what the lights were before the show was ever started.
        home.Calls.Clear();
        model.StopIn(Net.Key(home, "r1"));
        net.Scheduler.AdvanceBy(2_000);
        Assert.Contains(home.Puts, call => call.Path.EndsWith("/light/l1", StringComparison.Ordinal) && call.Body!.Contains("\"brightness\":40"));
        Assert.Equal(
            ["""{"dimming":{"brightness":10.0},"color":{"xy":{"x":0.4,"y":0.3}}}""", """{"on":{"on":false}}"""],
            home.Puts.Where(call => call.Path.EndsWith("/light/l2", StringComparison.Ordinal)).Select(call => call.Body));
    }

    [Fact]
    public void ARoomThatWasSwitchedOffAndOnAgainIsStillPlaying()
    {
        var (net, home) = OfficeHandedOver();
        // Switched off at the wall and on again: the scene is inactive, the lights went back to drifting.
        home.Scenes.Single().Active = "inactive";

        var model = net.Start();
        Assert.False(Assert.Single(model.Playing).OnTheBridge);
    }

    [Fact]
    public void WhenSomeoneHasUsedTheLightsSinceTheShowIsOverAndNothingIsTouched()
    {
        var (net, home) = OfficeHandedOver();
        home.Scenes.Single().Active = "inactive";
        foreach (var lamp in home.Lamps) lamp.Drifts = false;

        var model = net.Start();
        net.Scheduler.AdvanceBy(5_000);

        Assert.Empty(model.Playing);
        Assert.Empty(net.Storage.LoadCarried());
        Assert.DoesNotContain(home.Calls, call => call.Method != "GET");
        // Its scene stays.
        Assert.Single(home.Scenes);
    }

    [Fact]
    public void ALightThatStillDriftsInAShowThatIsOverIsGivenWhatItWasWithoutBeingSwitched()
    {
        var (net, home) = OfficeHandedOver();
        // Someone switched one light off: it keeps drifting inside. The other was given a colour by hand.
        home.Scenes.Single().Active = "inactive";
        home.LampOf("l1").Drifts = false;
        home.LampOf("l2").On = false;

        var model = net.Start();
        net.Scheduler.AdvanceBy(5_000);

        Assert.Empty(model.Playing);
        var put = Assert.Single(home.Calls, call => call.Method != "GET");
        Assert.Equal("/clip/v2/resource/light/l2", put.Path);
        Assert.Equal("""{"dimming":{"brightness":10.0},"color":{"xy":{"x":0.4,"y":0.3}}}""", put.Body);
        Assert.False(home.LampOf("l2").Drifts);
        Assert.False(home.LampOf("l2").On);
    }

    [Fact]
    public void AnotherDevicesShowInTheSceneOrAnotherSceneOnTheLightsMeansOver()
    {
        var (net, home) = OfficeHandedOver();
        home.Scenes.Single().Appdata = "lohd.zzzzzzzzzzz";
        var model = net.Start();
        Assert.Empty(model.Playing);
        Assert.DoesNotContain(home.Calls, call => call.Method != "GET");

        var (net2, home2) = OfficeHandedOver();
        home2.Scenes.Single().Active = "inactive";
        home2.AddScene("someone", "z1", null, "dynamic_palette", "l1");
        var model2 = net2.Start();
        Assert.Empty(model2.Playing);
        Assert.DoesNotContain(home2.Calls, call => call.Method != "GET");
    }

    [Fact]
    public void ABridgeThatCannotBeReachedIsShownAsPlayingOnTheBridgeAndAskedAgainLater()
    {
        var (net, home) = OfficeHandedOver();
        home.Unreachable = true;

        var model = net.Start();
        net.Scheduler.AdvanceBy(6_000);
        var playing = Assert.Single(model.Playing);
        Assert.True(playing.OnTheBridge);
        Assert.Equal("Office", playing.PlaceName);
        Assert.Equal("aurora", playing.Config.Id);
        Assert.Single(net.Storage.LoadCarried());

        home.Unreachable = false;
        net.Scheduler.AdvanceBy(30_000);
        Assert.False(Assert.Single(model.Playing).OnTheBridge);
        Assert.Empty(net.Storage.LoadCarried());
    }

    // endregion

    // region Stop, sleep, disconnecting, demo mode

    [Fact]
    public void StopEndsAShowTheBridgeCarriesAndPutsTheLightsBack()
    {
        var (net, home) = OfficeHandedOver();
        home.Unreachable = true;
        var model = net.Start();
        net.Scheduler.AdvanceBy(6_000);
        home.Unreachable = false;
        home.Calls.Clear();

        model.StopIn(Net.Key(home, "r1"));
        net.Scheduler.AdvanceBy(3_000);

        Assert.Empty(model.Playing);
        Assert.Empty(net.Storage.LoadCarried());
        Assert.All(home.Lamps, lamp => Assert.False(lamp.Drifts));
        Assert.True(home.LampOf("l1").On);
        Assert.False(home.LampOf("l2").On);
        Assert.DoesNotContain(home.Calls, call => call.Body?.Contains("recall") == true);
    }

    [Fact]
    public void WithPuttingBackSwitchedOffStoppingACarriedPlaceRecallsItsSceneStatic()
    {
        var (net, home) = OfficeHandedOver();
        home.Unreachable = true;
        var model = net.Start();
        model.UpdateRestoreOnStop(false);
        net.Scheduler.AdvanceBy(6_000);
        home.Unreachable = false;
        home.Calls.Clear();

        model.StopAll();
        net.Scheduler.AdvanceBy(3_000);

        var recall = Assert.Single(home.Calls, call => call.Method != "GET");
        Assert.Equal("""{"recall":{"action":"static"}}""", recall.Body);
        Assert.Equal("static", home.Scenes.Single().Active);
        Assert.Empty(model.Playing);
    }

    [Fact]
    public void ACarriedPlaceCountsAsPlayingAShowStartedOnItsLightsStopsItFirst()
    {
        var time = new VirtualScheduler();
        var sent = new List<HueCommand>();
        var ended = new List<(string Place, IReadOnlyList<string> Left, bool Restore)>();
        var playing = new PlayingPlaces(
            time,
            (_, command) => sent.Add(command),
            carriedEnded: (session, left, restore) => ended.Add((session.Place.Id, left, restore)));
        static HueLight Lamp(string id, bool on) => new(id, id, $"d-{id}", true, true, true, 153, 500, on, 30.0, 0.3, 0.3);
        var office = new HueGroup("office", "Office", GroupKind.Room, ["a", "b"], "g-office", "b1");
        var desk = new HueGroup("desk", "Desk", GroupKind.Zone, ["a"], "g-desk", "b1");
        var aurora = ShowCatalog.ById("aurora")!;

        var carried = playing.Adopt(office, aurora, 1_000, "k3v9x0a7q2m", [Lamp("a", on: true), Lamp("b", on: false)]);
        Assert.True(carried.Carried);
        Assert.Equal([office.Key], playing.InTheWayOf(desk).Select(session => session.Place.Key));
        // A show the bridge carries sends nothing, so it takes nothing from the bridge's budget.
        Assert.Equal(new ShowLoad(0, 0), carried.Engine.Load);

        // The desk is a zone inside the office: its light is taken with its record, the other is put back.
        _ = playing.StartIn(new PlayingPlaces.Start(desk, aurora, new ShowTuning(), [Lamp("a", on: true)], Restore: true));
        time.RunCurrent();
        Assert.Equal("desk", Assert.Single(playing.Sessions).Place.Id);
        var (place, left, restore) = Assert.Single(ended);
        Assert.Equal(("office", true), (place, restore));
        Assert.Equal(["b"], left);
        Assert.Equal(["light/b", "light/b#off"], sent.Where(command => command.Id == "b").Select(command => command.Key));
        Assert.True(playing.Records("b1").IsHeld("a"));

        // Stopped with nothing put back, the lights no other show took are named, so their drift can be ended.
        var hall = new HueGroup("hall", "Hall", GroupKind.Room, ["c"], "g-hall", "b1");
        playing.Adopt(hall, aurora, 2_000, "k3v9x0a7q2n", [Lamp("c", on: true)]);
        Assert.True(playing.Stop(hall.Key, restore: false));
        Assert.Equal(("hall", false), (ended[1].Place, ended[1].Restore));
        Assert.Equal(["c"], ended[1].Left);
    }

    [Fact]
    public void GoingToSleepHandsOverAndWakingTakesOverAgain()
    {
        var (net, home, model) = PlayingInTheOffice();
        home.Calls.Clear();

        model.OnSuspend();
        Assert.True(model.Sending);
        net.Scheduler.AdvanceBy(2_000);
        Assert.False(model.Sending);
        Assert.True(Assert.Single(model.Playing).OnTheBridge);
        Assert.Equal("dynamic_palette", home.Scenes.Single().Active);
        Assert.True(Assert.Single(net.Storage.LoadCarried()).Handed);

        net.Scheduler.AdvanceBy(8 * 3_600_000);
        home.Calls.Clear();
        model.OnResume();
        net.Scheduler.RunCurrent();
        Assert.Equal(["scene", "light"], home.Calls.Take(2).Select(call => call.Path[(call.Path.LastIndexOf('/') + 1)..]));
        var playing = Assert.Single(model.Playing);
        Assert.False(playing.OnTheBridge);
        Assert.Equal(net.WallStartMs, playing.StartedAtMs);
        Assert.Empty(net.Storage.LoadCarried());
    }

    [Fact]
    public void APlaceTheBridgeWasNeverHeardToTakeBeforeSleepSimplyPlaysOnAfterIt()
    {
        var (net, home, model) = PlayingInTheOffice();
        home.SilentAboutScenes = true;

        model.OnSuspend();
        net.Scheduler.AdvanceBy(1_500);
        Assert.True(Assert.Single(model.Playing).OnTheBridge);
        Assert.False(Assert.Single(net.Storage.LoadCarried()).Handed);

        home.SilentAboutScenes = false;
        home.Calls.Clear();
        model.OnResume();
        net.Scheduler.AdvanceBy(3_000);
        Assert.False(Assert.Single(model.Playing).OnTheBridge);
        Assert.Empty(net.Storage.LoadCarried());
        Assert.NotEmpty(home.Puts);
        Assert.DoesNotContain(home.Calls, call => call.Body?.Contains("recall") == true);
    }

    [Fact]
    public void WakingBeforeTheNetworkIsBackTheAppWaitsForTheBridgeAndThenPlaysOn()
    {
        var (net, home, model) = PlayingInTheOffice();
        home.SilentAboutScenes = true;
        model.OnSuspend();
        net.Scheduler.AdvanceBy(1_500);

        // Awake again, and the network is not: nothing is sent into the void, and no show is lost to it.
        home.SilentAboutScenes = false;
        home.Unreachable = true;
        home.Calls.Clear();
        model.OnResume();
        net.Scheduler.AdvanceBy(5_000);
        Assert.True(Assert.Single(model.Playing).OnTheBridge);
        Assert.Empty(home.Puts);

        home.Unreachable = false;
        net.Scheduler.AdvanceBy(12_000);
        var playing = Assert.Single(model.Playing);
        Assert.False(playing.OnTheBridge);
        Assert.Equal(net.WallStartMs, playing.StartedAtMs);
        Assert.NotEmpty(home.Puts);
        // Time ran out before sleeping: that says nothing against the bridge.
        Assert.False(Assert.Single(model.Bridges).CarryRefused);
        Assert.False(model.Sending);
    }

    [Fact]
    public void ABridgeThatRefusesBeforeSleepIsNamedAndTheShowPlaysOnAfterIt()
    {
        var (net, home, model) = PlayingInTheOffice();
        home.RefusesScenes = true;
        model.OnSuspend();
        net.Scheduler.AdvanceBy(2_000);
        Assert.True(Assert.Single(model.Bridges).CarryRefused);
        Assert.False(Assert.Single(net.Storage.LoadCarried()).Handed);

        model.OnResume();
        net.Scheduler.AdvanceBy(3_000);
        Assert.False(Assert.Single(model.Playing).OnTheBridge);
        Assert.Empty(net.Storage.LoadCarried());
    }

    [Fact]
    public void DisconnectingABridgeDeletesTheAppsScenesOnItAndNoOther()
    {
        var (net, home, model) = PlayingInTheOffice();
        home.AddScene("theirs", "r2", "someone.else");
        Assert.Equal(2, home.Scenes.Count);

        model.DisconnectBridge(home.Id);
        net.Scheduler.AdvanceBy(5_000);

        Assert.Equal("theirs", Assert.Single(home.Scenes).Id);
        Assert.False(model.Sending);
        Assert.Contains(home.Puts, call => call.Body!.Contains("\"brightness\":40"));
    }

    [Fact]
    public void InDemoModeAShowThatPlayedWhenTheAppWasLeftPlaysWhenTheAppIsBack()
    {
        var net = new Net();
        var model = net.Start(demo: true);
        model.StartShow(Show(model, "aurora"), model.Groups[0].Key);
        model.StartShow(Show(model, "ocean"), model.Groups[2].Key);
        net.Scheduler.AdvanceBy(60_000);

        model.Close();
        Assert.Empty(model.Playing);

        net.Scheduler.AdvanceBy(60_000);
        var back = net.Start(demo: true);
        Assert.Equal([(DemoPlaces.RoomId, "aurora"), (DemoPlaces.BedroomId, "ocean")], back.Playing.Select(playing => (playing.Place.Id, playing.Config.Id)));
        Assert.All(back.Playing, playing => Assert.False(playing.OnTheBridge));
        Assert.All(back.Playing, playing => Assert.NotNull(playing.Engine));
        Assert.Equal(net.WallStartMs, back.Playing[0].StartedAtMs);
        // Once: a show that was stopped since does not come back.
        back.StopAll();
        back.Close();
        Assert.Empty(net.Start(demo: true).Playing);
    }

    [Fact]
    public void AMarkIsElevenSmallLettersAndDigitsAndNewEachTime()
    {
        var marks = Enumerable.Range(0, 50).Select(_ => PlayingPlaces.NewMark()).ToList();
        Assert.All(marks, mark => Assert.Matches(new Regex("^[a-z0-9]{11}$"), mark));
        Assert.Equal(50, marks.Distinct().Count());
    }

    [Fact]
    public void WhatWasHandedOverIsReadBackAsItWasWritten()
    {
        var place = new HueGroup("r1", "Office", GroupKind.Zone, ["l1", "l2"], "g1", "001788fffe1a2b3c");
        var before = new HueLight("l1", "Lamp", "d1", true, true, true, 153, 454, true, 40.5, 0.4, 0.3, 366);
        var off = new HueLight("l2", "Other", "d2", true, false, false, 153, 500, false, 0.0);
        var kept = new CarriedPlace(place, "aurora", "k3v9x0a7q2m", 1_800_000_000_123, [before, off], "scene-1", Handed: true, Replaced: ["aaaaaaaaaaa", "bbbbbbbbbbb"]);

        var read = Assert.Single(CarriedPlace.Parse(CarriedPlace.Encode([kept])));
        Assert.Equal(kept.Place with { LightIds = [] }, read.Place with { LightIds = [] });
        Assert.Equal(kept.Place.LightIds, read.Place.LightIds);
        Assert.Equal((kept.ShowId, kept.Mark, kept.StartedAtMs, kept.SceneId, kept.Handed), (read.ShowId, read.Mark, read.StartedAtMs, read.SceneId, read.Handed));
        Assert.Equal(kept.Before, read.Before);
        Assert.Equal(kept.Replaced, read.Replaced);
        Assert.Empty(CarriedPlace.Parse("not json"));
        Assert.Empty(CarriedPlace.Parse(null));
    }

    // endregion
}
