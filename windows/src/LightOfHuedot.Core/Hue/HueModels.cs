namespace LightOfHuedot.Core;

/// <summary>One lamp as the bridge describes it. Only lamps that can dim take part in shows.</summary>
public sealed record HueLight(
    string Id,
    string Name,
    // The device that owns this light service; rooms list devices, not lights.
    string DeviceId,
    bool SupportsDimming,
    bool SupportsColor,
    bool SupportsColorTemperature,
    int MirekMin = 153,
    int MirekMax = 500,
    bool IsOn = false,
    // 0..100, as the bridge reports it.
    double Brightness = 0.0,
    double? X = null,
    double? Y = null,
    // Set only while the lamp is in colour-temperature mode.
    int? Mirek = null,
    // Whether the light moves through a scene's colours by itself now, and whether it can at all.
    bool Drifts = false,
    bool CanDrift = false);

public enum GroupKind { Home, Room, Zone }

/// <summary>
/// A place a show can play in: a room or a zone of a bridge, or all the lights of one. <c>GroupedLightId</c>
/// lets one command reach all of them at once. <c>BridgeId</c> is the bridge the place is on; it is empty
/// where nothing has said which, as in a list a single bridge has just sent.
/// </summary>
public sealed record HueGroup(
    string Id,
    string Name,
    GroupKind Kind,
    IReadOnlyList<string> LightIds,
    string? GroupedLightId,
    string BridgeId = "")
{
    /// <summary>What identifies the place among the places of every paired bridge.</summary>
    public string Key => PlaceKey.Of(BridgeId, Id);

    /// <summary>The keys (<see cref="HueCommand.Key"/>) of every command a show here can send: one per light, one for the group.</summary>
    public IReadOnlyList<string> CommandKeys
    {
        get
        {
            var keys = LightIds.Select(id => $"{HueCommand.Light}/{id}").ToList();
            keys.AddRange(LightIds.Select(id => $"{HueCommand.Light}/{id}#{HueCommand.OffLane}"));
            if (GroupedLightId is { } group) keys.Add($"{HueCommand.GroupedLight}/{group}");
            return keys;
        }
    }

    /// <summary>
    /// Whether a light belongs to both places, as with a zone inside a room, or the whole home and any room.
    /// Places of different bridges never share one.
    /// </summary>
    public bool SharesLightsWith(HueGroup other)
    {
        if (BridgeId != other.BridgeId) return false;
        var theirs = other.LightIds.ToHashSet(StringComparer.Ordinal);
        return LightIds.Any(theirs.Contains);
    }
}

/// <summary>
/// A scene as the bridge has it, as far as the app looks at it: the room or zone it belongs to, what an app
/// wrote into <c>metadata.appdata</c>, whether it is playing (<c>status.active</c>), and the lights it sets.
/// </summary>
public sealed record HueScene(string Id, string GroupId, string? Appdata, string Active, IReadOnlyList<string> LightIds)
{
    /// <summary>What a scene reports, and a light too, while the lights move through its colours by themselves.</summary>
    public const string DynamicPalette = "dynamic_palette";
}

/// <summary>
/// What identifies a place (spec/bridges.md, section 2): the bridge's id together with the id the place has
/// on that bridge, written <c>&lt;bridge&gt;/&lt;place&gt;</c>. An identifier without a bridge is one kept from
/// before the app knew several bridges; it means that place on the bridge the app was paired with then.
/// </summary>
public static class PlaceKey
{
    private const char Separator = '/';

    public static string Of(string bridgeId, string placeId) =>
        bridgeId.Length == 0 ? placeId : $"{bridgeId}{Separator}{placeId}";

    /// <summary>The bridge a key names, or null when it names none.</summary>
    public static string? BridgeOf(string key)
    {
        var at = key.IndexOf(Separator);
        return at > 0 ? key[..at] : null;
    }

    /// <summary>The id the place has on its bridge.</summary>
    public static string PlaceOf(string key)
    {
        var at = key.IndexOf(Separator);
        return at >= 0 ? key[(at + 1)..] : key;
    }
}

/// <summary>What a bridge says about itself without being asked for a key. <c>BridgeId</c> is lowercase.</summary>
public sealed record BridgeConfig(string Name, string BridgeId, string? ModelId, string? ApiVersion, string? SwVersion);

/// <summary>A bridge seen on the network, not yet paired.</summary>
public sealed record DiscoveredBridge(string Id, string Host, string? Name, string? ModelId);

/// <summary>
/// The bridge this app is paired with. <c>Fingerprint</c> is the SHA-256 of the certificate the bridge showed
/// when the user pressed its button; later connections accept that certificate and no other.
/// </summary>
public sealed record PairedBridge(string Id, string Host, string Name, string Fingerprint);

/// <summary>One write to the bridge: <c>PUT /clip/v2/resource/&lt;resource&gt;/&lt;id&gt;</c> with <c>Body</c> as JSON.</summary>
public sealed record HueCommand(string Resource, string Id, JsonMap Body, string Method = HueCommand.Put, string? Lane = null)
{
    public const string Light = "light";
    public const string GroupedLight = "grouped_light";
    public const string Scene = "scene";

    public const string Put = "PUT";
    public const string Post = "POST";
    public const string Delete = "DELETE";

    /// <summary>The lane of the command that switches a light off after its colour and brightness were written.</summary>
    public const string OffLane = "off";

    /// <summary>
    /// What a newer command for the same thing is folded into while this one waits. A <c>Lane</c> keeps apart
    /// two commands for one thing that must both go out, one after the other: a scene is written and then
    /// recalled, and a bridge refuses the two in one request.
    /// </summary>
    public string Key => Lane is null ? $"{Resource}/{Id}" : $"{Resource}/{Id}#{Lane}";

    /// <summary>Whether it counts against the bridge's one group command a second. Requests about scenes do.</summary>
    public bool IsGroup => Resource is GroupedLight or Scene;

    /// <summary>This command with <paramref name="newer"/>'s top-level settings laid over it.</summary>
    public HueCommand MergedWith(HueCommand newer)
    {
        var merged = new JsonMap(Body);
        foreach (var (name, value) in newer.Body) merged[name] = value;
        return this with { Body = merged };
    }
}

/// <summary>Everything that can go wrong talking to a bridge, with a message fit to show the user.</summary>
public abstract class HueException : Exception
{
    private HueException(string message, Exception? cause = null) : base(message, cause)
    {
    }

    public sealed class LinkButtonNotPressed() : HueException(L10n.HueErrorButtonNotPressed);

    public sealed class Unauthorized() : HueException(L10n.HueErrorNotAccepted);

    public sealed class RateLimited() : HueException(L10n.HueErrorBusy);

    public sealed class CertificateChanged() : HueException(L10n.HueErrorWrongBridge);

    public sealed class Unreachable(Exception? cause = null) : HueException(L10n.HueErrorUnreachable, cause);

    public sealed class Api(int status, string message) : HueException(message)
    {
        public int Status { get; } = status;
    }
}

public static class HueHost
{
    /// <summary>
    /// Cleans up a typed bridge address: trims it, drops a pasted scheme or path, and rejects anything that is
    /// not a plain host name or IPv4 address.
    /// </summary>
    public static string? Normalise(string raw)
    {
        var host = raw.Trim().ToLowerInvariant();
        if (host.StartsWith("https://", StringComparison.Ordinal)) host = host["https://".Length..];
        if (host.StartsWith("http://", StringComparison.Ordinal)) host = host["http://".Length..];
        var slash = host.IndexOf('/');
        if (slash >= 0) host = host[..slash];
        if (host.Length == 0 || host.Length > 253) return null;
        foreach (var c in host)
        {
            if (!(c is >= 'a' and <= 'z' or >= '0' and <= '9' or '.' or '-')) return null;
        }
        if (host.StartsWith('.') || host.StartsWith('-')) return null;
        return host;
    }

    /// <summary>Names sort the way people read them: ignoring case.</summary>
    internal static string SortKey(string name) => name.ToLowerInvariant();
}
