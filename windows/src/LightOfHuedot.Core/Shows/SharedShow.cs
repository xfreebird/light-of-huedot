using System.Globalization;
using System.IO.Compression;
using System.Text;
using System.Text.Json;
using System.Text.RegularExpressions;

namespace LightOfHuedot.Core;

/// <summary>
/// A show as a link carries it: its name and its steps, and nothing else. The contract is
/// <c>spec/show-link.md</c>; the reference is <c>tools/show_link.py</c>, and the tests read the vectors it
/// writes.
/// </summary>
public sealed record SharedShow(string Name, IReadOnlyList<TimelineStep> Steps)
{
    /// <summary>
    /// The show as one of the user's own, under <paramref name="id"/>, after the same clean-up as a show from
    /// the editor. An empty name becomes the default name for a new show.
    /// </summary>
    public CustomShow ToCustomShow(string id) => new CustomShow(id, Name, Steps).Sanitized();
}

/// <summary>Why a text was not taken for a show. The app shows one message for all of them.</summary>
public sealed class ShowLinkRefused(string reason) : Exception(reason);

public static partial class ShowLinkCodec
{
    public const string WebPrefix = "https://xfreebird.github.io/light-of-huedot/show/#";
    public const string AppPrefix = "lightofhuedot://import/";

    /// <summary>The format version: the first character of every token.</summary>
    public const char Version = '1';
    public const int MaxTokenCharacters = 16_384;
    public const int MaxJsonBytes = 65_536;

    /// <summary>Where a token is looked for, and the character that opens a sound's parameters after it there.</summary>
    private static readonly (string Prefix, char Opener)[] Forms = [(WebPrefix, '&'), (AppPrefix, '?'), ("/show/#", '&'), ("import/", '?')];

    [GeneratedRegex("^1[A-Za-z0-9_-]{8,}", RegexOptions.CultureInvariant)]
    private static partial Regex TokenAtStart();

    [GeneratedRegex("^1[A-Za-z0-9_-]{8,}$", RegexOptions.CultureInvariant)]
    private static partial Regex WholeToken();

    // region Writing

    /// <summary>The token that holds <paramref name="show"/>'s name and steps.</summary>
    public static string Encode(CustomShow show)
    {
        var raw = Encoding.UTF8.GetBytes(CompactJson(show));
        using var packed = new MemoryStream();
        using (var squeezer = new DeflateStream(packed, CompressionLevel.SmallestSize, leaveOpen: true))
        {
            squeezer.Write(raw);
        }
        return Version + Convert.ToBase64String(packed.ToArray()).TrimEnd('=').Replace('+', '-').Replace('/', '_');
    }

    /// <summary>The link Share hands out: it opens a page that shows the show and offers to open the app.</summary>
    public static string WebLink(CustomShow show) => WebPrefix + Encode(show);

    /// <summary>The link the button on that page opens.</summary>
    public static string AppLink(CustomShow show) => AppPrefix + Encode(show);

    /// <summary>What Share hands to the system: one line of text, then the web link.</summary>
    public static string ShareText(CustomShow show) => L10n.ShareMessage(show.Name) + "\n" + WebLink(show);

    /// <summary>The JSON inside a token: milliseconds as whole numbers, colours with at most three decimals.</summary>
    internal static string CompactJson(CustomShow show)
    {
        var json = new StringBuilder();
        json.Append("{\"n\":").Append(HueJson.Quote(show.Name)).Append(",\"s\":[");
        for (var index = 0; index < show.Steps.Count; index++)
        {
            var step = show.Steps[index];
            if (index > 0) json.Append(',');
            json.Append('[').Append(Whole(step.DurationMs)).Append(',').Append(Whole(step.FadeMs)).Append(",[");
            for (var c = 0; c < step.Colors.Count; c++)
            {
                var color = step.Colors[c];
                if (c > 0) json.Append(',');
                json.Append('[').Append(Short(color.Hue)).Append(',').Append(Short(color.Saturation)).Append(',')
                    .Append(Short(color.Brightness)).Append(']');
            }
            json.Append("]]");
        }
        return json.Append("]}").ToString();
    }

    private static string Whole(double value) =>
        ((long)Math.Round(double.IsFinite(value) ? value : 0.0, MidpointRounding.ToEven)).ToString(CultureInfo.InvariantCulture);

    /// <summary>At most three decimals, and no trailing zeros: 0.5, 1, 0.083.</summary>
    internal static string Short(double value)
    {
        var text = Math.Round(double.IsFinite(value) ? value : 0.0, 3, MidpointRounding.ToEven)
            .ToString("0.###", CultureInfo.InvariantCulture);
        return text is "" or "-0" ? "0" : text;
    }

    // endregion

    // region Reading

    /// <summary>The token inside a web link, an app link, or a bare token, with anything around it ignored.</summary>
    public static string TokenOf(string? text) => LinkIn(text).Token;

    /// <summary>
    /// What a text holds: the token, the character that would open a sound's parameters after it (none for a
    /// bare token, which has no parameters), and the text that follows the token.
    /// </summary>
    private static (string Token, char? Opener, string After) LinkIn(string? text)
    {
        var trimmed = (text ?? "").Trim();
        foreach (var (prefix, opener) in Forms)
        {
            var at = trimmed.IndexOf(prefix, StringComparison.Ordinal);
            if (at < 0) continue;
            var found = TokenAtStart().Match(trimmed, at + prefix.Length, trimmed.Length - at - prefix.Length);
            if (found.Success) return (found.Value, opener, trimmed[(found.Index + found.Length)..]);
        }
        if (WholeToken().IsMatch(trimmed)) return (trimmed, null, "");
        throw new ShowLinkRefused("no token");
    }

    /// <summary>
    /// The sound a link names beside its show (spec/community-sound.md, section 3), or null. It never
    /// refuses: a link whose sound is incomplete or badly written is a link without a sound, and its show is
    /// read as before.
    ///
    /// The parameters open straight after the token, with "&amp;" in a web link and "?" in an app link. They
    /// are the characters from there up to the first that is not a small letter, a digit, ".", "-", "=" or
    /// "&amp;", without the full stops at their end (a sentence may end after a link). Nothing is decoded and
    /// nothing is trimmed: "%2D" is three characters and not a hyphen.
    /// </summary>
    public static CommunitySound? SoundOf(string? text)
    {
        char? opener;
        string rest;
        try
        {
            (_, opener, rest) = LinkIn(text);
        }
        catch (ShowLinkRefused)
        {
            return null;
        }
        if (opener is null || rest.Length == 0 || rest[0] != opener) return null;
        var end = 1;
        while (end < rest.Length && rest[end] is >= 'a' and <= 'z' or >= '0' and <= '9' or '.' or '-' or '=' or '&') end++;
        string? file = null, size = null, sum = null;
        foreach (var piece in rest[1..end].TrimEnd('.').Split('&'))
        {
            var cut = piece.IndexOf('=');
            var name = cut < 0 ? piece : piece[..cut];
            var value = cut < 0 ? "" : piece[(cut + 1)..];
            // Any other name is passed over; one of the three twice is a link without a sound.
            switch (name)
            {
                case "sound":
                    if (file is not null) return null;
                    file = value;
                    break;
                case "size":
                    if (size is not null) return null;
                    size = value;
                    break;
                case "sum":
                    if (sum is not null) return null;
                    sum = value;
                    break;
            }
        }
        return CommunitySound.Checked(file, size, sum);
    }

    /// <summary>Whether <paramref name="text"/> holds something that looks like a show link; it may still not decode.</summary>
    public static bool LooksLikeLink(string? text)
    {
        try
        {
            TokenOf(text);
            return true;
        }
        catch (ShowLinkRefused)
        {
            return false;
        }
    }

    /// <summary>
    /// The show a web link, an app link or a bare token holds. The text is treated as something a stranger
    /// wrote: whatever is out of range is brought into range, what cannot be read is skipped, and a text that
    /// holds no show at all is refused with <see cref="ShowLinkRefused"/>.
    /// </summary>
    public static SharedShow Decode(string? text)
    {
        var token = TokenOf(text);
        if (token.Length > MaxTokenCharacters) throw new ShowLinkRefused("token too long");
        if (token[0] != Version) throw new ShowLinkRefused("unknown version");

        byte[] raw;
        try
        {
            raw = Inflate(FromBase64Url(token[1..]));
        }
        catch (Exception error) when (error is FormatException or InvalidDataException or IOException)
        {
            throw new ShowLinkRefused("unreadable: " + error.Message);
        }

        JsonDocument document;
        try
        {
            // A strict reader: text that is not UTF-8 is refused, not patched up.
            var json = new UTF8Encoding(encoderShouldEmitUTF8Identifier: false, throwOnInvalidBytes: true).GetString(raw);
            document = JsonDocument.Parse(json, new JsonDocumentOptions { MaxDepth = 64 });
        }
        catch (Exception error) when (error is JsonException or ArgumentException)
        {
            throw new ShowLinkRefused("unreadable: " + error.Message);
        }

        using (document)
        {
            var root = document.RootElement;
            if (root.ValueKind != JsonValueKind.Object ||
                !root.TryGetProperty("s", out var list) || list.ValueKind != JsonValueKind.Array)
            {
                throw new ShowLinkRefused("not a show");
            }
            var name = root.TryGetProperty("n", out var n) && n.ValueKind == JsonValueKind.String ? n.GetString() ?? "" : "";
            name = CutToCharacters(name.Trim(), CustomShow.MaxNameLength);

            var steps = new List<TimelineStep>();
            var read = 0;
            foreach (var item in list.EnumerateArray())
            {
                if (read++ >= CustomShow.MaxSteps) break;
                if (item.ValueKind != JsonValueKind.Array || item.GetArrayLength() < 3) continue;
                if (Finite(item[0]) is not { } rawDuration || Finite(item[1]) is not { } rawFade) continue;
                if (item[2].ValueKind != JsonValueKind.Array) continue;
                var duration = Math.Clamp(rawDuration, CustomShow.MinDurationMs, CustomShow.MaxDurationMs);
                var fade = Math.Clamp(rawFade, 0.0, duration);
                var colors = new List<StepColor>();
                foreach (var colour in item[2].EnumerateArray())
                {
                    if (colour.ValueKind == JsonValueKind.Array && colour.GetArrayLength() >= 3 &&
                        Finite(colour[0]) is { } hue && Finite(colour[1]) is { } saturation && Finite(colour[2]) is { } brightness)
                    {
                        colors.Add(new StepColor(Math.Clamp(hue, 0.0, 1.0), Math.Clamp(saturation, 0.0, 1.0), Math.Clamp(brightness, 0.0, 1.0)));
                    }
                    if (colors.Count == CustomShow.MaxColors) break;
                }
                if (colors.Count > 0) steps.Add(new TimelineStep(duration, fade, colors));
            }
            if (steps.Count == 0) throw new ShowLinkRefused("no steps");
            return new SharedShow(name, steps);
        }
    }

    /// <summary>A number that is neither true nor false, nor too large to be a number at all.</summary>
    private static double? Finite(JsonElement value) =>
        value.ValueKind == JsonValueKind.Number && value.TryGetDouble(out var number) && double.IsFinite(number) ? number : null;

    private static byte[] FromBase64Url(string body)
    {
        var standard = body.Replace('-', '+').Replace('_', '/');
        return (standard.Length % 4) switch
        {
            0 => Convert.FromBase64String(standard),
            2 => Convert.FromBase64String(standard + "=="),
            3 => Convert.FromBase64String(standard + "="),
            _ => throw new FormatException("not base64url"),
        };
    }

    /// <summary>Raw DEFLATE (RFC 1951) opened again, refusing as soon as it gives more than a show can need.</summary>
    private static byte[] Inflate(byte[] packed)
    {
        using var opener = new DeflateStream(new MemoryStream(packed), CompressionMode.Decompress);
        using var raw = new MemoryStream();
        var buffer = new byte[8_192];
        while (true)
        {
            var read = opener.Read(buffer, 0, buffer.Length);
            if (read <= 0) break;
            if (raw.Length + read > MaxJsonBytes) throw new ShowLinkRefused("too large");
            raw.Write(buffer, 0, read);
        }
        return raw.ToArray();
    }

    /// <summary>The first <paramref name="count"/> characters of <paramref name="text"/>, counted as Unicode code points.</summary>
    private static string CutToCharacters(string text, int count)
    {
        var kept = 0;
        var index = 0;
        while (index < text.Length && kept < count)
        {
            index += char.IsHighSurrogate(text[index]) && index + 1 < text.Length && char.IsLowSurrogate(text[index + 1]) ? 2 : 1;
            kept += 1;
        }
        return text[..index];
    }

    // endregion
}

/// <summary>
/// The link to a show's screen: <c>lightofhuedot://show/&lt;id&gt;</c>. It is the same in the other apps.
///
/// A link only ever opens the screen. It never starts the show, because a link can come from anywhere (a web
/// page, a message, another app) and some shows flash.
/// </summary>
public static class ShowLink
{
    public const string Scheme = "lightofhuedot";
    public const string Host = "show";

    public static string ForShow(string showId) => $"{Scheme}://{Host}/{Uri.EscapeDataString(showId)}";

    /// <summary>The show id in <paramref name="link"/>, or null when it is not a link to a show.</summary>
    public static string? ShowId(string? link)
    {
        if (link is null) return null;
        // What a link may not hold as it is written: a link with any of it is not one of ours.
        foreach (var c in link)
        {
            if (char.IsWhiteSpace(c) || char.IsControl(c) || c is '"' or '<' or '>' or '\\' or '^' or '`' or '{' or '|' or '}') return null;
        }
        if (!Uri.TryCreate(link, UriKind.Absolute, out var uri)) return null;
        if (!string.Equals(uri.Scheme, Scheme, StringComparison.OrdinalIgnoreCase) ||
            !string.Equals(uri.Host, Host, StringComparison.OrdinalIgnoreCase))
        {
            return null;
        }
        var id = Uri.UnescapeDataString(uri.AbsolutePath);
        if (id.StartsWith('/')) id = id[1..];
        if (id.EndsWith('/')) id = id[..^1];
        return id.Length > 0 && !id.Contains('/') ? id : null;
    }
}
