using System.Text.Json;

namespace LightOfHuedot.Core;

/// <summary>
/// What the app remembers about a place it handed over to the bridge: the place, the show, the mark, when the
/// show started, and what the lights were before it. <c>Handed</c> is true once the bridge has confirmed that
/// it took the show; <c>SceneId</c> is the app's scene in that room; <c>Replaced</c> are the marks this one took
/// the place of, which the bridge may still show (older versions wrote none).
/// </summary>
public sealed record CarriedPlace(
    HueGroup Place,
    string ShowId,
    string Mark,
    long StartedAtMs,
    IReadOnlyList<HueLight> Before,
    string? SceneId = null,
    bool Handed = false,
    IReadOnlyList<string>? Replaced = null)
{
    public static string Encode(IReadOnlyList<CarriedPlace> places) => HueJson.Encode(places.Select(place => (object?)new JsonMap
    {
        ["bridge"] = place.Place.BridgeId,
        ["place"] = place.Place.Id,
        ["name"] = place.Place.Name,
        ["kind"] = place.Place.Kind.ToString(),
        ["lights"] = place.Place.LightIds.Select(id => (object?)id).ToList(),
        ["group"] = place.Place.GroupedLightId,
        ["show"] = place.ShowId,
        ["mark"] = place.Mark,
        ["started"] = (double)place.StartedAtMs,
        ["scene"] = place.SceneId,
        ["handed"] = place.Handed,
        ["replaced"] = (place.Replaced ?? []).Select(mark => (object?)mark).ToList(),
        ["before"] = place.Before.Select(light => (object?)new JsonMap
        {
            ["id"] = light.Id,
            ["name"] = light.Name,
            ["device"] = light.DeviceId,
            ["dimming"] = light.SupportsDimming,
            ["color"] = light.SupportsColor,
            ["temperature"] = light.SupportsColorTemperature,
            ["min"] = (double)light.MirekMin,
            ["max"] = (double)light.MirekMax,
            ["on"] = light.IsOn,
            ["brightness"] = light.Brightness,
            ["x"] = light.X,
            ["y"] = light.Y,
            ["mirek"] = light.Mirek is { } mirek ? (double)mirek : null,
        }).ToList(),
    }).ToList());

    /// <summary>Reads what <see cref="Encode"/> wrote. What cannot be read is left out, never guessed.</summary>
    public static IReadOnlyList<CarriedPlace> Parse(string? text)
    {
        var places = new List<CarriedPlace>();
        if (string.IsNullOrEmpty(text)) return places;
        try
        {
            using var document = JsonDocument.Parse(text);
            if (document.RootElement.ValueKind != JsonValueKind.Array) return places;
            foreach (var item in document.RootElement.EnumerateArray())
            {
                if (item.ValueKind != JsonValueKind.Object) continue;
                var bridge = JsonRead.Text(item, "bridge");
                var id = JsonRead.Text(item, "place");
                var show = JsonRead.Text(item, "show");
                var mark = JsonRead.Text(item, "mark");
                if (bridge is null || id is null || show is null || mark is null) continue;
                var lights = JsonRead.Items(item, "lights")
                    .Where(light => light.ValueKind == JsonValueKind.String)
                    .Select(light => light.GetString()!)
                    .ToList();
                var kind = Enum.TryParse<GroupKind>(JsonRead.Text(item, "kind"), out var read) ? read : GroupKind.Room;
                var place = new HueGroup(id, JsonRead.Text(item, "name") ?? L10n.PlaceRoom, kind, lights, JsonRead.Text(item, "group"), bridge);
                var before = new List<HueLight>();
                foreach (var light in JsonRead.Items(item, "before"))
                {
                    if (light.ValueKind != JsonValueKind.Object || JsonRead.Text(light, "id") is not { } lightId) continue;
                    before.Add(new HueLight(
                        lightId,
                        JsonRead.Text(light, "name") ?? L10n.HueLight,
                        JsonRead.Text(light, "device") ?? "",
                        JsonRead.Bool(light, "dimming", false),
                        JsonRead.Bool(light, "color", false),
                        JsonRead.Bool(light, "temperature", false),
                        JsonRead.Int(light, "min", 153),
                        JsonRead.Int(light, "max", 500),
                        JsonRead.Bool(light, "on", false),
                        JsonRead.Number(light, "brightness") ?? 0.0,
                        JsonRead.Number(light, "x"),
                        JsonRead.Number(light, "y"),
                        JsonRead.Number(light, "mirek") is { } mirek ? (int)mirek : null));
                }
                places.Add(new CarriedPlace(
                    place,
                    show,
                    mark,
                    (long)(JsonRead.Number(item, "started") ?? 0.0),
                    before,
                    JsonRead.Text(item, "scene"),
                    JsonRead.Bool(item, "handed", false),
                    JsonRead.Items(item, "replaced")
                        .Where(old => old.ValueKind == JsonValueKind.String)
                        .Select(old => old.GetString()!)
                        .ToList()));
            }
        }
        catch (JsonException)
        {
            // What cannot be read was not handed over as far as the app knows.
        }
        return places;
    }
}
