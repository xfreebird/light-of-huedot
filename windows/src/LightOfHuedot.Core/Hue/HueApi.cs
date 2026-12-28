namespace LightOfHuedot.Core;

/// <summary>
/// The handful of bridge calls the app makes. <c>appKey</c> is the key the bridge handed out at pairing; the
/// calls made before pairing (<see cref="FetchConfig"/>, <see cref="CreateAppKey"/>) work without one.
/// </summary>
public sealed class HueApi(IHueTransport transport, string? appKey = null)
{
    /// <summary>How this app introduces itself to the bridge: application name, then device.</summary>
    public const string DeviceType = "light_of_dot#windows";

    private static readonly IReadOnlyDictionary<string, string> NoHeaders = new Dictionary<string, string>();

    /// <summary>Who is at this address? Needs no key.</summary>
    public async Task<BridgeConfig> FetchConfig(CancellationToken cancel = default)
    {
        var response = await transport.Request("GET", "/api/0/config", cancel: cancel).ConfigureAwait(false);
        RequireSuccess(response);
        return HueJson.ParseConfig(response.Body);
    }

    /// <summary>
    /// Asks the bridge for an application key. Throws <see cref="HueException.LinkButtonNotPressed"/> until the
    /// user has pressed the bridge's button.
    /// </summary>
    public async Task<string> CreateAppKey(CancellationToken cancel = default)
    {
        var body = HueJson.Encode(new JsonMap { ["devicetype"] = DeviceType });
        var response = await transport.Request("POST", "/api", body, cancel: cancel).ConfigureAwait(false);
        RequireSuccess(response);
        return HueJson.ParsePairing(response.Body);
    }

    public async Task<IReadOnlyList<HueLight>> FetchLights(CancellationToken cancel = default) =>
        HueJson.ParseLights(await Get("light", cancel).ConfigureAwait(false));

    public async Task<IReadOnlyList<HueGroup>> FetchGroups(IReadOnlyList<HueLight> lights, CancellationToken cancel = default)
    {
        var rooms = await Get("room", cancel).ConfigureAwait(false);
        var zones = await Get("zone", cancel).ConfigureAwait(false);
        // "All lights" still works light by light if the bridge will not describe its home group.
        string? home;
        try
        {
            home = await Get("bridge_home", cancel).ConfigureAwait(false);
        }
        catch (HueException.Api)
        {
            home = null;
        }
        return HueJson.BuildGroups(lights, rooms, zones, home);
    }

    public Task Put(HueCommand command, CancellationToken cancel = default) => Send(command, cancel);

    /// <summary>
    /// Sends a command as it says: changes a light, a room or a scene, makes a scene, or deletes one. Returns
    /// the id of what a <c>POST</c> made, and null otherwise.
    /// </summary>
    public async Task<string?> Send(HueCommand command, CancellationToken cancel = default)
    {
        var making = command.Method == HueCommand.Post;
        var response = await transport.Request(
            command.Method,
            making ? $"/clip/v2/resource/{command.Resource}" : $"/clip/v2/resource/{command.Resource}/{command.Id}",
            command.Method == HueCommand.Delete ? null : HueJson.Encode(command.Body),
            KeyHeader(),
            HueTimeouts.CommandReadMs,
            cancel).ConfigureAwait(false);
        RequireSuccess(response);
        if (!making) return null;
        return HueJson.ParseCreated(response.Body) ?? throw new HueException.Api(response.Status, L10n.HueErrorNotUnderstood);
    }

    /// <summary>Every scene of the bridge.</summary>
    public async Task<IReadOnlyList<HueScene>> FetchScenes(CancellationToken cancel = default) =>
        HueJson.ParseScenes(await Get(HueCommand.Scene, cancel).ConfigureAwait(false));

    private async Task<string> Get(string resource, CancellationToken cancel)
    {
        var response = await transport.Request("GET", $"/clip/v2/resource/{resource}", headers: KeyHeader(), cancel: cancel)
            .ConfigureAwait(false);
        RequireSuccess(response);
        return response.Body;
    }

    private IReadOnlyDictionary<string, string> KeyHeader() =>
        appKey is null ? NoHeaders : new Dictionary<string, string> { ["hue-application-key"] = appKey };

    private static void RequireSuccess(HttpResponse response)
    {
        switch (response.Status)
        {
            case >= 200 and <= 299:
                return;
            case 401 or 403:
                throw new HueException.Unauthorized();
            case 429 or 503:
                throw new HueException.RateLimited();
            default:
                throw new HueException.Api(
                    response.Status,
                    HueJson.ErrorDescription(response.Body) ?? L10n.HueErrorStatus(response.Status));
        }
    }
}
