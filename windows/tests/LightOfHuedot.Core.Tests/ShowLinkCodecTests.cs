using System.IO.Compression;
using System.Text;
using System.Text.Json;

namespace LightOfHuedot.Core.Tests;

/// <summary>
/// The show-link format of spec/show-link.md, checked against the vectors every app shares
/// (spec/show-link-vectors.json, read from its place in the repository).
/// </summary>
public class ShowLinkCodecTests
{
    private const double Tolerance = 0.0005;

    private static readonly JsonDocument Vectors = JsonDocument.Parse(Repo.Read("spec", "show-link-vectors.json"));

    private static IEnumerable<JsonElement> Cases(string name) => Vectors.RootElement.GetProperty(name).EnumerateArray();

    private static string Text(JsonElement element, string name) => element.GetProperty(name).GetString()!;

    private static void AssertShow(JsonElement expected, SharedShow actual, string what)
    {
        Assert.True(Text(expected, "name") == actual.Name, $"{what}: the name was “{actual.Name}”");
        var steps = expected.GetProperty("steps");
        Assert.True(steps.GetArrayLength() == actual.Steps.Count, $"{what}: {actual.Steps.Count} steps");
        var index = 0;
        foreach (var step in steps.EnumerateArray())
        {
            var got = actual.Steps[index++];
            Assert.True(Math.Abs(step.GetProperty("durationMs").GetDouble() - got.DurationMs) <= Tolerance, $"{what}: step {index} lasts {got.DurationMs}");
            Assert.True(Math.Abs(step.GetProperty("fadeMs").GetDouble() - got.FadeMs) <= Tolerance, $"{what}: step {index} fades {got.FadeMs}");
            var colours = step.GetProperty("colors");
            Assert.True(colours.GetArrayLength() == got.Colors.Count, $"{what}: step {index} has {got.Colors.Count} colours");
            var at = 0;
            foreach (var colour in colours.EnumerateArray())
            {
                var mine = got.Colors[at++];
                Assert.True(Math.Abs(colour.GetProperty("h").GetDouble() - mine.Hue) <= Tolerance, $"{what}: step {index} colour {at} hue {mine.Hue}");
                Assert.True(Math.Abs(colour.GetProperty("s").GetDouble() - mine.Saturation) <= Tolerance, $"{what}: step {index} colour {at} saturation {mine.Saturation}");
                Assert.True(Math.Abs(colour.GetProperty("b").GetDouble() - mine.Brightness) <= Tolerance, $"{what}: step {index} colour {at} brightness {mine.Brightness}");
            }
        }
    }

    [Fact]
    public void TheFileIsTheOneTheContractDescribes()
    {
        var root = Vectors.RootElement;
        Assert.Equal(ShowLinkCodec.WebPrefix, Text(root, "webPrefix"));
        Assert.Equal(ShowLinkCodec.AppPrefix, Text(root, "appPrefix"));
        var limits = root.GetProperty("limits");
        Assert.Equal(ShowLinkCodec.MaxTokenCharacters, limits.GetProperty("tokenCharacters").GetInt32());
        Assert.Equal(ShowLinkCodec.MaxJsonBytes, limits.GetProperty("jsonBytes").GetInt32());
        Assert.Equal(CustomShow.MaxSteps, limits.GetProperty("steps").GetInt32());
        Assert.Equal(CustomShow.MaxColors, limits.GetProperty("colours").GetInt32());
        Assert.Equal(CustomShow.MaxNameLength, limits.GetProperty("nameCharacters").GetInt32());
        Assert.Equal(CustomShow.MinDurationMs, limits.GetProperty("minMs").GetDouble());
        Assert.Equal(CustomShow.MaxDurationMs, limits.GetProperty("maxMs").GetDouble());
        Assert.True(Cases("decode").Count() >= 4);
        Assert.True(Cases("clean").Count() >= 6);
        Assert.True(Cases("refuse").Count() >= 11);
        Assert.True(Cases("find").Count() >= 3);
    }

    [Fact]
    public void EveryTokenDecodesToItsShowFromAnyOfItsThreeForms()
    {
        foreach (var vector in Cases("decode"))
        {
            var what = Text(vector, "what");
            var show = vector.GetProperty("show");
            AssertShow(show, ShowLinkCodec.Decode(Text(vector, "token")), what);
            AssertShow(show, ShowLinkCodec.Decode(Text(vector, "web")), what + " (web link)");
            AssertShow(show, ShowLinkCodec.Decode(Text(vector, "app")), what + " (app link)");
            Assert.Equal(ShowLinkCodec.WebPrefix + Text(vector, "token"), Text(vector, "web"));
            Assert.Equal(ShowLinkCodec.AppPrefix + Text(vector, "token"), Text(vector, "app"));
        }
    }

    [Fact]
    public void WhatAStrangerWroteIsCleanedAsTheContractSays()
    {
        foreach (var vector in Cases("clean"))
        {
            AssertShow(vector.GetProperty("show"), ShowLinkCodec.Decode(Text(vector, "token")), Text(vector, "what"));
        }
    }

    [Fact]
    public void WhatHoldsNoShowIsRefused()
    {
        foreach (var vector in Cases("refuse"))
        {
            var text = Text(vector, "text");
            var refused = Record.Exception(() => ShowLinkCodec.Decode(text));
            Assert.True(refused is ShowLinkRefused, $"{Text(vector, "what")}: {refused?.GetType().Name ?? "it was accepted"}");
        }
        Assert.Throws<ShowLinkRefused>(() => ShowLinkCodec.Decode(null));
    }

    [Fact]
    public void TheTokenIsFoundInsideWhateverSurroundsIt()
    {
        foreach (var vector in Cases("find"))
        {
            Assert.Equal(Text(vector, "token"), ShowLinkCodec.TokenOf(Text(vector, "text")));
            Assert.True(ShowLinkCodec.LooksLikeLink(Text(vector, "text")));
        }
        Assert.False(ShowLinkCodec.LooksLikeLink("hello there"));
        Assert.False(ShowLinkCodec.LooksLikeLink(null));
        Assert.False(ShowLinkCodec.LooksLikeLink("lightofhuedot://show/aurora"));
    }

    /// <summary>What this app writes, it and every other app reads back as the same show.</summary>
    [Fact]
    public void AShowComesBackFromItsOwnLink()
    {
        foreach (var vector in Cases("decode"))
        {
            var show = ShowLinkCodec.Decode(Text(vector, "token")).ToCustomShow("custom-test");
            var token = ShowLinkCodec.Encode(show);
            Assert.Matches("^1[A-Za-z0-9_-]+$", token);
            AssertShow(vector.GetProperty("show"), ShowLinkCodec.Decode(token), Text(vector, "what") + " (written again)");
            Assert.Equal(ShowLinkCodec.WebPrefix + token, ShowLinkCodec.WebLink(show));
            Assert.Equal(ShowLinkCodec.AppPrefix + token, ShowLinkCodec.AppLink(show));
            Assert.True(ShowLinkCodec.WebLink(show).Length < 2_000 || show.Steps.Count > 12, Text(vector, "what"));
        }
    }

    [Fact]
    public void TheJsonInsideALinkIsCompactWithShortNumbers()
    {
        var show = new CustomShow(
            "custom-a",
            "Evening “glow”",
            [
                new TimelineStep(4_000.0, 1_500.0, [new StepColor(0.08, 0.85, 1.0), new StepColor(1.0 / 3.0, 0.5, 0.25)]),
                new TimelineStep(300.0, 0.0, [new StepColor(0.0, 0.0, 0.0)]),
            ]);
        Assert.Equal(
            "{\"n\":\"Evening “glow”\",\"s\":[[4000,1500,[[0.08,0.85,1],[0.333,0.5,0.25]]],[300,0,[[0,0,0]]]]}",
            ShowLinkCodec.CompactJson(show));

        Assert.Equal("0", ShowLinkCodec.Short(0.0));
        Assert.Equal("1", ShowLinkCodec.Short(1.0));
        Assert.Equal("0.5", ShowLinkCodec.Short(0.5));
        Assert.Equal("0.333", ShowLinkCodec.Short(1.0 / 3.0));
        Assert.Equal("0.667", ShowLinkCodec.Short(2.0 / 3.0));
        Assert.Equal("1500", ShowLinkCodec.Short(1_500.0));
        Assert.Equal("0", ShowLinkCodec.Short(0.0004));
        Assert.Equal("0", ShowLinkCodec.Short(-0.0001));
    }

    [Fact]
    public void TheMessageThatGoesWithALinkNamesTheShow()
    {
        var show = ShowLinkCodec.Decode(Text(Cases("decode").First(), "token")).ToCustomShow("custom-test");
        var lines = ShowLinkCodec.ShareText(show).Split('\n');
        Assert.Equal(2, lines.Length);
        Assert.Equal($"“{show.Name}”, a light show for Light of Huedot", lines[0]);
        Assert.Equal(ShowLinkCodec.WebLink(show), lines[1]);
        // The link is what a reader must find again in the message.
        Assert.Equal(ShowLinkCodec.Encode(show), ShowLinkCodec.TokenOf(ShowLinkCodec.ShareText(show)));
    }

    private static string TokenFor(string json)
    {
        using var packed = new MemoryStream();
        using (var deflate = new DeflateStream(packed, CompressionLevel.SmallestSize, leaveOpen: true))
        {
            deflate.Write(Encoding.UTF8.GetBytes(json));
        }
        return "1" + Convert.ToBase64String(packed.ToArray()).TrimEnd('=').Replace('+', '-').Replace('/', '_');
    }

    [Fact]
    public void NumbersThatAreNotNumbersAreSkippedNotTrusted()
    {
        // A step whose times are texts or truths is no step; a colour with a part missing is no colour.
        var shared = ShowLinkCodec.Decode(TokenFor(
            """{"n":"  Odd  ","s":[["1000",0,[[0.1,1,1]]],[true,0,[[0.1,1,1]]],[1000,0,[[0.2,1],[0.3,1,1],"x"]],[1000,0,"x"],7]}"""));
        Assert.Equal("Odd", shared.Name);
        var step = Assert.Single(shared.Steps);
        Assert.Equal(new StepColor(0.3, 1.0, 1.0), Assert.Single(step.Colors));

        // A number too large to be one is not read as infinity.
        Assert.Throws<ShowLinkRefused>(() => ShowLinkCodec.Decode(TokenFor("""{"n":"Big","s":[[1e999,0,[[0.1,1,1]]]]}""")));
        // A name that is not a text is an empty name.
        Assert.Equal("", ShowLinkCodec.Decode(TokenFor("""{"n":12,"s":[[1000,0,[[0.1,1,1]]]]}""")).Name);
    }

    [Fact]
    public void ANameIsCutByCharactersNotByHalves()
    {
        var name = string.Concat(Enumerable.Repeat("🌙", 40));
        var shared = ShowLinkCodec.Decode(TokenFor($$"""{"n":"{{name}}","s":[[1000,0,[[0.1,1,1]]]]}"""));
        Assert.Equal(string.Concat(Enumerable.Repeat("🌙", 30)), shared.Name);
    }

    [Fact]
    public void ALinkLongerThanTheLimitIsRefusedBeforeItIsOpened()
    {
        var token = "1" + new string('A', ShowLinkCodec.MaxTokenCharacters);
        Assert.Throws<ShowLinkRefused>(() => ShowLinkCodec.Decode(token));
    }

    [Fact]
    public void AnImportedShowIsAnOrdinaryShowOfTheUsers()
    {
        var shared = ShowLinkCodec.Decode(Text(Cases("decode").First(), "token"));
        var show = shared.ToCustomShow(CustomShow.NewId());
        Assert.StartsWith(CustomShow.IdPrefix, show.Id);
        Assert.Equal(shared.Name, show.Name);
        Assert.Equal(shared.Steps.Count, show.Steps.Count);
        Assert.True(show.HasSameContentAs(shared.ToCustomShow("custom-other")));
        Assert.Equal(PatternKind.Timeline, show.ToConfig().Pattern);
    }
}
