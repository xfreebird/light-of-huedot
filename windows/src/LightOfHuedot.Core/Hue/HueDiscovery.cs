namespace LightOfHuedot.Core;

/// <summary>What the app needs to find bridges, so tests can stand in for the network.</summary>
public interface IBridgeFinder
{
    /// <summary>Asks the device at <paramref name="rawHost"/> (an IP address or host name) whether it is a Hue Bridge.</summary>
    Task<DiscoveredBridge> Probe(string rawHost, CancellationToken cancel = default);

    /// <summary>
    /// Calls <paramref name="found"/> once for each bridge as it is found, on any thread. Keeps looking until
    /// <paramref name="cancel"/>.
    /// </summary>
    Task Search(Action<DiscoveredBridge> found, CancellationToken cancel);
}

/// <summary>
/// Finds Hue Bridges.
///
/// Bridges announce themselves on the local network (mDNS, service <c>_hue._tcp</c>), which is what
/// <see cref="Search"/> listens for. Only if nothing turns up within a few seconds does it ask the
/// manufacturer's lookup service, which knows the bridges behind this internet connection. Every candidate is
/// asked who it is before it is reported, so the list only ever shows real bridges.
/// </summary>
public sealed class HueDiscovery : IBridgeFinder
{
    public const string CloudUrl = "https://discovery.meethue.com/";
    public const int CloudFallbackMs = 3_000;

    private readonly IBridgeAnnouncements _announcements;
    private readonly Func<string, IHueTransport> _transportTo;
    private readonly Func<CancellationToken, Task<string?>> _cloud;
    private readonly int _cloudFallbackMs;

    /// <param name="announcements">The local network; multicast DNS when left out.</param>
    /// <param name="transportTo">A connection to a device that is not paired yet; HTTPS when left out.</param>
    /// <param name="cloud">The answer of the manufacturer's lookup service, or null when it gave none.</param>
    /// <param name="cloudFallbackMs">How long the local network is given before the lookup service is asked.</param>
    public HueDiscovery(
        IBridgeAnnouncements? announcements = null,
        Func<string, IHueTransport>? transportTo = null,
        Func<CancellationToken, Task<string?>>? cloud = null,
        int cloudFallbackMs = CloudFallbackMs)
    {
        _announcements = announcements ?? new MdnsListener();
        _transportTo = transportTo ?? (host => new HttpsTransport(host, new BridgeTrust(expectedFingerprint: null)));
        _cloud = cloud ?? AskCloud;
        _cloudFallbackMs = cloudFallbackMs;
    }

    public async Task<DiscoveredBridge> Probe(string rawHost, CancellationToken cancel = default)
    {
        var host = HueHost.Normalise(rawHost) ?? throw new HueException.Api(0, L10n.ConnectAddressInvalid);
        var transport = _transportTo(host);
        try
        {
            var config = await new HueApi(transport).FetchConfig(cancel).ConfigureAwait(false);
            return new DiscoveredBridge(config.BridgeId, host, config.Name, config.ModelId);
        }
        finally
        {
            (transport as IDisposable)?.Dispose();
        }
    }

    public async Task Search(Action<DiscoveredBridge> found, CancellationToken cancel)
    {
        var gate = new object();
        var seen = new HashSet<string>(StringComparer.Ordinal);
        var asked = new HashSet<string>(StringComparer.Ordinal);
        var asking = new List<Task>();

        async Task Offer(string host, string? hintId, string? hintModel)
        {
            DiscoveredBridge? bridge;
            try
            {
                bridge = await Probe(host, cancel).ConfigureAwait(false);
            }
            catch (HueException)
            {
                // It announced itself as a bridge but would not answer just now: still worth listing.
                bridge = hintId is not null ? new DiscoveredBridge(hintId, host, null, hintModel) : null;
            }
            catch (OperationCanceledException)
            {
                return;
            }
            if (bridge is null) return;
            bool fresh;
            lock (gate) fresh = seen.Add(bridge.Id);
            if (fresh && !cancel.IsCancellationRequested) found(bridge);
        }

        void Candidate(string host, string? hintId, string? hintModel)
        {
            lock (gate)
            {
                // An announcement is repeated while the search runs; each address is asked once.
                if (!asked.Add(host)) return;
                asking.Add(Offer(host, hintId, hintModel));
            }
        }

        async Task Cloud()
        {
            await Task.Delay(_cloudFallbackMs, cancel).ConfigureAwait(false);
            bool nothingYet;
            lock (gate) nothingYet = seen.Count == 0;
            if (!nothingYet) return;
            IReadOnlyList<(string Id, string Address)> known;
            try
            {
                var text = await _cloud(cancel).ConfigureAwait(false);
                known = text is null ? [] : HueJson.ParseCloudDiscovery(text);
            }
            catch (HueException)
            {
                known = [];
            }
            foreach (var (id, address) in known) Candidate(address, id, null);
        }

        try
        {
            var local = _announcements.Listen(heard => Candidate(heard.Address, heard.BridgeId, heard.ModelId), cancel);
            await Task.WhenAll(local, Cloud()).ConfigureAwait(false);
            // Nothing more will be announced; what is still being asked may yet answer.
            Task[] rest;
            lock (gate) rest = asking.ToArray();
            await Task.WhenAll(rest).ConfigureAwait(false);
            await Task.Delay(Timeout.Infinite, cancel).ConfigureAwait(false);
        }
        catch (OperationCanceledException)
        {
            // The search ends when nobody is waiting for it any more.
        }
    }

    /// <summary>Asks the manufacturer's lookup service which bridges are behind this internet connection.</summary>
    private static async Task<string?> AskCloud(CancellationToken cancel)
    {
        try
        {
            using var handler = new SocketsHttpHandler
            {
                UseCookies = false,
                ConnectTimeout = TimeSpan.FromMilliseconds(HueTimeouts.ConnectMs),
            };
            using var client = new HttpClient(handler)
            {
                Timeout = TimeSpan.FromMilliseconds(HueTimeouts.ConnectMs + HueTimeouts.DefaultReadMs),
            };
            using var request = new HttpRequestMessage(HttpMethod.Get, CloudUrl);
            request.Headers.Accept.ParseAdd("application/json");
            using var response = await client.SendAsync(request, cancel).ConfigureAwait(false);
            if ((int)response.StatusCode != 200) return null;
            return await response.Content.ReadAsStringAsync(cancel).ConfigureAwait(false);
        }
        catch (Exception error) when (error is HttpRequestException or IOException || (error is OperationCanceledException && !cancel.IsCancellationRequested))
        {
            return null;
        }
    }
}
