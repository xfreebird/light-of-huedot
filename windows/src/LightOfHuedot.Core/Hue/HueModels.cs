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
    int? Mirek = null);

public enum GroupKind { Home, Room, Zone }

/// <summary>A set of lights a show can run on. <c>GroupedLightId</c> lets one command reach all of them at once.</summary>
public sealed record HueGroup(string Id, string Name, GroupKind Kind, IReadOnlyList<string> LightIds, string? GroupedLightId);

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
public sealed record HueCommand(string Resource, string Id, JsonMap Body)
{
    public const string Light = "light";
    public const string GroupedLight = "grouped_light";

    public string Key => $"{Resource}/{Id}";

    public bool IsGroup => Resource == GroupedLight;

    /// <summary>This command with <paramref name="newer"/>'s top-level settings laid over it.</summary>
    public HueCommand MergedWith(HueCommand newer)
    {
        var merged = new JsonMap(Body);
        foreach (var (name, value) in newer.Body) merged[name] = value;
        return new HueCommand(Resource, Id, merged);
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
