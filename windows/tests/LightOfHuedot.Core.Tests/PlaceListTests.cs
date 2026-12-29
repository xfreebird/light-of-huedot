namespace LightOfHuedot.Core.Tests;

public class PlaceListTests
{
    private static HueGroup Place(string id, string name, GroupKind kind = GroupKind.Room, params string[] lights) =>
        new(id, name, kind, lights.Length > 0 ? lights : ["a"], $"g-{id}");

    [Fact]
    public void APlaceKeyNamesTheBridgeAndThePlaceOnIt()
    {
        Assert.Equal("b1/r1", PlaceKey.Of("b1", "r1"));
        Assert.Equal("b1", PlaceKey.BridgeOf("b1/r1"));
        Assert.Equal("r1", PlaceKey.PlaceOf("b1/r1"));
        // A key from before the app knew several bridges names none.
        Assert.Equal("r1", PlaceKey.Of("", "r1"));
        Assert.Null(PlaceKey.BridgeOf("r1"));
        Assert.Equal("r1", PlaceKey.PlaceOf("r1"));
    }

    [Fact]
    public void PlacesOfDifferentBridgesShareNoLight()
    {
        var mine = Place("r1", "Office", GroupKind.Room, "l1", "l2") with { BridgeId = "b1" };
        var zone = Place("z1", "Desk", GroupKind.Zone, "l2") with { BridgeId = "b1" };
        var theirs = Place("r1", "Office", GroupKind.Room, "l1", "l2") with { BridgeId = "b2" };

        Assert.True(mine.SharesLightsWith(zone));
        Assert.False(mine.SharesLightsWith(theirs));
        // Every command a show there can have waiting: each light, the switching off of each light, the room.
        Assert.Equal(["light/l1", "light/l2", "light/l1#off", "light/l2#off", "grouped_light/g-r1"], mine.CommandKeys);
    }

    [Fact]
    public void BridgesOfTheSameNameAreToldApartByTheEndOfTheirIds()
    {
        var names = PlaceList.BridgeNames([("001788fffe1a2b3c", "Hue Bridge"), ("001788fffe4d5e6f", "hue bridge "), ("ecb5fafffe000001", "Garden")]);
        Assert.Equal("Hue Bridge · 1A2B3C", names["001788fffe1a2b3c"]);
        Assert.Equal("hue bridge  · 4D5E6F", names["001788fffe4d5e6f"]);
        Assert.Equal("Garden", names["ecb5fafffe000001"]);
    }

    [Fact]
    public void TheFirstPlaceIsARoomOfTheFirstBridgeThatHasPlaces()
    {
        var list = new PlaceList([
            new BridgePlaces("b1", "Upstairs", []),
            new BridgePlaces("b2", "Garden", [Place("home", "All lights", GroupKind.Home), Place("z", "Beds", GroupKind.Zone), Place("r", "Lawn")]),
        ]);
        Assert.Equal("b2/r", list.First()?.Key);
        Assert.Equal("b2/r", list.Current("b1/gone")?.Key);
        Assert.Equal("b2/z", list.Current("b2/z")?.Key);
        Assert.Null(new PlaceList([]).First());
        // Only a zone and the place for all the lights: the first of them.
        var zones = new PlaceList([new BridgePlaces("b", "B", [Place("home", "All lights", GroupKind.Home), Place("z", "Beds", GroupKind.Zone)])]);
        Assert.Equal("b/home", zones.First()?.Key);
    }

    [Fact]
    public void APlaceThatPlaysOnABridgeThatListsNothingNowIsStillNamed()
    {
        var list = new PlaceList([new BridgePlaces("b1", "Upstairs", []), new BridgePlaces("b2", "Garden", [Place("r", "Office")])]);
        var playing = Place("r", "Office") with { BridgeId = "b1" };
        Assert.Equal("Office (Upstairs)", list.NameAlone(playing));
        Assert.Equal("Upstairs", list.NameAlone(Place("home", "All lights", GroupKind.Home) with { BridgeId = "b1" }));
    }
}

public class PlayingPlacesTests
{
    private static HueGroup Place(string id, params string[] lights) => new(id, id, GroupKind.Room, lights, $"g-{id}", "b1");

    private static HueLight Lamp(string id, bool on = true, double brightness = 30.0) =>
        new(id, id, $"d-{id}", true, true, true, 153, 500, on, brightness, 0.3, 0.3, null);

    [Fact]
    public void StoppingAPlaceDropsOnlyThatPlacesWaitingCommands()
    {
        var time = new VirtualScheduler();
        var dropped = new List<IReadOnlyList<string>>();
        var sent = new List<HueCommand>();
        var playing = new PlayingPlaces(time, (_, command) => sent.Add(command), (_, keys) => dropped.Add(keys));
        var office = Place("office", "a", "b");
        var hall = Place("hall", "c");
        Task<IReadOnlyList<HueLight>> Fetch() => Task.FromResult<IReadOnlyList<HueLight>>([Lamp("a"), Lamp("b", on: false), Lamp("c")]);
        var aurora = ShowCatalog.ById("aurora")!;
        _ = playing.StartIn(new PlayingPlaces.Start(office, aurora, new ShowTuning(), [Lamp("a"), Lamp("b")], Restore: true, Fetch));
        _ = playing.StartIn(new PlayingPlaces.Start(hall, aurora, new ShowTuning(), [Lamp("c")], Restore: true, Fetch));
        time.AdvanceBy(500);
        dropped.Clear();
        sent.Clear();

        Assert.True(playing.Stop(hall.Key, restore: true));
        Assert.Equal([hall.CommandKeys], dropped);
        // What goes out for the hall now is what puts its light back.
        Assert.Equal("c", Assert.Single(sent).Id);
        Assert.False(playing.Stop(hall.Key, restore: true));
        Assert.Equal(office.Key, Assert.Single(playing.Sessions).Place.Key);
    }

    [Fact]
    public void ALightOnItsWayBackKeepsItsRecordForTheShowThatStartsOnIt()
    {
        var records = new LightRecords();
        records.Take(["a"], [Lamp("a", brightness: 30.0)]);
        var back = records.Release(["a"]);
        Assert.False(records.IsHeld("a"));
        Assert.Empty(records.Missing(["a"]));

        // A show starts before the command went out: what the bridge would say now is not what the light was.
        records.Take(["a"], [Lamp("a", brightness: 99.0)]);
        Assert.Equal(30.0, records.Of("a")!.Brightness);
        records.Settled(back[^1]);
        Assert.True(records.IsHeld("a"));

        records.Release(["a"]);
        records.Settled(back[^1]);
        Assert.Null(records.Of("a"));
        Assert.Equal(["a"], records.Missing(["a"]));
    }

    [Fact]
    public async Task APlaceWaitingForItsBridgeGivesWayToTheNextStart()
    {
        var time = new VirtualScheduler();
        var playing = new PlayingPlaces(time);
        var slow = new TaskCompletionSource<IReadOnlyList<HueLight>>();
        var aurora = ShowCatalog.ById("aurora")!;
        var first = playing.StartIn(new PlayingPlaces.Start(Place("office", "a"), aurora, new ShowTuning(), [Lamp("a")], true, () => slow.Task));
        Assert.Equal("office", playing.WaitingPlace?.Id);

        var second = playing.StartIn(new PlayingPlaces.Start(Place("hall", "c"), aurora, new ShowTuning(), [Lamp("c")], true, () => Task.FromResult<IReadOnlyList<HueLight>>([Lamp("c")])));
        slow.SetResult([Lamp("a")]);
        time.RunCurrent();

        Assert.True(first.IsCompletedSuccessfully);
        Assert.True(second.IsCompletedSuccessfully);
        Assert.Null(await first);
        Assert.Equal("hall", (await second)?.Place.Id);
        Assert.Equal("hall", Assert.Single(playing.Sessions).Place.Id);
    }
}
