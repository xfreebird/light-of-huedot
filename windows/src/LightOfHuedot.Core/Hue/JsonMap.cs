using System.Collections;
using System.Text.Json;
using System.Globalization;

namespace LightOfHuedot.Core;

/// <summary>
/// A JSON object in the making: names and values in the order they were put in, which is the order they are
/// written in. Values are maps, lists, strings, numbers, booleans or null.
/// </summary>
public sealed class JsonMap : IEnumerable<KeyValuePair<string, object?>>
{
    private readonly OrderedDictionary<string, object?> _items = new();

    public JsonMap()
    {
    }

    public JsonMap(JsonMap other)
    {
        foreach (var (name, value) in other) _items[name] = value;
    }

    /// <summary>Writing to a name that is already there keeps its place.</summary>
    public object? this[string name]
    {
        get => _items.TryGetValue(name, out var value) ? value : null;
        set => _items[name] = value;
    }

    public int Count => _items.Count;

    public IEnumerable<string> Keys => _items.Keys;

    public bool ContainsKey(string name) => _items.ContainsKey(name);

    public void Add(string name, object? value) => _items.Add(name, value);

    public IEnumerator<KeyValuePair<string, object?>> GetEnumerator() => _items.GetEnumerator();

    IEnumerator IEnumerable.GetEnumerator() => GetEnumerator();

    public override string ToString() => HueJson.Encode(this);
}

/// <summary>
/// Reading values out of parsed JSON the forgiving way the other apps do: a number written as text still
/// counts as a number, and what is missing or null is simply not there.
/// </summary>
internal static class JsonRead
{
    public static JsonElement? Member(JsonElement source, string name) =>
        source.ValueKind == JsonValueKind.Object && source.TryGetProperty(name, out var value) && value.ValueKind != JsonValueKind.Null
            ? value
            : null;

    public static JsonElement? Object(JsonElement? source, string name) =>
        source is { } element && Member(element, name) is { ValueKind: JsonValueKind.Object } found ? found : null;

    /// <summary>The items of the list called <paramref name="name"/>; none when there is no such list.</summary>
    public static IEnumerable<JsonElement> Items(JsonElement? source, string name)
    {
        if (source is { } element && Member(element, name) is { ValueKind: JsonValueKind.Array } list)
        {
            foreach (var item in list.EnumerateArray()) yield return item;
        }
    }

    /// <summary>A text field, or null when it is missing, JSON null or (unless allowed) empty.</summary>
    public static string? Text(JsonElement? source, string name, bool allowEmpty = false)
    {
        if (source is not { } element || Member(element, name) is not { } value) return null;
        var text = value.ValueKind switch
        {
            JsonValueKind.String => value.GetString(),
            JsonValueKind.True => "true",
            JsonValueKind.False => "false",
            _ => value.GetRawText(),
        };
        return string.IsNullOrEmpty(text) && !allowEmpty ? null : text;
    }

    public static double? Number(JsonElement? source, string name)
    {
        if (source is not { } element || Member(element, name) is not { } value) return null;
        double number;
        if (value.ValueKind == JsonValueKind.Number)
        {
            if (!value.TryGetDouble(out number)) return null;
        }
        else if (value.ValueKind != JsonValueKind.String ||
                 !double.TryParse(value.GetString(), NumberStyles.Float, CultureInfo.InvariantCulture, out number))
        {
            return null;
        }
        return double.IsNaN(number) ? null : number;
    }

    public static int Int(JsonElement? source, string name, int fallback)
    {
        var number = Number(source, name);
        return number is { } value && double.IsFinite(value) ? (int)Math.Clamp(value, int.MinValue, int.MaxValue) : fallback;
    }

    public static bool Bool(JsonElement? source, string name, bool fallback)
    {
        if (source is not { } element || Member(element, name) is not { } value) return fallback;
        return value.ValueKind switch
        {
            JsonValueKind.True => true,
            JsonValueKind.False => false,
            JsonValueKind.String when string.Equals(value.GetString(), "true", StringComparison.OrdinalIgnoreCase) => true,
            JsonValueKind.String when string.Equals(value.GetString(), "false", StringComparison.OrdinalIgnoreCase) => false,
            _ => fallback,
        };
    }
}
