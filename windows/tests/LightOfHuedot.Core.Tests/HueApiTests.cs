namespace LightOfHuedot.Core.Tests;

/// <summary>Stands in for a bridge: records what was asked and answers from a function.</summary>
public sealed class FakeBridge(Func<FakeBridge.Call, HttpResponse> answer) : IHueTransport
{
    public sealed record Call(string Method, string Path, string? Body, IReadOnlyDictionary<string, string> Headers, int ReadTimeoutMs);

    public List<Call> Calls { get; } = [];

    public string Host { get; init; } = "bridge.test";

    public Task<HttpResponse> Request(
        string method,
        string path,
        string? body = null,
        IReadOnlyDictionary<string, string>? headers = null,
        int readTimeoutMs = HueTimeouts.DefaultReadMs,
        CancellationToken cancel = default)
    {
        var call = new Call(method, path, body, headers ?? new Dictionary<string, string>(), readTimeoutMs);
        Calls.Add(call);
        try
        {
            return Task.FromResult(answer(call));
        }
        catch (Exception error)
        {
            return Task.FromException<HttpResponse>(error);
        }
    }
}

public class HueApiTests
{
    private static readonly HttpResponse Empty = new(200, """{"errors":[],"data":[]}""");

    [Fact]
    public async Task ReadsCarryTheApplicationKey()
    {
        var bridge = new FakeBridge(_ => Empty);
        await new HueApi(bridge, "secret-key").FetchLights();

        var call = Assert.Single(bridge.Calls);
        Assert.Equal("GET", call.Method);
        Assert.Equal("/clip/v2/resource/light", call.Path);
        Assert.Equal("secret-key", call.Headers["hue-application-key"]);
        Assert.Null(call.Body);
        Assert.Equal(5_000, call.ReadTimeoutMs);
    }

    [Fact]
    public async Task GroupsComeFromRoomsZonesAndHome()
    {
        var bridge = new FakeBridge(_ => Empty);
        await new HueApi(bridge, "k").FetchGroups([]);
        Assert.Equal(
            ["/clip/v2/resource/room", "/clip/v2/resource/zone", "/clip/v2/resource/bridge_home"],
            bridge.Calls.Select(call => call.Path));
    }

    [Fact]
    public async Task CommandsArePutToTheirResource()
    {
        var bridge = new FakeBridge(_ => Empty);
        var command = new HueCommand(HueCommand.GroupedLight, "g-1", new JsonMap { ["on"] = new JsonMap { ["on"] = false } });
        await new HueApi(bridge, "k").Put(command);

        var call = Assert.Single(bridge.Calls);
        Assert.Equal("PUT", call.Method);
        Assert.Equal("/clip/v2/resource/grouped_light/g-1", call.Path);
        Assert.Equal("""{"on":{"on":false}}""", call.Body);
        Assert.Equal("k", call.Headers["hue-application-key"]);
        // A command that is not answered soon is given up on, so the show does not fall behind.
        Assert.Equal(3_000, call.ReadTimeoutMs);
    }

    [Fact]
    public async Task PairingNeedsNoKeyAndIntroducesTheApp()
    {
        var bridge = new FakeBridge(_ => new HttpResponse(200, """[{"success":{"username":"new-key"}}]"""));
        Assert.Equal("new-key", await new HueApi(bridge).CreateAppKey());

        var call = Assert.Single(bridge.Calls);
        Assert.Equal("POST", call.Method);
        Assert.Equal("/api", call.Path);
        Assert.Equal("""{"devicetype":"light_of_dot#windows"}""", call.Body);
        Assert.Empty(call.Headers);
    }

    [Fact]
    public async Task PairingReportsTheUnpressedButton()
    {
        var bridge = new FakeBridge(_ =>
            new HttpResponse(200, """[{"error":{"type":101,"address":"","description":"link button not pressed"}}]"""));
        await Assert.ThrowsAsync<HueException.LinkButtonNotPressed>(() => new HueApi(bridge).CreateAppKey());
    }

    [Fact]
    public async Task TheBridgeSaysWhoItIsWithoutAKey()
    {
        var bridge = new FakeBridge(_ => new HttpResponse(200, """{"name":"Hue Bridge","bridgeid":"001788FFFE1A2B3C","modelid":"BSB002"}"""));
        var config = await new HueApi(bridge).FetchConfig();

        Assert.Equal("001788fffe1a2b3c", config.BridgeId);
        var call = Assert.Single(bridge.Calls);
        Assert.Equal("/api/0/config", call.Path);
        Assert.Empty(call.Headers);
    }

    [Fact]
    public async Task StatusCodesBecomeTheRightErrors()
    {
        static async Task<HueException> ErrorFor(int status, string body = "")
        {
            return await Assert.ThrowsAnyAsync<HueException>(
                () => new HueApi(new FakeBridge(_ => new HttpResponse(status, body)), "k").FetchLights());
        }

        Assert.IsType<HueException.Unauthorized>(await ErrorFor(401));
        Assert.IsType<HueException.Unauthorized>(await ErrorFor(403));
        Assert.IsType<HueException.RateLimited>(await ErrorFor(429));
        Assert.IsType<HueException.RateLimited>(await ErrorFor(503));

        var other = Assert.IsType<HueException.Api>(await ErrorFor(404, """{"errors":[{"description":"Not Found"}],"data":[]}"""));
        Assert.Equal(404, other.Status);
        Assert.Equal("Not Found", other.Message);

        var silent = Assert.IsType<HueException.Api>(await ErrorFor(500));
        Assert.Equal("The Hue Bridge answered with an unexpected status (500).", silent.Message);
    }

    [Fact]
    public async Task AMissingHomeGroupIsNotFatal()
    {
        var bridge = new FakeBridge(call => call.Path.EndsWith("bridge_home", StringComparison.Ordinal) ? new HttpResponse(404, "") : Empty);
        Assert.Empty(await new HueApi(bridge, "k").FetchGroups([]));
    }
}

public class BridgeTrustTests
{
    private static readonly byte[] Certificate = [0x30, 0x82, 0x01, 0x0A, 0x02, 0x82];
    private static readonly byte[] Another = [0x30, 0x82, 0x01, 0x0B, 0x02, 0x82];

    [Fact]
    public void TheFingerprintIsTheSha256AsLowercaseHex()
    {
        Assert.Equal(
            "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad",
            BridgeTrust.FingerprintOf("abc"u8.ToArray()));
    }

    [Fact]
    public void WhilePairingWhateverIsPresentedIsRecorded()
    {
        var trust = new BridgeTrust(expectedFingerprint: null);
        Assert.Null(trust.SeenFingerprint);
        Assert.True(trust.Accepts(Certificate));
        Assert.Equal(BridgeTrust.FingerprintOf(Certificate), trust.SeenFingerprint);
        Assert.False(trust.Mismatch);
    }

    [Fact]
    public void AfterPairingOnlyThePinnedCertificateIsAccepted()
    {
        var pinned = BridgeTrust.FingerprintOf(Certificate);
        var trust = new BridgeTrust(pinned.ToUpperInvariant());

        Assert.True(trust.Accepts(Certificate));
        Assert.False(trust.Mismatch);

        Assert.False(trust.Accepts(Another));
        Assert.True(trust.Mismatch);
        Assert.Equal(BridgeTrust.FingerprintOf(Another), trust.SeenFingerprint);

        // The right certificate again clears it.
        Assert.True(trust.Accepts(Certificate));
        Assert.False(trust.Mismatch);
    }

    [Fact]
    public void NoCertificateAtAllIsRefused()
    {
        Assert.False(new BridgeTrust(null).Accepts(null));
        Assert.False(new BridgeTrust(null).Accepts([]));
    }
}
