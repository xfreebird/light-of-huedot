namespace LightOfHuedot.Core.Tests;

public class HueJsonTests
{
    private const string LightsJson = """
        {"errors":[],"data":[
          {"id":"l-colour","owner":{"rid":"d1","rtype":"device"},"metadata":{"name":"Sofa"},
           "on":{"on":true},"dimming":{"brightness":80.5},
           "color_temperature":{"mirek":null,"mirek_valid":false,"mirek_schema":{"mirek_minimum":153,"mirek_maximum":500}},
           "color":{"xy":{"x":0.4,"y":0.3}}},
          {"id":"l-white","owner":{"rid":"d2","rtype":"device"},"metadata":{"name":"desk"},
           "on":{"on":false},"dimming":{"brightness":0.0},
           "color_temperature":{"mirek":366,"mirek_valid":true,"mirek_schema":{"mirek_minimum":153,"mirek_maximum":454}}},
          {"id":"l-dim","owner":{"rid":"d3","rtype":"device"},"metadata":{"name":"Attic"},
           "on":{"on":true},"dimming":{"brightness":40.0}},
          {"id":"l-plug","owner":{"rid":"d4","rtype":"device"},"metadata":{"name":"Plug"},
           "on":{"on":true}}
        ]}
        """;

    private const string RoomsJson = """
        {"errors":[],"data":[
          {"id":"r1","metadata":{"name":"living room"},
           "children":[{"rid":"d1","rtype":"device"},{"rid":"d2","rtype":"device"}],
           "services":[{"rid":"g-r1","rtype":"grouped_light"}]},
          {"id":"r2","metadata":{"name":"Attic"},
           "children":[{"rid":"d3","rtype":"device"}],
           "services":[{"rid":"g-r2","rtype":"grouped_light"}]},
          {"id":"r3","metadata":{"name":"Garage"},
           "children":[{"rid":"d4","rtype":"device"}],
           "services":[{"rid":"g-r3","rtype":"grouped_light"}]}
        ]}
        """;

    private const string ZonesJson = """
        {"errors":[],"data":[
          {"id":"z1","metadata":{"name":"Downstairs"},
           "children":[{"rid":"l-colour","rtype":"light"},{"rid":"l-plug","rtype":"light"}],
           "services":[{"rid":"g-z1","rtype":"grouped_light"}]}
        ]}
        """;

    private const string HomeJson = """
        {"errors":[],"data":[{"id":"h","children":[],"services":[
          {"rid":"x","rtype":"entertainment"},{"rid":"g-home","rtype":"grouped_light"}]}]}
        """;

    [Fact]
    public void LightsAreReadWithWhatTheyCanDo()
    {
        var lights = HueJson.ParseLights(LightsJson).ToDictionary(light => light.Id);
        Assert.Equal(new[] { "l-colour", "l-white", "l-dim", "l-plug" }.Order(), lights.Keys.Order());

        var colour = lights["l-colour"];
        Assert.Equal("Sofa", colour.Name);
        Assert.Equal("d1", colour.DeviceId);
        Assert.True(colour.SupportsDimming && colour.SupportsColor && colour.SupportsColorTemperature);
        Assert.True(colour.IsOn);
        Assert.Equal(80.5, colour.Brightness);
        Assert.Equal(0.4, colour.X);
        Assert.Equal(0.3, colour.Y);
        Assert.Null(colour.Mirek);

        var white = lights["l-white"];
        Assert.False(white.SupportsColor);
        Assert.True(white.SupportsColorTemperature);
        Assert.False(white.IsOn);
        Assert.Equal(366, white.Mirek);
        Assert.Equal(153, white.MirekMin);
        Assert.Equal(454, white.MirekMax);
        Assert.Null(white.X);

        var dim = lights["l-dim"];
        Assert.True(dim.SupportsDimming);
        Assert.False(dim.SupportsColor || dim.SupportsColorTemperature);
        Assert.Equal(153, dim.MirekMin);
        Assert.Equal(500, dim.MirekMax);

        Assert.False(lights["l-plug"].SupportsDimming);
    }

    [Fact]
    public void GroupsAreHomeThenRoomsThenZonesAndNeverContainPlugs()
    {
        var lights = HueJson.ParseLights(LightsJson);
        var groups = HueJson.BuildGroups(lights, RoomsJson, ZonesJson, HomeJson);

        Assert.Equal(["home", "r2", "r1", "z1"], groups.Select(group => group.Id));
        Assert.Equal([GroupKind.Home, GroupKind.Room, GroupKind.Room, GroupKind.Zone], groups.Select(group => group.Kind));

        var home = groups[0];
        Assert.Equal("All lights", home.Name);
        // A–Z without regard to case: Attic, desk, Sofa.
        Assert.Equal(["l-dim", "l-white", "l-colour"], home.LightIds);
        Assert.Equal("g-home", home.GroupedLightId);

        var living = groups[2];
        Assert.Equal("living room", living.Name);
        Assert.Equal(["l-white", "l-colour"], living.LightIds);
        Assert.Equal("g-r1", living.GroupedLightId);

        Assert.Equal(["l-dim"], groups[1].LightIds);
        Assert.Equal(["l-colour"], groups[3].LightIds);
        Assert.Equal("g-z1", groups[3].GroupedLightId);
    }

    [Fact]
    public void AllLightsStillWorksWithoutAHomeGroup()
    {
        var groups = HueJson.BuildGroups(HueJson.ParseLights(LightsJson), RoomsJson, ZonesJson, null);
        Assert.Equal("home", groups[0].Id);
        Assert.Null(groups[0].GroupedLightId);
    }

    [Fact]
    public void ABridgeWithoutDimmableLightsHasNoGroups()
    {
        const string onlyPlug = """{"data":[{"id":"l-plug","owner":{"rid":"d4","rtype":"device"},"metadata":{"name":"Plug"},"on":{"on":true}}]}""";
        Assert.Empty(HueJson.BuildGroups(HueJson.ParseLights(onlyPlug), RoomsJson, ZonesJson, HomeJson));
    }

    [Fact]
    public void PairingWaitsForTheButtonThenReturnsTheKey()
    {
        Assert.Throws<HueException.LinkButtonNotPressed>(() =>
            HueJson.ParsePairing("""[{"error":{"type":101,"address":"","description":"link button not pressed"}}]"""));
        Assert.Equal("abc123", HueJson.ParsePairing("""[{"success":{"username":"abc123","clientkey":"0011"}}]"""));
    }

    [Fact]
    public void OtherPairingAnswersAreErrors()
    {
        var refused = Assert.Throws<HueException.Api>(() =>
            HueJson.ParsePairing("""[{"error":{"type":7,"address":"/devicetype","description":"invalid value"}}]"""));
        Assert.Equal(7, refused.Status);
        Assert.Equal("invalid value", refused.Message);

        Assert.Throws<HueException.Api>(() => HueJson.ParsePairing("not json"));
        Assert.Throws<HueException.Api>(() => HueJson.ParsePairing("[]"));
    }

    [Fact]
    public void BridgeConfigIsReadAndTheIdLowercased()
    {
        var config = HueJson.ParseConfig(
            """
            {"name":"Hue Bridge","datastoreversion":"199","swversion":"1978827000","apiversion":"1.78.0",
             "mac":"00:17:88:1a:2b:3c","bridgeid":"001788FFFE1A2B3C","factorynew":false,
             "replacesbridgeid":null,"modelid":"BSB002","starterkitid":""}
            """);
        Assert.Equal("Hue Bridge", config.Name);
        Assert.Equal("001788fffe1a2b3c", config.BridgeId);
        Assert.Equal("BSB002", config.ModelId);
        Assert.Equal("1.78.0", config.ApiVersion);
        Assert.Equal("1978827000", config.SwVersion);
    }

    [Fact]
    public void SomethingThatIsNotABridgeIsRejected()
    {
        Assert.Throws<HueException.Api>(() => HueJson.ParseConfig("""{"hello":"world"}"""));
        Assert.Throws<HueException.Api>(() => HueJson.ParseConfig("<html></html>"));
        Assert.Throws<HueException.Api>(() => HueJson.ParseConfig("[1,2]"));
    }

    [Fact]
    public void TheLookupServiceAnswerIsRead()
    {
        var found = HueJson.ParseCloudDiscovery(
            """[{"id":"001788FFFE1A2B3C","internalipaddress":"192.168.1.20","port":443},{"id":"broken"}]""");
        Assert.Equal([("001788fffe1a2b3c", "192.168.1.20")], found);
    }

    [Fact]
    public void ErrorTextIsTakenFromAnAnswer()
    {
        Assert.Equal(
            "device (light) is \"soft off\"",
            HueJson.ErrorDescription("""{"errors":[{"description":"device (light) is \"soft off\""}],"data":[]}"""));
        Assert.Null(HueJson.ErrorDescription("""{"errors":[],"data":[]}"""));
        Assert.Null(HueJson.ErrorDescription("oops"));
    }

    [Fact]
    public void CommandBodiesAreWrittenAsCompactJson()
    {
        var body = new JsonMap
        {
            ["on"] = new JsonMap { ["on"] = true },
            ["dimming"] = new JsonMap { ["brightness"] = 55.5 },
            ["color"] = new JsonMap { ["xy"] = new JsonMap { ["x"] = 0.3127, ["y"] = 0.329 } },
            ["dynamics"] = new JsonMap { ["duration"] = 400 },
        };
        Assert.Equal(
            """{"on":{"on":true},"dimming":{"brightness":55.5},"color":{"xy":{"x":0.3127,"y":0.329}},"dynamics":{"duration":400}}""",
            HueJson.Encode(body));
        Assert.Equal("""{"devicetype":"light_of_dot#windows"}""", HueJson.Encode(new JsonMap { ["devicetype"] = "light_of_dot#windows" }));
        Assert.Equal(
            """{"a":[1,"two",null,false],"b":100.0}""",
            HueJson.Encode(new JsonMap { ["a"] = new List<object?> { 1, "two", null, false }, ["b"] = 100.0 }));
    }

    [Fact]
    public void NumbersAndTextsAreWrittenSoThatEveryReaderTakesThem()
    {
        Assert.Equal("100.0", HueJson.Encode(100.0));
        Assert.Equal("0.25", HueJson.Encode(0.25));
        Assert.Equal("0.0001", HueJson.Encode(0.0001));
        Assert.Equal("0.00000012", HueJson.Encode(0.00000012));
        Assert.Equal("-3", HueJson.Encode(-3));
        Assert.Equal("\"a\\\"b\\\\c\\n\\u0001é\"", HueJson.Encode("a\"b\\c\n\u0001é"));
        Assert.Throws<ArgumentException>(() => HueJson.Encode(double.NaN));
    }
}
