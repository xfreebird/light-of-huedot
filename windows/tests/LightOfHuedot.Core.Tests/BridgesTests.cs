namespace LightOfHuedot.Core.Tests;

/// <summary>Several Hue Bridges (spec/bridges.md), as the app does it against made-up bridges.</summary>
public class BridgesTests
{
    private static ShowConfig Show(AppModel model, string id) => model.ShowFor(id)!;

    [Fact]
    public void TheBridgesAreListedInTheOrderTheyWerePairedEachWithItsPlaces()
    {
        var (first, second) = (Net.First(), Net.Second());
        var net = new Net().Paired(first, second);
        var model = net.Start();

        Assert.True(model.Places.Several);
        Assert.Equal([first.Id, second.Id], model.Places.Sections.Select(section => section.BridgeId));
        // Neither was ever renamed, so each is written with the end of its id.
        Assert.Equal(["Hue Bridge · 1A2B3C", "Hue Bridge · 4D5E6F"], model.Places.Sections.Select(section => section.Name));
        Assert.Equal(["Hue Bridge · 1A2B3C", "Hue Bridge · 4D5E6F"], model.Bridges.Select(bridge => bridge.Name));
        Assert.All(model.Bridges, bridge => Assert.Equal(BridgeState.Reachable, bridge.State));
        Assert.Equal([3, 3], model.Bridges.Select(bridge => bridge.Lights));

        // No one bridge of several is the whole home: the place for all its lights has its name.
        Assert.Equal(["Hue Bridge · 1A2B3C", "Hall", "Office", "Desk"], model.Places.Sections[0].Places.Select(place => place.Name));
        Assert.Equal(["Hue Bridge · 4D5E6F", "Garden", "Office"], model.Places.Sections[1].Places.Select(place => place.Name));

        // Named alone, a place has its bridge's name only when another bridge has a place of that name.
        string Alone(FakeHome home, string id) => model.Places.NameAlone(model.Places.Place(Net.Key(home, id))!);
        Assert.Equal("Garden", Alone(second, "r9"));
        Assert.Equal("Hall", Alone(first, "r2"));
        Assert.Equal("Office (Hue Bridge · 1A2B3C)", Alone(first, "r1"));
        Assert.Equal("Office (Hue Bridge · 4D5E6F)", Alone(second, "r1"));
        Assert.Equal("Hue Bridge · 4D5E6F", Alone(second, "home"));

        // The current place is the first room of the first bridge until one is chosen.
        Assert.Equal(Net.Key(first, "r2"), model.CurrentPlace?.Key);
        Assert.Equal("Hall · 1 light", model.TargetLabel);
        model.SelectPlace(Net.Key(second, "r1"));
        Assert.Equal("Office (Hue Bridge · 4D5E6F) · 2 lights", model.TargetLabel);
        Assert.Equal(Net.Key(second, "r1"), net.Storage.CurrentPlace);
    }

    [Fact]
    public void WithOneBridgeNothingNamesTheBridge()
    {
        var first = Net.First();
        var model = new Net().Paired(first).Start();

        Assert.False(model.Places.Several);
        Assert.Null(model.Places.BridgeName(first.Id));
        Assert.Equal(L10n.HueAllLights, model.Places.Place(Net.Key(first, "home"))!.Name);
        Assert.Equal("Office", model.Places.NameAlone(model.Places.Place(Net.Key(first, "r1"))!));
    }

    [Fact]
    public void EachBridgeIsAskedWithItsOwnKeyAndARefreshAsksEveryBridge()
    {
        var (first, second) = (Net.First(), Net.Second());
        var net = new Net().Paired(first, second);
        var model = net.Start();

        Assert.All(first.Calls, call => Assert.Equal(first.Key, call.Headers["hue-application-key"]));
        Assert.All(second.Calls, call => Assert.Equal(second.Key, call.Headers["hue-application-key"]));
        Assert.Equal(4, first.Calls.Count);
        Assert.Equal(4, second.Calls.Count);

        model.Refresh();
        net.Scheduler.RunCurrent();
        Assert.Equal(8, first.Calls.Count);
        Assert.Equal(8, second.Calls.Count);
        Assert.False(model.Refreshing);
    }

    [Fact]
    public void TheOneBridgeOfAnEarlierVersionIsNotPairedAgain()
    {
        var first = Net.First();
        var net = new Net().With(first);
        net.Settings.Set([
            new("bridge.id", first.Id), new("bridge.host", first.Host), new("bridge.name", first.Name),
            new("bridge.fingerprint", first.Paired.Fingerprint), new("target.group", "r1"),
        ]);
        net.Secrets.Put("bridge.appKey", first.Key);

        var model = net.Start();
        Assert.Equal(Phase.Ready, model.Phase);
        Assert.Null(model.ErrorMessage);
        Assert.Equal(first.Paired, Assert.Single(model.Bridges).Bridge);
        // The place that was chosen is still the current place.
        Assert.Equal(Net.Key(first, "r1"), model.CurrentPlace?.Key);
        // The key is kept under the bridge's own name now.
        Assert.Equal(first.Key, net.Secrets.Get(AppModel.KeyName(first.Id)));
        Assert.Null(net.Secrets.Get("bridge.appKey"));

        // And a start after that finds everything where it is.
        var again = net.Start();
        Assert.Equal(Net.Key(first, "r1"), again.CurrentPlace?.Key);
        Assert.Null(again.ErrorMessage);
    }

    [Fact]
    public void AddingABridgeKeepsTheCurrentPlaceAndTheShowsAndGoesBackToSettings()
    {
        var (first, second) = (Net.First(), Net.Second());
        var net = new Net().Paired(first).With(second);
        var model = net.Start();
        model.SelectPlace(Net.Key(first, "r1"));
        model.StartShow(Show(model, "aurora"));
        net.Scheduler.AdvanceBy(1_000);

        model.Open(new Screen.Settings());
        model.Open(new Screen.AddBridge());
        model.StartScan();
        net.Announce(first);
        net.Announce(second);
        // The one that is paired is shown as paired, and is not paired again.
        Assert.True(model.IsPaired(first.Id));
        Assert.False(model.IsPaired(second.Id));

        model.BeginPairing(second.Found);
        net.Scheduler.RunCurrent();

        Assert.Equal([new Screen.Settings()], model.Stack);
        Assert.Equal([first.Id, second.Id], model.Bridges.Select(bridge => bridge.Bridge.Id));
        Assert.Equal([first.Paired, second.Paired], net.Storage.LoadBridges());
        Assert.Equal(second.Key, net.Secrets.Get(AppModel.KeyName(second.Id)));
        Assert.Equal(first.Key, net.Secrets.Get(AppModel.KeyName(first.Id)));
        Assert.Equal(Net.Key(first, "r1"), model.CurrentPlace?.Key);
        Assert.Equal("aurora", model.ActiveShowId);
        Assert.Equal(["Garden", "Office"], model.Places.Sections[1].Places.Skip(1).Select(place => place.Name));
        Assert.False(model.Scanning);
    }

    [Fact]
    public void ShowsOnDifferentBridgesNeverGetInEachOthersWay()
    {
        var (first, second) = (Net.First(), Net.Second());
        var net = new Net().Paired(first, second);
        var model = net.Start();

        // The two offices have the same ids on their bridges, and are different places all the same.
        model.StartShow(Show(model, "aurora"), Net.Key(first, "r1"));
        net.Scheduler.AdvanceBy(1_000);
        model.StartShow(Show(model, "ocean"), Net.Key(second, "r1"));
        net.Scheduler.AdvanceBy(1_000);
        Assert.Equal(2, model.Playing.Count);
        Assert.Equal(["Office (Hue Bridge · 1A2B3C)", "Office (Hue Bridge · 4D5E6F)"], model.Playing.Select(playing => playing.PlaceName));
        // Each bridge has its own budget: a show counts the lights driven on its own bridge only.
        Assert.All(model.Playing, playing => Assert.Equal(new ShowLoad(2, 1), playing.Engine!.Load));

        second.Calls.Clear();
        model.StopIn(Net.Key(first, "r1"));
        net.Scheduler.AdvanceBy(3_000);
        Assert.Equal(second.Id, Assert.Single(model.Playing).Place.BridgeId);
        Assert.DoesNotContain(second.Puts, call => call.Body!.Contains("\"brightness\":60"));
        Assert.Contains(first.Puts, call => call.Body!.Contains("\"brightness\":40"));
    }

    [Fact]
    public void DisconnectingOneBridgeStopsOnlyItsShowsAndForgetsOnlyItsKey()
    {
        var (first, second) = (Net.First(), Net.Second());
        var net = new Net().Paired(first, second);
        var model = net.Start();
        model.StartShow(Show(model, "aurora"), Net.Key(first, "r1"));
        net.Scheduler.AdvanceBy(1_000);
        model.StartShow(Show(model, "ocean"), Net.Key(second, "r9"));
        net.Scheduler.AdvanceBy(1_000);
        model.SelectPlace(Net.Key(first, "r1"));
        model.Open(new Screen.Settings());
        first.Calls.Clear();

        model.DisconnectBridge(first.Id);
        net.Scheduler.AdvanceBy(2_000);

        Assert.Equal(Net.Key(second, "r9"), Assert.Single(model.Playing).Place.Key);
        // Its lights were put back before it was let go.
        Assert.Contains(first.Puts, call => call.Body!.Contains("\"brightness\":40"));
        Assert.Equal(second.Id, Assert.Single(model.Bridges).Bridge.Id);
        Assert.Null(net.Secrets.Get(AppModel.KeyName(first.Id)));
        Assert.Equal(second.Key, net.Secrets.Get(AppModel.KeyName(second.Id)));
        Assert.Equal([second.Paired], net.Storage.LoadBridges());
        // The current place was one of its places: now it is the first place of the bridge that is left.
        Assert.Equal(Net.Key(second, "r9"), model.CurrentPlace?.Key);
        Assert.Equal(Phase.Ready, model.Phase);
        Assert.Equal([new Screen.Settings()], model.Stack);
        // With one bridge left nothing names it.
        Assert.False(model.Places.Several);
        Assert.Equal("Garden", model.Playing[0].PlaceName);

        model.DisconnectBridge(second.Id);
        Assert.Empty(model.Playing);
        Assert.Equal(Phase.Connect, model.Phase);
        Assert.Empty(net.Storage.LoadBridges());
    }

    [Fact]
    public void ABridgeThatCannotBeReachedIsListedWithWhatIsWrongAndHasNoPlacesMeanwhile()
    {
        var (first, second) = (Net.First(), Net.Second());
        second.Unreachable = true;
        var net = new Net().Paired(first, second);
        var model = net.Start();
        net.Scheduler.AdvanceBy(6_000);

        Assert.Equal([BridgeState.Reachable, BridgeState.Unreachable], model.Bridges.Select(bridge => bridge.State));
        Assert.Equal(L10n.HueErrorUnreachable, model.Bridges[1].Problem);
        Assert.Empty(model.Places.Sections[1].Places);
        Assert.Equal(L10n.BridgeNamedMessage("Hue Bridge · 4D5E6F", L10n.HueErrorUnreachable), model.ErrorMessage);
        Assert.False(model.NeedsPairing);
        Assert.Equal(second.Id, model.ProblemBridge?.Id);
        // The other bridge is used as if nothing was wrong.
        model.StartShow(Show(model, "aurora"));
        net.Scheduler.AdvanceBy(1_000);
        Assert.Equal(Net.Key(first, "r2"), Assert.Single(model.Playing).Place.Key);

        second.Unreachable = false;
        model.Refresh();
        net.Scheduler.RunCurrent();
        Assert.Null(model.ErrorMessage);
        Assert.Equal(3, model.Places.Sections[1].Places.Count);
        Assert.Single(model.Playing);
    }

    [Fact]
    public void ABridgeThatNoLongerAcceptsTheAppNeedsPairingAndCanBePairedAgainWhereItIs()
    {
        var (first, second) = (Net.First(), Net.Second());
        first.Refuses = true;
        var net = new Net().Paired(first, second);
        var model = net.Start();

        Assert.Equal([BridgeState.NeedsPairing, BridgeState.Reachable], model.Bridges.Select(bridge => bridge.State));
        Assert.True(model.NeedsPairing);
        Assert.Equal(first.Id, model.ProblemBridge?.Id);
        Assert.False(model.IsPaired(first.Id));
        // The first bridge has no places now, so the current place is one of the second's.
        Assert.Equal(second.Id, model.CurrentPlace?.BridgeId);

        first.Refuses = false;
        model.BeginPairing(first.Found);
        net.Scheduler.RunCurrent();
        Assert.Equal([first.Id, second.Id], model.Bridges.Select(bridge => bridge.Bridge.Id));
        Assert.All(model.Bridges, bridge => Assert.Equal(BridgeState.Reachable, bridge.State));
        Assert.Null(model.ErrorMessage);
        Assert.Equal(first.Id, model.CurrentPlace?.BridgeId);
    }

    [Fact]
    public void EightFailedCommandsInARowStopEveryShowOnThatBridgeAndNoOther()
    {
        var (first, second) = (Net.First(), Net.Second());
        var net = new Net().Paired(first, second);
        var model = net.Start();
        model.StartShow(Show(model, "running-dot"), Net.Key(first, "r1"));
        net.Scheduler.AdvanceBy(1_000);
        model.StartShow(Show(model, "running-dot"), Net.Key(second, "r1"));
        net.Scheduler.AdvanceBy(1_000);
        model.StartShow(Show(model, "aurora"), Net.Key(second, "r9"));
        net.Scheduler.AdvanceBy(1_000);
        Assert.Equal(3, model.Playing.Count);

        second.Unreachable = true;
        net.Scheduler.AdvanceBy(30_000);

        Assert.Equal(Net.Key(first, "r1"), Assert.Single(model.Playing).Place.Key);
        Assert.Equal(BridgeState.Unreachable, model.Bridges[1].State);
        Assert.Equal(L10n.BridgeNamedMessage("Hue Bridge · 4D5E6F", L10n.ErrorBridgeLost), model.ErrorMessage);
        var before = first.Calls.Count;
        net.Scheduler.AdvanceBy(5_000);
        Assert.True(first.Calls.Count > before);
    }

    [Fact]
    public void DemoModeCanBeStartedWithTwoBridges()
    {
        var net = new Net();
        var model = net.Start(demo: true, demoBridges: 2);

        Assert.True(model.Places.Several);
        Assert.Equal([L10n.DemoBridgeFirst, L10n.DemoBridgeSecond], model.Bridges.Select(bridge => bridge.Name));
        Assert.Equal([10, 3], model.Bridges.Select(bridge => bridge.Lights));
        Assert.Equal([DemoPlaces.RoomId, DemoPlaces.KitchenId], model.Places.Sections[0].Places.Select(place => place.Id));
        Assert.Equal([DemoPlaces.BedroomId], model.Places.Sections[1].Places.Select(place => place.Id));
        Assert.Equal(DemoPlaces.SecondBridgeId, model.Places.Sections[1].Places[0].BridgeId);

        model.StartShow(Show(model, "aurora"), model.Groups[0].Key);
        model.StartShow(Show(model, "ocean"), model.Groups[2].Key);
        net.Scheduler.AdvanceBy(1_000);
        Assert.Equal([L10n.DemoRoom, L10n.DemoBedroom], model.Playing.Select(playing => playing.PlaceName));
        // Demo mode never has more bridges than two, whatever it is asked for.
        Assert.Equal(2, new Net().Start(demo: true, demoBridges: 7).Bridges.Count);
        Assert.Single(new Net().Start(demo: true, demoBridges: 0).Bridges);
    }
}
