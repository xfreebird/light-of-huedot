namespace LightOfHuedot.Core.Tests;

public class HueShowOutputTests
{
    private static readonly HueLight ColourLight = new(
        Id: "c", Name: "Colour", DeviceId: "d1",
        SupportsDimming: true, SupportsColor: true, SupportsColorTemperature: true);

    private static readonly HueLight WhiteLight = new(
        Id: "w", Name: "White", DeviceId: "d2",
        SupportsDimming: true, SupportsColor: false, SupportsColorTemperature: true,
        MirekMin: 153, MirekMax: 454);

    private static readonly HueLight DimLight = new(
        Id: "d", Name: "Dim", DeviceId: "d3",
        SupportsDimming: true, SupportsColor: false, SupportsColorTemperature: false);

    private static readonly Rgb Red = new(1.0, 0.0, 0.0);
    private static readonly XyPoint RedXy = DotColor.ToXy(Red);

    private static RenderedFrame Dot(int index, Rgb color, double brightness, double transitionMs = 400.0) => new()
    {
        Dots = new OrderedDictionary<int, DotCommand> { [index] = new DotCommand(new DotState(color, brightness), transitionMs) },
    };

    private static RenderedFrame EveryDot(Rgb color, double brightness, double transitionMs = 400.0) => new()
    {
        All = new DotCommand(new DotState(color, brightness), transitionMs),
    };

    private static JsonMap Xy(double x, double y) => new() { ["xy"] = new JsonMap { ["x"] = x, ["y"] = y } };

    private static string Json(object? value) => HueJson.Encode(value);

    [Fact]
    public void TheFirstCommandIsCompleteAndARepeatSendsNothing()
    {
        var sent = new List<HueCommand>();
        var output = new HueShowOutput([ColourLight], null, sent.Add);

        Assert.Equal(1, output.Apply(Dot(0, Red, 0.5)));
        var first = Assert.Single(sent);
        Assert.Equal("light/c", first.Key);
        Assert.Equal(
            Json(new JsonMap
            {
                ["on"] = new JsonMap { ["on"] = true },
                ["dimming"] = new JsonMap { ["brightness"] = 50.0 },
                ["color"] = Xy(RedXy.X, RedXy.Y),
                ["dynamics"] = new JsonMap { ["duration"] = 400 },
            }),
            Json(first.Body));

        Assert.Equal(0, output.Apply(Dot(0, Red, 0.5)));
        Assert.Single(sent);
    }

    [Fact]
    public void OnlyWhatChangedIsSent()
    {
        var sent = new List<HueCommand>();
        var output = new HueShowOutput([ColourLight], null, sent.Add);
        output.Apply(Dot(0, Red, 0.5));

        output.Apply(Dot(0, Red, 0.8, transitionMs: 250.4));
        Assert.Equal("""{"dimming":{"brightness":80.0},"dynamics":{"duration":250}}""", Json(sent[1].Body));

        output.Apply(Dot(0, new Rgb(0.0, 0.0, 1.0), 0.8));
        Assert.Equal(["color", "dynamics"], sent[2].Body.Keys);

        // Changes too small to see are not worth a command.
        Assert.Equal(0, output.Apply(Dot(0, new Rgb(0.0, 0.0, 1.0), 0.803)));
    }

    [Fact]
    public void ZeroBrightnessSwitchesOffAndComingBackSendsEverythingAgain()
    {
        var sent = new List<HueCommand>();
        var output = new HueShowOutput([ColourLight], null, sent.Add);
        output.Apply(Dot(0, Red, 0.5));

        output.Apply(Dot(0, Red, 0.0));
        Assert.Equal("""{"on":{"on":false},"dynamics":{"duration":400}}""", Json(sent[1].Body));
        Assert.Equal(0, output.Apply(Dot(0, Red, 0.0)));

        output.Apply(Dot(0, Red, 0.5));
        Assert.Equal(["on", "dimming", "color", "dynamics"], sent[2].Body.Keys);
        Assert.Equal("""{"on":true}""", Json(sent[2].Body["on"]));
    }

    [Fact]
    public void WhiteOnlyLampsGetAColourTemperatureAndPlainDimmersJustBrightness()
    {
        var sent = new List<HueCommand>();
        var output = new HueShowOutput([WhiteLight, DimLight], null, sent.Add);

        output.Apply(Dot(0, Red, 1.0));
        Assert.Equal(
            """{"on":{"on":true},"dimming":{"brightness":100.0},"color_temperature":{"mirek":454},"dynamics":{"duration":400}}""",
            Json(sent[0].Body));

        output.Apply(Dot(1, Red, 1.0));
        Assert.Equal(["on", "dimming", "dynamics"], sent[1].Body.Keys);
    }

    [Fact]
    public void ARoomWideFrameIsOneGroupCommandWhenTheRoomHasOne()
    {
        var sent = new List<HueCommand>();
        var output = new HueShowOutput([ColourLight, WhiteLight], "g", sent.Add);

        Assert.Equal(1, output.Apply(EveryDot(Red, 0.5, transitionMs: 900.0)));
        var first = Assert.Single(sent);
        Assert.True(first.IsGroup);
        Assert.Equal("grouped_light/g", first.Key);
        Assert.Equal(
            Json(new JsonMap
            {
                ["on"] = new JsonMap { ["on"] = true },
                ["dimming"] = new JsonMap { ["brightness"] = 50.0 },
                ["color"] = Xy(RedXy.X, RedXy.Y),
                ["dynamics"] = new JsonMap { ["duration"] = 900 },
            }),
            Json(first.Body));

        // Everything is known to be on now, so the next room command does not repeat it.
        output.Apply(EveryDot(Red, 0.9));
        Assert.False(sent[1].Body.ContainsKey("on"));

        // The colour light already has this state; the white one still needs its colour temperature.
        Assert.Equal(0, output.Apply(Dot(0, Red, 0.9)));
        output.Apply(Dot(1, Red, 0.9));
        Assert.Equal("""{"color_temperature":{"mirek":454},"dynamics":{"duration":400}}""", Json(sent[2].Body));
    }

    [Fact]
    public void WithoutAGroupARoomWideFrameGoesToEachLight()
    {
        var sent = new List<HueCommand>();
        var output = new HueShowOutput([ColourLight, WhiteLight, DimLight], null, sent.Add);
        Assert.Equal(3, output.Apply(EveryDot(Red, 0.5)));
        Assert.Equal(["light/c", "light/w", "light/d"], sent.Select(command => command.Key));

        var single = new List<HueCommand>();
        var alone = new HueShowOutput([ColourLight], "g", single.Add);
        Assert.Equal(1, alone.Apply(EveryDot(Red, 0.5)));
        Assert.Equal("light/c", Assert.Single(single).Key);
    }

    [Fact]
    public void AFailedCommandMakesTheNextOneCompleteAgain()
    {
        var sent = new List<HueCommand>();
        var output = new HueShowOutput([ColourLight], null, sent.Add);
        output.Apply(Dot(0, Red, 0.5));

        output.Forget(sent[0]);
        Assert.Equal(1, output.Apply(Dot(0, Red, 0.5)));
        Assert.Equal(["on", "dimming", "color", "dynamics"], sent[1].Body.Keys);
    }

    [Fact]
    public void DotsWithoutALightAreIgnored()
    {
        var sent = new List<HueCommand>();
        var output = new HueShowOutput([ColourLight], null, sent.Add);
        Assert.Equal(0, output.Apply(Dot(3, Red, 0.5)));
        Assert.Empty(sent);
    }

    [Fact]
    public void BrightnessBecomesAPercentageBetweenOneAndAHundred()
    {
        Assert.Equal(1.0, HueShowOutput.Percent(0.004));
        Assert.Equal(33.3, HueShowOutput.Percent(0.3333));
        Assert.Equal(100.0, HueShowOutput.Percent(1.0));
        Assert.Equal(100.0, HueShowOutput.Percent(1.7));
    }

    [Fact]
    public void RestoringPutsALightBackAsItWas()
    {
        var wasOff = ColourLight with { IsOn = false, Brightness = 40.0, X = 0.4, Y = 0.3 };
        Assert.Equal("""{"on":{"on":false}}""", Json(HueShowOutput.RestoreCommand(wasOff).Body));

        // Putting it back is two commands that are not folded into one: its colour and brightness, and only
        // then the switching off.
        var back = HueShowOutput.RestoreCommands(wasOff);
        Assert.Equal(
            ["""{"dimming":{"brightness":40.0},"color":{"xy":{"x":0.4,"y":0.3}}}""", """{"on":{"on":false}}"""],
            back.Select(command => Json(command.Body)));
        Assert.Equal(["light/" + wasOff.Id, "light/" + wasOff.Id + "#off"], back.Select(command => command.Key));
        Assert.Null(back[0].MergedWith(back[0]).Lane);
        Assert.Equal("""{"dimming":{"brightness":40.0},"color":{"xy":{"x":0.4,"y":0.3}}}""", Json(HueShowOutput.StateCommand(wasOff)!.Body));

        var wasColour = ColourLight with { IsOn = true, Brightness = 40.0, X = 0.4, Y = 0.3, Mirek = null };
        Assert.Equal(
            """{"on":{"on":true},"dimming":{"brightness":40.0},"color":{"xy":{"x":0.4,"y":0.3}},"dynamics":{"duration":400}}""",
            Json(HueShowOutput.RestoreCommand(wasColour).Body));

        var wasWhite = ColourLight with { IsOn = true, Brightness = 75.0, X = 0.45, Y = 0.41, Mirek = 366 };
        Assert.Equal(
            """{"on":{"on":true},"dimming":{"brightness":75.0},"color_temperature":{"mirek":366},"dynamics":{"duration":400}}""",
            Json(HueShowOutput.RestoreCommand(wasWhite).Body));
    }
}
