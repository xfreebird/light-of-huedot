using System.Collections;
using System.Globalization;
using System.Text;
using System.Text.Json;

namespace LightOfHuedot.Core;

/// <summary>Reading the bridge's answers and writing command bodies. No networking here, so it is easy to test.</summary>
public static class HueJson
{
    private static string Unexpected => L10n.HueErrorNotUnderstood;

    /// <summary><c>GET /api/0/config</c></summary>
    public static BridgeConfig ParseConfig(string text) => Parsing(text, root =>
    {
        if (root.ValueKind != JsonValueKind.Object) throw new HueException.Api(0, Unexpected);
        var bridgeId = JsonRead.Text(root, "bridgeid") ?? throw new HueException.Api(0, L10n.HueErrorNotABridge);
        return new BridgeConfig(
            Name: JsonRead.Text(root, "name") ?? L10n.HueBridge,
            BridgeId: bridgeId.ToLowerInvariant(),
            ModelId: JsonRead.Text(root, "modelid"),
            ApiVersion: JsonRead.Text(root, "apiversion"),
            SwVersion: JsonRead.Text(root, "swversion"));
    });

    /// <summary>
    /// <c>POST /api</c>: returns the new application key, or throws <see cref="HueException.LinkButtonNotPressed"/>
    /// while the bridge is still waiting for its button.
    /// </summary>
    public static string ParsePairing(string text) => Parsing(text, root =>
    {
        if (root.ValueKind != JsonValueKind.Array) throw new HueException.Api(0, Unexpected);
        foreach (var item in root.EnumerateArray())
        {
            if (item.ValueKind != JsonValueKind.Object) continue;
            var key = JsonRead.Text(JsonRead.Object(item, "success"), "username");
            if (key is not null) return key;
            if (JsonRead.Object(item, "error") is { } error)
            {
                var type = JsonRead.Int(error, "type", 0);
                if (type == 101) throw new HueException.LinkButtonNotPressed();
                throw new HueException.Api(type, JsonRead.Text(error, "description") ?? L10n.HueErrorRefusedRequest);
            }
        }
        throw new HueException.Api(0, Unexpected);
    });

    /// <summary><c>GET /clip/v2/resource/light</c></summary>
    public static IReadOnlyList<HueLight> ParseLights(string text) => Parsing(text, root =>
    {
        var lights = new List<HueLight>();
        if (root.ValueKind != JsonValueKind.Object) throw new HueException.Api(0, Unexpected);
        foreach (var item in JsonRead.Items(root, "data"))
        {
            if (item.ValueKind != JsonValueKind.Object) continue;
            var id = JsonRead.Text(item, "id");
            if (id is null) continue;
            var dimming = JsonRead.Object(item, "dimming");
            var color = JsonRead.Object(item, "color");
            var xy = JsonRead.Object(color, "xy");
            var temperature = JsonRead.Object(item, "color_temperature");
            var schema = JsonRead.Object(temperature, "mirek_schema");
            var dynamics = JsonRead.Object(item, "dynamics");
            lights.Add(new HueLight(
                Id: id,
                Name: JsonRead.Text(JsonRead.Object(item, "metadata"), "name") ?? L10n.HueLight,
                DeviceId: JsonRead.Text(JsonRead.Object(item, "owner"), "rid") ?? "",
                SupportsDimming: dimming is not null,
                SupportsColor: color is not null,
                SupportsColorTemperature: temperature is not null,
                MirekMin: JsonRead.Int(schema, "mirek_minimum", 153),
                MirekMax: JsonRead.Int(schema, "mirek_maximum", 500),
                IsOn: JsonRead.Bool(JsonRead.Object(item, "on"), "on", false),
                Brightness: JsonRead.Number(dimming, "brightness") ?? 0.0,
                X: JsonRead.Number(xy, "x"),
                Y: JsonRead.Number(xy, "y"),
                Mirek: JsonRead.Number(temperature, "mirek") is { } mirek ? (int)mirek : null,
                Drifts: JsonRead.Text(dynamics, "status") == HueScene.DynamicPalette,
                CanDrift: JsonRead.Items(dynamics, "status_values").Any(value =>
                    value.ValueKind == JsonValueKind.String && value.GetString() == HueScene.DynamicPalette)));
        }
        return (IReadOnlyList<HueLight>)lights;
    });

    /// <summary>The lights a show may drive: dimmable ones, A–Z. On/off-only plugs are never touched.</summary>
    public static IReadOnlyList<HueLight> ShowLights(IEnumerable<HueLight> lights) =>
        lights.Where(light => light.SupportsDimming)
            .OrderBy(light => HueHost.SortKey(light.Name), StringComparer.Ordinal)
            .ThenBy(light => light.Id, StringComparer.Ordinal)
            .ToList();

    /// <summary>
    /// Turns the bridge's rooms, zones and home into the list the user picks from: "All lights" first, then
    /// rooms A–Z, then zones A–Z. Groups without a single dimmable light are left out.
    /// </summary>
    public static IReadOnlyList<HueGroup> BuildGroups(IEnumerable<HueLight> lights, string roomsText, string zonesText, string? homeText)
    {
        var show = ShowLights(lights);
        var groups = new List<HueGroup>();
        if (show.Count == 0) return groups;
        string? homeGroup = null;
        if (homeText is not null)
        {
            homeGroup = Parsing(homeText, root => JsonRead.Items(root, "data").Take(1)
                .Where(first => first.ValueKind == JsonValueKind.Object)
                .Select(GroupedLight)
                .FirstOrDefault());
        }
        groups.Add(new HueGroup("home", L10n.HueAllLights, GroupKind.Home, show.Select(light => light.Id).ToList(), homeGroup));
        groups.AddRange(ParseGroups(roomsText, GroupKind.Room, show));
        groups.AddRange(ParseGroups(zonesText, GroupKind.Zone, show));
        return groups;
    }

    private static List<HueGroup> ParseGroups(string text, GroupKind kind, IReadOnlyList<HueLight> show) => Parsing(text, root =>
    {
        var groups = new List<HueGroup>();
        if (root.ValueKind != JsonValueKind.Object) throw new HueException.Api(0, Unexpected);
        foreach (var item in JsonRead.Items(root, "data"))
        {
            if (item.ValueKind != JsonValueKind.Object) continue;
            var id = JsonRead.Text(item, "id");
            if (id is null) continue;
            // Rooms list the devices in them; zones list lights directly.
            var wanted = kind == GroupKind.Room ? "device" : "light";
            var members = new HashSet<string>(StringComparer.Ordinal);
            foreach (var child in JsonRead.Items(item, "children"))
            {
                if (child.ValueKind != JsonValueKind.Object) continue;
                if (JsonRead.Text(child, "rtype") == wanted && JsonRead.Text(child, "rid") is { } rid) members.Add(rid);
            }
            var lightIds = show
                .Where(light => kind == GroupKind.Room ? members.Contains(light.DeviceId) : members.Contains(light.Id))
                .Select(light => light.Id)
                .ToList();
            if (lightIds.Count == 0) continue;
            groups.Add(new HueGroup(
                Id: id,
                Name: JsonRead.Text(JsonRead.Object(item, "metadata"), "name") ?? (kind == GroupKind.Room ? L10n.PlaceRoom : L10n.PlaceZone),
                Kind: kind,
                LightIds: lightIds,
                GroupedLightId: GroupedLight(item)));
        }
        return groups
            .OrderBy(group => HueHost.SortKey(group.Name), StringComparer.Ordinal)
            .ThenBy(group => group.Id, StringComparer.Ordinal)
            .ToList();
    });

    /// <summary><c>GET /clip/v2/resource/scene</c> → every scene of the bridge.</summary>
    public static IReadOnlyList<HueScene> ParseScenes(string text) => Parsing(text, root =>
    {
        var scenes = new List<HueScene>();
        if (root.ValueKind != JsonValueKind.Object) throw new HueException.Api(0, Unexpected);
        foreach (var item in JsonRead.Items(root, "data"))
        {
            if (item.ValueKind != JsonValueKind.Object) continue;
            if (JsonRead.Text(item, "id") is not { } id) continue;
            var lights = new List<string>();
            foreach (var action in JsonRead.Items(item, "actions"))
            {
                if (action.ValueKind != JsonValueKind.Object) continue;
                var target = JsonRead.Object(action, "target");
                if (JsonRead.Text(target, "rtype") == HueCommand.Light && JsonRead.Text(target, "rid") is { } rid) lights.Add(rid);
            }
            scenes.Add(new HueScene(
                id,
                JsonRead.Text(JsonRead.Object(item, "group"), "rid") ?? "",
                JsonRead.Text(JsonRead.Object(item, "metadata"), "appdata"),
                JsonRead.Text(JsonRead.Object(item, "status"), "active") ?? "inactive",
                lights));
        }
        return (IReadOnlyList<HueScene>)scenes;
    });

    /// <summary>The answer to a <c>POST</c> that made something → the id it was given, or null when the answer names none.</summary>
    public static string? ParseCreated(string text) => Parsing(text, root =>
        root.ValueKind == JsonValueKind.Object
            ? JsonRead.Items(root, "data")
                .Where(item => item.ValueKind == JsonValueKind.Object)
                .Select(item => JsonRead.Text(item, "rid"))
                .FirstOrDefault(rid => rid is not null)
            : null);

    private static string? GroupedLight(JsonElement item)
    {
        foreach (var service in JsonRead.Items(item, "services"))
        {
            if (service.ValueKind != JsonValueKind.Object) continue;
            if (JsonRead.Text(service, "rtype") == HueCommand.GroupedLight) return JsonRead.Text(service, "rid");
        }
        return null;
    }

    /// <summary><c>GET https://discovery.meethue.com/</c> → pairs of bridge id (lowercase) and local IP address.</summary>
    public static IReadOnlyList<(string Id, string Address)> ParseCloudDiscovery(string text) => Parsing(text, root =>
    {
        var bridges = new List<(string, string)>();
        if (root.ValueKind != JsonValueKind.Array) throw new HueException.Api(0, Unexpected);
        foreach (var item in root.EnumerateArray())
        {
            if (item.ValueKind != JsonValueKind.Object) continue;
            var id = JsonRead.Text(item, "id");
            var address = JsonRead.Text(item, "internalipaddress");
            if (id is null || address is null) continue;
            bridges.Add((id.ToLowerInvariant(), address));
        }
        return (IReadOnlyList<(string, string)>)bridges;
    });

    /// <summary>The first error text in a CLIP v2 answer, if there is one.</summary>
    public static string? ErrorDescription(string text)
    {
        try
        {
            using var document = JsonDocument.Parse(text);
            var first = JsonRead.Items(document.RootElement, "errors").Take(1).ToList();
            return first.Count == 1 && first[0].ValueKind == JsonValueKind.Object ? JsonRead.Text(first[0], "description") : null;
        }
        catch (JsonException)
        {
            return null;
        }
    }

    /// <summary>Writes maps, lists, strings, numbers and booleans as compact JSON, keeping map order.</summary>
    public static string Encode(object? value)
    {
        var text = new StringBuilder();
        Write(text, value);
        return text.ToString();
    }

    private static void Write(StringBuilder text, object? value)
    {
        switch (value)
        {
            case null:
                text.Append("null");
                break;
            case bool flag:
                text.Append(flag ? "true" : "false");
                break;
            case int or long or short or byte or sbyte or ushort or uint:
                text.Append(Convert.ToInt64(value, CultureInfo.InvariantCulture).ToString(CultureInfo.InvariantCulture));
                break;
            case double or float or decimal:
                text.Append(Number(Convert.ToDouble(value, CultureInfo.InvariantCulture)));
                break;
            case string word:
                text.Append(Quote(word));
                break;
            case IEnumerable<KeyValuePair<string, object?>> map:
                text.Append('{');
                var firstMember = true;
                foreach (var (name, item) in map)
                {
                    if (!firstMember) text.Append(',');
                    firstMember = false;
                    text.Append(Quote(name)).Append(':');
                    Write(text, item);
                }
                text.Append('}');
                break;
            case IEnumerable list:
                text.Append('[');
                var firstItem = true;
                foreach (var item in list)
                {
                    if (!firstItem) text.Append(',');
                    firstItem = false;
                    Write(text, item);
                }
                text.Append(']');
                break;
            default:
                text.Append(Quote(value.ToString() ?? ""));
                break;
        }
    }

    /// <summary>
    /// A number that is not whole by type, the way the other apps write it: always with a decimal point
    /// (100.0, 0.25), never with an exponent.
    /// </summary>
    internal static string Number(double number)
    {
        if (!double.IsFinite(number)) throw new ArgumentException($"JSON cannot hold {number}");
        var written = number.ToString("R", CultureInfo.InvariantCulture);
        if (written.Contains('E', StringComparison.Ordinal))
        {
            written = number.ToString("0.#############################", CultureInfo.InvariantCulture);
        }
        return written.Contains('.', StringComparison.Ordinal) ? written : written + ".0";
    }

    /// <summary>A text between quotes, with what JSON cannot hold as it is written as an escape.</summary>
    internal static string Quote(string value)
    {
        var text = new StringBuilder(value.Length + 2);
        text.Append('"');
        foreach (var c in value)
        {
            switch (c)
            {
                case '"': text.Append("\\\""); break;
                case '\\': text.Append("\\\\"); break;
                case '\b': text.Append("\\b"); break;
                case '\f': text.Append("\\f"); break;
                case '\n': text.Append("\\n"); break;
                case '\r': text.Append("\\r"); break;
                case '\t': text.Append("\\t"); break;
                default:
                    if (c < 0x20) text.Append("\\u").Append(((int)c).ToString("x4", CultureInfo.InvariantCulture));
                    else text.Append(c);
                    break;
            }
        }
        return text.Append('"').ToString();
    }

    private static T Parsing<T>(string text, Func<JsonElement, T> read)
    {
        JsonDocument document;
        try
        {
            document = JsonDocument.Parse(text);
        }
        catch (JsonException)
        {
            throw new HueException.Api(0, Unexpected);
        }
        using (document)
        {
            return read(document.RootElement);
        }
    }
}
