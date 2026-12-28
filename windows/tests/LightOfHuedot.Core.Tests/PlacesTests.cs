namespace LightOfHuedot.Core.Tests;

/// <summary>A show for each place (spec/rooms.md), as the app does it against made-up bridges.</summary>
public class PlacesTests
{
    private static ShowConfig Show(AppModel model, string id) => model.ShowFor(id)!;

    private static AppModel PlayingInOfficeAndHall(Net net, FakeHome home)
    {
        var model = net.Start();
        model.StartShow(Show(model, "aurora"), Net.Key(home, "r1"));
        net.Scheduler.AdvanceBy(1_000);
        model.StartShow(Show(model, "running-dot"), Net.Key(home, "r2"));
        net.Scheduler.AdvanceBy(1_000);
        return model;
    }

    [Fact]
    public void TwoRoomsPlayAtOnceEachItsOwnShow()
    {
        var home = Net.First();
        var net = new Net().Paired(home);
        var model = PlayingInOfficeAndHall(net, home);

        Assert.Equal([("r1", "aurora"), ("r2", "running-dot")], model.Playing.Select(playing => (playing.Place.Id, playing.Config.Id)));
        Assert.Equal(["Office", "Hall"], model.Playing.Select(playing => playing.PlaceName));
        Assert.All(model.Playing, playing => Assert.False(playing.OnTheBridge));
        Assert.Equal(net.WallStartMs + 1_000, model.Playing[1].StartedAtMs);

        // The screens act on the current place, which is the first room until another is chosen.
        Assert.Equal("r2", model.CurrentPlace?.Id);
        Assert.Equal("running-dot", model.ActiveShowId);
        model.SelectPlace(Net.Key(home, "r1"));
        Assert.Equal("aurora", model.ActiveShowId);
        Assert.Same(model.Playing[0].Engine, model.ActiveEngine);
        Assert.Equal(2, model.Playing.Count);
    }

    [Fact]
    public void AShowStartedInAPlaceReplacesTheShowThereAndNoOther()
    {
        var home = Net.First();
        var net = new Net().Paired(home);
        var model = PlayingInOfficeAndHall(net, home);

        model.StartShow(Show(model, "campfire"), Net.Key(home, "r1"));
        net.Scheduler.AdvanceBy(1_000);
        // The order is the order of the starts, so the office is the later one now.
        Assert.Equal([("r2", "running-dot"), ("r1", "campfire")], model.Playing.Select(playing => (playing.Place.Id, playing.Config.Id)));
    }

    [Fact]
    public void StoppingOnePlacePutsItsLightsBackAndLeavesTheOtherPlaying()
    {
        var home = Net.First();
        var net = new Net().Paired(home);
        var model = PlayingInOfficeAndHall(net, home);
        home.Calls.Clear();

        model.StopIn(Net.Key(home, "r1"));
        Assert.True(model.Sending);
        net.Scheduler.AdvanceBy(1_000);

        Assert.Equal("r2", Assert.Single(model.Playing).Place.Id);
        var back = home.Puts.Where(call => call.Path.EndsWith("/light/l1", StringComparison.Ordinal)).Last();
        Assert.Contains("\"brightness\":40", back.Body);
        Assert.Contains("\"on\":false", home.Puts.Last(call => call.Path.EndsWith("/light/l2", StringComparison.Ordinal)).Body);
        // The hall's show goes on sending, and nothing puts its light back.
        home.Calls.Clear();
        net.Scheduler.AdvanceBy(5_000);
        Assert.NotEmpty(home.Puts);
        Assert.All(home.PutIds, id => Assert.Contains(id, new[] { "l3", "g2" }));
        Assert.DoesNotContain(home.Puts, call => call.Body!.Contains("\"brightness\":75"));
    }

    [Fact]
    public void StopAllStopsEveryPlaceAndPutsEveryLightBack()
    {
        var home = Net.First();
        var net = new Net().Paired(home);
        var model = PlayingInOfficeAndHall(net, home);
        home.Calls.Clear();

        model.StopAll();
        net.Scheduler.AdvanceBy(2_000);

        Assert.Empty(model.Playing);
        Assert.Null(model.ActiveShowId);
        Assert.False(model.Sending);
        Assert.Contains("\"brightness\":40", home.Puts.Last(call => call.Path.EndsWith("/light/l1", StringComparison.Ordinal)).Body);
        Assert.Contains("\"brightness\":75", home.Puts.Last(call => call.Path.EndsWith("/light/l3", StringComparison.Ordinal)).Body);
        home.Calls.Clear();
        net.Scheduler.AdvanceBy(5_000);
        Assert.Empty(home.Calls);
    }

    [Fact]
    public void AShowForAllTheLightsStopsTheRoomsAndKeepsWhatTheirLightsWere()
    {
        var home = Net.First();
        var net = new Net().Paired(home);
        var model = PlayingInOfficeAndHall(net, home);
        var asked = home.Calls.Count(call => call.Method == "GET" && call.Path.EndsWith("/light", StringComparison.Ordinal));

        model.StartShow(Show(model, "ocean"), Net.Key(home, "home"));
        net.Scheduler.AdvanceBy(1_000);
        Assert.Equal("home", Assert.Single(model.Playing).Place.Id);
        // Every light had a record already, so the bridge was not asked how the lights are: it would have
        // answered with the colours of the shows that had just stopped.
        Assert.Equal(asked, home.Calls.Count(call => call.Method == "GET" && call.Path.EndsWith("/light", StringComparison.Ordinal)));

        home.Calls.Clear();
        model.StopIn(Net.Key(home, "home"));
        net.Scheduler.AdvanceBy(2_000);
        Assert.Contains("\"brightness\":40", home.Puts.Last(call => call.Path.EndsWith("/light/l1", StringComparison.Ordinal)).Body);
        Assert.Contains("\"brightness\":75", home.Puts.Last(call => call.Path.EndsWith("/light/l3", StringComparison.Ordinal)).Body);
    }

    [Fact]
    public void AZoneInsideARoomTakesItsLightAndTheRestOfTheRoomIsPutBack()
    {
        var home = Net.First();
        var net = new Net().Paired(home);
        var model = net.Start();
        model.StartShow(Show(model, "aurora"), Net.Key(home, "r1"));
        net.Scheduler.AdvanceBy(1_000);
        home.Calls.Clear();

        model.StartShow(Show(model, "ocean"), Net.Key(home, "z1"));
        net.Scheduler.AdvanceBy(1_000);
        Assert.Equal("z1", Assert.Single(model.Playing).Place.Id);
        // The other light of the office goes back to being off; the desk's light is the zone's now.
        Assert.Contains(home.Puts, call => call.Path.EndsWith("/light/l2", StringComparison.Ordinal) && call.Body!.Contains("\"on\":false"));
        Assert.DoesNotContain(home.Puts, call => call.Path.EndsWith("/light/l1", StringComparison.Ordinal) && call.Body!.Contains("\"brightness\":40"));

        model.StopIn(Net.Key(home, "z1"));
        net.Scheduler.AdvanceBy(1_000);
        Assert.Contains("\"brightness\":40", home.Puts.Last(call => call.Path.EndsWith("/light/l1", StringComparison.Ordinal)).Body);
    }

    [Fact]
    public void TheShowsOfABridgePaceThemselvesByAllTheLightsDrivenOnIt()
    {
        var home = Net.First();
        var net = new Net().Paired(home);
        var model = net.Start();
        model.StartShow(Show(model, "aurora"), Net.Key(home, "r1"));
        net.Scheduler.AdvanceBy(1_000);
        Assert.Equal(new ShowLoad(2, 1), model.Playing[0].Engine!.Load);

        model.StartShow(Show(model, "running-dot"), Net.Key(home, "r2"));
        net.Scheduler.AdvanceBy(1_000);
        // Three lights are driven now. Only the office sends room commands: the hall has one light.
        Assert.All(model.Playing, playing => Assert.Equal(new ShowLoad(3, 1), playing.Engine!.Load));

        model.StopIn(Net.Key(home, "r1"));
        Assert.Equal(new ShowLoad(1, 0), Assert.Single(model.Playing).Engine!.Load);
    }

    [Fact]
    public void TheBridgeIsNeverSentMoreThanItsBudgetHoweverManyPlacesPlay()
    {
        var home = Net.First();
        var net = new Net().Paired(home);
        var times = new List<(long At, bool Group)>();
        home.Answer = call =>
        {
            if (call.Method == "PUT") times.Add((net.Scheduler.NowMs, call.Path.Contains("/grouped_light/", StringComparison.Ordinal)));
            return null;
        };
        PlayingInOfficeAndHall(net, home);
        net.Scheduler.AdvanceBy(60_000);

        Assert.True(times.Count > 100);
        for (var at = 1; at < times.Count; at++) Assert.True(times[at].At - times[at - 1].At >= 125);
        var groups = times.Where(time => time.Group).Select(time => time.At).ToList();
        for (var at = 1; at < groups.Count; at++) Assert.True(groups[at] - groups[at - 1] >= 1_000);
    }

    [Fact]
    public void DeletingAShowStopsItWhereverItPlays()
    {
        var home = Net.First();
        var net = new Net().Paired(home);
        var model = net.Start();
        var mine = model.NewCustomShow();
        model.SaveCustomShow(mine);
        model.StartShow(Show(model, mine.Id), Net.Key(home, "r1"));
        net.Scheduler.AdvanceBy(500);
        model.StartShow(Show(model, mine.Id), Net.Key(home, "r2"));
        net.Scheduler.AdvanceBy(500);
        Assert.Equal(2, model.Playing.Count);

        model.DeleteCustomShow(mine.Id);
        Assert.Empty(model.Playing);
    }

    [Fact]
    public void DemoModeHasThreePlacesThatPlayAtOnce()
    {
        var net = new Net();
        var model = net.Start(demo: true);

        Assert.Equal([DemoPlaces.RoomId, DemoPlaces.KitchenId, DemoPlaces.BedroomId], model.Groups.Select(place => place.Id));
        Assert.Equal([6, 4, 3], model.Groups.Select(model.CountIn));
        Assert.Equal(DemoPlaces.RoomId, model.CurrentPlace?.Id);
        Assert.Equal(L10n.CommonTwoParts(L10n.DemoRoom, L10n.CountDots(6)), model.TargetLabel);
        // One bridge, which nothing names.
        Assert.False(model.Places.Several);

        foreach (var (place, show) in model.Groups.Zip(["aurora", "ocean", "campfire"]))
        {
            model.StartShow(Show(model, show), place.Key);
        }
        net.Scheduler.AdvanceBy(2_000);
        Assert.Equal(["aurora", "ocean", "campfire"], model.Playing.Select(playing => playing.Config.Id));
        Assert.Equal([6, 4, 3], model.Playing.Select(playing => playing.Engine!.Dots.Count));
        Assert.Equal([L10n.DemoRoom, L10n.DemoKitchen, L10n.DemoBedroom], model.Playing.Select(playing => playing.PlaceName));

        model.SelectPlace(model.Groups[2].Key);
        Assert.Equal(3, model.TargetCount);
        Assert.Equal("campfire", model.ActiveShowId);
        model.StopShow();
        Assert.Equal(2, model.Playing.Count);
        model.StopAll();
        Assert.Empty(model.Playing);
    }
}
