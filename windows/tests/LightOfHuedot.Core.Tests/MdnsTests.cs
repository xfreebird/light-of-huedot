using System.Text;

namespace LightOfHuedot.Core.Tests;

/// <summary>Builds the packets a bridge sends, so reading them can be tested without a network.</summary>
internal sealed class DnsPacket
{
    private readonly List<byte> _bytes = [0, 0, 0x84, 0, 0, 0, 0, 0, 0, 0, 0, 0];
    private int _answers;

    public static byte[] Name(string name)
    {
        var bytes = new List<byte>();
        foreach (var label in name.Split('.', StringSplitOptions.RemoveEmptyEntries))
        {
            var text = Encoding.UTF8.GetBytes(label);
            bytes.Add((byte)text.Length);
            bytes.AddRange(text);
        }
        bytes.Add(0);
        return bytes.ToArray();
    }

    /// <summary>A pointer to a name that is already in the packet, at <paramref name="offset"/>.</summary>
    public static byte[] Pointer(int offset) => [(byte)(0xC0 | (offset >> 8)), (byte)offset];

    public int Length => _bytes.Count;

    public DnsPacket Record(byte[] name, ushort type, byte[] data)
    {
        _bytes.AddRange(name);
        _bytes.AddRange([(byte)(type >> 8), (byte)type, 0, 1, 0, 0, 0, 120, (byte)(data.Length >> 8), (byte)data.Length]);
        _bytes.AddRange(data);
        _answers += 1;
        return this;
    }

    public static byte[] Texts(params string[] entries)
    {
        var bytes = new List<byte>();
        foreach (var entry in entries)
        {
            var text = Encoding.UTF8.GetBytes(entry);
            bytes.Add((byte)text.Length);
            bytes.AddRange(text);
        }
        return bytes.ToArray();
    }

    public static byte[] Service(ushort port, byte[] target) => [0, 0, 0, 0, (byte)(port >> 8), (byte)port, .. target];

    public byte[] Build()
    {
        var packet = _bytes.ToArray();
        packet[6] = (byte)(_answers >> 8);
        packet[7] = (byte)_answers;
        return packet;
    }
}

public class MdnsTests
{
    private const string Instance = "Hue Bridge - 1A2B3C._hue._tcp.local";

    [Fact]
    public void TheQuestionAsksForTheHueServiceAndForADirectAnswer()
    {
        var query = MdnsMessage.BuildQuery();
        byte[] expected =
        [
            0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0,
            4, (byte)'_', (byte)'h', (byte)'u', (byte)'e',
            4, (byte)'_', (byte)'t', (byte)'c', (byte)'p',
            5, (byte)'l', (byte)'o', (byte)'c', (byte)'a', (byte)'l',
            0,
            0, 12, 0x80, 1,
        ];
        Assert.Equal(expected, query);
        // Asked the ordinary way, the answer goes to everybody on the network.
        Assert.Equal(0x00, MdnsMessage.BuildQuery(unicastResponse: false)[^2]);
        // A question is not an answer: it names no bridge.
        Assert.Empty(MdnsMessage.ParseBridges(query, "192.0.2.9"));
    }

    [Fact]
    public void AnAnswerNamesTheBridgeWithItsAddressIdAndModel()
    {
        var packet = new DnsPacket()
            .Record(DnsPacket.Name("_hue._tcp.local"), 12, DnsPacket.Name(Instance))
            .Record(DnsPacket.Name(Instance), 33, DnsPacket.Service(443, DnsPacket.Name("001788fffe1a2b3c.local")))
            .Record(DnsPacket.Name(Instance), 16, DnsPacket.Texts("bridgeid=001788FFFE1A2B3C", "modelid=BSB002"))
            .Record(DnsPacket.Name("001788fffe1a2b3c.local"), 1, [192, 0, 2, 20])
            .Build();

        var bridge = Assert.Single(MdnsMessage.ParseBridges(packet, "192.0.2.99"));
        // The address the answer carries wins over the one it came from.
        Assert.Equal("192.0.2.20", bridge.Address);
        Assert.Equal("001788fffe1a2b3c", bridge.BridgeId);
        Assert.Equal("BSB002", bridge.ModelId);
    }

    [Fact]
    public void NamesSaidOnceAndPointedToAfterwardsAreFollowed()
    {
        // The service name sits right after the 12-byte header; later records point back to it.
        var packet = new DnsPacket();
        var service = 12;
        packet.Record(DnsPacket.Name("_hue._tcp.local"), 12, [.. DnsPacket.Name("Hue Bridge - 1A2B3C")[..^1], .. DnsPacket.Pointer(service)]);
        var instance = service + DnsPacket.Name("_hue._tcp.local").Length + 10;
        packet.Record(DnsPacket.Pointer(instance), 16, DnsPacket.Texts("bridgeid=001788fffe1a2b3c"));

        var bridge = Assert.Single(MdnsMessage.ParseBridges(packet.Build(), "192.0.2.20"));
        Assert.Equal("192.0.2.20", bridge.Address);
        Assert.Equal("001788fffe1a2b3c", bridge.BridgeId);
        Assert.Null(bridge.ModelId);
    }

    [Fact]
    public void AnAnswerWithoutAnAddressUsesWhereItCameFrom()
    {
        var packet = new DnsPacket()
            .Record(DnsPacket.Name("_hue._tcp.local"), 12, DnsPacket.Name(Instance))
            .Build();
        var bridge = Assert.Single(MdnsMessage.ParseBridges(packet, "192.0.2.31"));
        Assert.Equal("192.0.2.31", bridge.Address);
        Assert.Null(bridge.BridgeId);

        // With nowhere it came from either, there is nothing to list.
        Assert.Empty(MdnsMessage.ParseBridges(packet, null));
    }

    [Fact]
    public void OtherServicesAreNotBridges()
    {
        var packet = new DnsPacket()
            .Record(DnsPacket.Name("_airplay._tcp.local"), 12, DnsPacket.Name("Living Room._airplay._tcp.local"))
            .Record(DnsPacket.Name("Living Room._airplay._tcp.local"), 16, DnsPacket.Texts("bridgeid=1"))
            .Build();
        Assert.Empty(MdnsMessage.ParseBridges(packet, "192.0.2.40"));
    }

    [Fact]
    public void DamagedPacketsNameNothingAndNeverThrow()
    {
        var good = new DnsPacket()
            .Record(DnsPacket.Name("_hue._tcp.local"), 12, DnsPacket.Name(Instance))
            .Record(DnsPacket.Name(Instance), 33, DnsPacket.Service(443, DnsPacket.Name("b.local")))
            .Record(DnsPacket.Name("b.local"), 1, [192, 0, 2, 20])
            .Build();
        // Cut anywhere, it is still read without an error.
        for (var length = 0; length < good.Length; length++)
        {
            MdnsMessage.ParseBridges(good.AsSpan(0, length), "192.0.2.20");
        }
        Assert.Empty(MdnsMessage.ParseBridges([], "192.0.2.20"));
        Assert.Empty(MdnsMessage.ParseBridges(new byte[11], "192.0.2.20"));

        // A name that points at itself would never end.
        byte[] loop = [0, 0, 0x84, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0xC0, 12, 0, 12, 0, 1, 0, 0, 0, 0, 0, 0];
        Assert.Empty(MdnsMessage.ParseBridges(loop, "192.0.2.20"));

        // Random bytes are just noise.
        var random = new Random(7);
        for (var round = 0; round < 500; round++)
        {
            var noise = new byte[random.Next(0, 200)];
            random.NextBytes(noise);
            MdnsMessage.ParseBridges(noise, "192.0.2.20");
        }
    }
}

public class HueDiscoveryTests
{
    /// <summary>The local network as a test sees it: bridges are announced by hand.</summary>
    private sealed class FakeAnnouncements : IBridgeAnnouncements
    {
        private readonly TaskCompletionSource<Action<AnnouncedBridge>> _listening = new(TaskCreationOptions.RunContinuationsAsynchronously);

        public Task<Action<AnnouncedBridge>> Listening => _listening.Task;

        public async Task Listen(Action<AnnouncedBridge> heard, CancellationToken cancel)
        {
            _listening.TrySetResult(heard);
            try
            {
                await Task.Delay(Timeout.Infinite, cancel);
            }
            catch (OperationCanceledException)
            {
                // Nobody is listening any more.
            }
        }
    }

    private static HttpResponse ConfigOf(string id, string name = "Hue Bridge", string model = "BSB002") =>
        new(200, $$"""{"name":"{{name}}","bridgeid":"{{id}}","modelid":"{{model}}"}""");

    private static async Task<List<DiscoveredBridge>> Collect(
        HueDiscovery discovery, Func<Task> during, int expected, int timeoutMs = 5_000)
    {
        var found = new List<DiscoveredBridge>();
        var enough = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        using var cancel = new CancellationTokenSource();
        var search = discovery.Search(
            bridge =>
            {
                lock (found)
                {
                    found.Add(bridge);
                    if (found.Count >= expected) enough.TrySetResult();
                }
            },
            cancel.Token);
        await during();
        if (expected > 0) await Task.WhenAny(enough.Task, Task.Delay(timeoutMs));
        else await Task.Delay(150);
        cancel.Cancel();
        await search;
        lock (found) return [.. found];
    }

    [Fact]
    public async Task ATypedAddressIsAskedWhoItIs()
    {
        var asked = new List<string>();
        var discovery = new HueDiscovery(
            new FakeAnnouncements(),
            host =>
            {
                asked.Add(host);
                return new FakeBridge(_ => ConfigOf("001788FFFE1A2B3C", "Upstairs")) { Host = host };
            },
            _ => Task.FromResult<string?>(null));

        var bridge = await discovery.Probe("  HTTPS://192.0.2.20/api  ");

        Assert.Equal(new DiscoveredBridge("001788fffe1a2b3c", "192.0.2.20", "Upstairs", "BSB002"), bridge);
        Assert.Equal(["192.0.2.20"], asked);
    }

    [Fact]
    public async Task AnAddressThatIsNotOneIsRefusedWithoutAsking()
    {
        var discovery = new HueDiscovery(
            new FakeAnnouncements(),
            _ => throw new InvalidOperationException("nothing should be asked"),
            _ => Task.FromResult<string?>(null));
        var refused = await Assert.ThrowsAsync<HueException.Api>(() => discovery.Probe("not an address!"));
        Assert.Equal(L10n.ConnectAddressInvalid, refused.Message);
    }

    [Fact]
    public async Task ABridgeThatAnnouncesItselfIsListedOnceHoweverOftenItSaysSo()
    {
        var announcements = new FakeAnnouncements();
        var asked = 0;
        var discovery = new HueDiscovery(
            announcements,
            host => new FakeBridge(_ =>
            {
                Interlocked.Increment(ref asked);
                return ConfigOf("001788FFFE1A2B3C");
            }) { Host = host },
            _ => Task.FromResult<string?>(null),
            cloudFallbackMs: 60_000);

        var found = await Collect(
            discovery,
            async () =>
            {
                var heard = await announcements.Listening;
                for (var times = 0; times < 5; times++) heard(new AnnouncedBridge("192.0.2.20", "001788fffe1a2b3c", "BSB002"));
            },
            expected: 1);

        Assert.Equal(new DiscoveredBridge("001788fffe1a2b3c", "192.0.2.20", "Hue Bridge", "BSB002"), Assert.Single(found));
        Assert.Equal(1, asked);
    }

    [Fact]
    public async Task TheSameBridgeAtTwoAddressesIsOneBridge()
    {
        var announcements = new FakeAnnouncements();
        var discovery = new HueDiscovery(
            announcements,
            host => new FakeBridge(_ => ConfigOf("001788FFFE1A2B3C")) { Host = host },
            _ => Task.FromResult<string?>(null),
            cloudFallbackMs: 60_000);

        var found = await Collect(
            discovery,
            async () =>
            {
                var heard = await announcements.Listening;
                heard(new AnnouncedBridge("192.0.2.20", null, null));
                heard(new AnnouncedBridge("192.0.2.21", null, null));
                await Task.Delay(100);
            },
            expected: 2,
            timeoutMs: 300);

        Assert.Single(found);
    }

    [Fact]
    public async Task ABridgeThatAnnouncedItselfButDoesNotAnswerIsStillListed()
    {
        var announcements = new FakeAnnouncements();
        var discovery = new HueDiscovery(
            announcements,
            host => new FakeBridge(_ => throw new HueException.Unreachable()) { Host = host },
            _ => Task.FromResult<string?>(null),
            cloudFallbackMs: 60_000);

        var found = await Collect(
            discovery,
            async () =>
            {
                var heard = await announcements.Listening;
                heard(new AnnouncedBridge("192.0.2.20", "001788fffe1a2b3c", "BSB002"));
                // Something that says nothing about itself and does not answer is not a bridge.
                heard(new AnnouncedBridge("192.0.2.77", null, null));
            },
            expected: 1);

        Assert.Equal(new DiscoveredBridge("001788fffe1a2b3c", "192.0.2.20", null, "BSB002"), Assert.Single(found));
    }

    [Fact]
    public async Task TheLookupServiceIsAskedOnlyWhenTheNetworkStaysSilent()
    {
        var cloudAsked = 0;
        var discovery = new HueDiscovery(
            new FakeAnnouncements(),
            host => new FakeBridge(_ => ConfigOf("001788FFFE1A2B3C", "From the cloud")) { Host = host },
            _ =>
            {
                Interlocked.Increment(ref cloudAsked);
                return Task.FromResult<string?>("""[{"id":"001788FFFE1A2B3C","internalipaddress":"192.0.2.20","port":443}]""");
            },
            cloudFallbackMs: 30);

        var found = await Collect(discovery, () => Task.CompletedTask, expected: 1);

        Assert.Equal(1, cloudAsked);
        Assert.Equal(new DiscoveredBridge("001788fffe1a2b3c", "192.0.2.20", "From the cloud", "BSB002"), Assert.Single(found));
    }

    [Fact]
    public async Task TheLookupServiceIsLeftAloneWhenABridgeAnswersLocally()
    {
        var announcements = new FakeAnnouncements();
        var cloudAsked = 0;
        var discovery = new HueDiscovery(
            announcements,
            host => new FakeBridge(_ => ConfigOf("001788FFFE1A2B3C")) { Host = host },
            _ =>
            {
                Interlocked.Increment(ref cloudAsked);
                return Task.FromResult<string?>("[]");
            },
            cloudFallbackMs: 200);

        var found = await Collect(
            discovery,
            async () =>
            {
                var heard = await announcements.Listening;
                heard(new AnnouncedBridge("192.0.2.20", null, null));
                await Task.Delay(400);
            },
            expected: 1);

        Assert.Single(found);
        Assert.Equal(0, cloudAsked);
    }

    [Fact]
    public async Task ALookupServiceThatIsDownOrTalksNonsenseFindsNothing()
    {
        foreach (var answer in new[] { null, "<html>busy</html>", "{}" })
        {
            var discovery = new HueDiscovery(
                new FakeAnnouncements(),
                _ => throw new InvalidOperationException("nothing should be asked"),
                _ => Task.FromResult(answer),
                cloudFallbackMs: 10);
            Assert.Empty(await Collect(discovery, () => Task.CompletedTask, expected: 0));
        }
    }
}
