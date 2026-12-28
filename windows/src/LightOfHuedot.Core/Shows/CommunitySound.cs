using System.Security.Cryptography;
using System.Text.RegularExpressions;

namespace LightOfHuedot.Core;

/// <summary>
/// The sound a show from the community gallery comes with, as its link names it: the file's name on the
/// website, its size and its SHA-256 (spec/community-sound.md, section 3).
///
/// Whatever arrives in a link is treated as something a stranger wrote. Only a name of the one plain form is
/// taken, so nothing but a file of the website's own folder of sounds can ever be asked for; the size says
/// when to stop reading, and the sum says whether what arrived is the file that was meant.
/// </summary>
public sealed partial record CommunitySound(string File, int Size, string Sum)
{
    /// <summary>Where the website serves the sounds. It is fixed here: nothing but the file's name comes from a link.</summary>
    public const string SoundsAt = "https://xfreebird.github.io/light-of-huedot/community/sounds/";
    public const int MaxNameCharacters = 64;

    /// <summary>5 MiB.</summary>
    public const int MaxBytes = 5 * 1024 * 1024;

    [GeneratedRegex(@"^[a-z0-9]+(-[a-z0-9]+)*\.(mp3|m4a)\z", RegexOptions.CultureInvariant)]
    private static partial Regex Name();

    [GeneratedRegex(@"^[1-9][0-9]{0,6}\z", RegexOptions.CultureInvariant)]
    private static partial Regex Bytes();

    [GeneratedRegex(@"^[0-9a-f]{64}\z", RegexOptions.CultureInvariant)]
    private static partial Regex Digest();

    /// <summary>The one address the file is fetched from.</summary>
    public string Address => SoundsAt + File;

    /// <summary>A sound from the three values as a link writes them, or null when one is missing or not as the contract says.</summary>
    public static CommunitySound? Checked(string? file, string? size, string? sum)
    {
        if (file is null || file.Length > MaxNameCharacters || !Name().IsMatch(file)) return null;
        if (size is null || !Bytes().IsMatch(size)) return null;
        var bytes = int.Parse(size, System.Globalization.CultureInfo.InvariantCulture);
        if (bytes > MaxBytes) return null;
        if (sum is null || !Digest().IsMatch(sum)) return null;
        return new CommunitySound(file, bytes, sum);
    }

    /// <summary>Whether these bytes are the file the link named: exactly as long, and with its SHA-256.</summary>
    public bool Is(byte[] bytes) =>
        bytes.Length == Size && string.Equals(Convert.ToHexStringLower(SHA256.HashData(bytes)), Sum, StringComparison.Ordinal);
}

/// <summary>Why a sound could not be fetched. The app shows one message for all of them.</summary>
public sealed class SoundFetchRefused(SoundFetchRefused.Reason why) : Exception(why.ToString())
{
    public enum Reason
    {
        /// <summary>Not an address of the website over HTTPS, or an answer that sends on to another host.</summary>
        NotAllowed,

        /// <summary>The website answered with something other than the file.</summary>
        NotFound,

        /// <summary>More bytes arrived than the link promised.</summary>
        TooLarge,

        /// <summary>No network, or the website does not answer.</summary>
        Unreachable,
    }

    public Reason Why { get; } = why;
}

/// <summary>
/// Fetches the sound of a community show from the website. This is the only time the app asks the website
/// for anything, and it happens only after the person chose to have the sound. In the app it is
/// <see cref="WebSoundFetcher"/>; tests put a stand-in here, so that none of them ever asks the real website.
/// </summary>
public interface ISoundFetcher
{
    /// <summary>
    /// The bytes at <paramref name="address"/>. Throws <see cref="SoundFetchRefused"/> when the file cannot be
    /// had, when the answer sends on to another host, and as soon as more than <paramref name="limit"/> bytes
    /// have arrived.
    /// </summary>
    Task<byte[]> Fetch(string address, int limit, CancellationToken cancel = default);
}

/// <summary>
/// The fetch over the network: HTTPS only, no cookies, no cache, nothing said about the person or the device,
/// no answer followed to another host or to plain HTTP, and not one byte read beyond the limit.
/// </summary>
public sealed class WebSoundFetcher : ISoundFetcher
{
    private const int MaxRedirects = 3;
    private static readonly TimeSpan Patience = TimeSpan.FromSeconds(60);

    public async Task<byte[]> Fetch(string address, int limit, CancellationToken cancel = default)
    {
        if (!Uri.TryCreate(address, UriKind.Absolute, out var at) || !Allowed(at, at)) throw new SoundFetchRefused(SoundFetchRefused.Reason.NotAllowed);
        using var handler = new SocketsHttpHandler
        {
            UseCookies = false,
            AllowAutoRedirect = false,
            UseProxy = true,
            Credentials = null,
            ConnectTimeout = TimeSpan.FromSeconds(15),
        };
        using var client = new HttpClient(handler) { Timeout = Patience };
        var first = at;
        try
        {
            for (var hop = 0; hop <= MaxRedirects; hop++)
            {
                using var request = new HttpRequestMessage(HttpMethod.Get, at);
                request.Headers.CacheControl = new System.Net.Http.Headers.CacheControlHeaderValue { NoCache = true, NoStore = true };
                using var answer = await client.SendAsync(request, HttpCompletionOption.ResponseHeadersRead, cancel).ConfigureAwait(false);
                var status = (int)answer.StatusCode;
                if (status is >= 300 and < 400 && answer.Headers.Location is { } onward)
                {
                    var next = onward.IsAbsoluteUri ? onward : new Uri(at, onward);
                    // The website may move a file within itself. It is never followed to another host or to plain HTTP.
                    if (!Allowed(next, first)) throw new SoundFetchRefused(SoundFetchRefused.Reason.NotAllowed);
                    at = next;
                    continue;
                }
                if (status != 200) throw new SoundFetchRefused(SoundFetchRefused.Reason.NotFound);
                if (answer.Content.Headers.ContentLength is { } said && said > limit) throw new SoundFetchRefused(SoundFetchRefused.Reason.TooLarge);
                var body = await answer.Content.ReadAsStreamAsync(cancel).ConfigureAwait(false);
                return await ReadUpTo(body, limit, cancel).ConfigureAwait(false);
            }
            throw new SoundFetchRefused(SoundFetchRefused.Reason.NotAllowed);
        }
        catch (Exception error) when (error is HttpRequestException or IOException or OperationCanceledException)
        {
            throw new SoundFetchRefused(SoundFetchRefused.Reason.Unreachable);
        }
    }

    /// <summary>Reads a stream to its end, and gives up the moment it holds more than <paramref name="limit"/> bytes.</summary>
    public static async Task<byte[]> ReadUpTo(Stream body, int limit, CancellationToken cancel = default)
    {
        using var kept = new MemoryStream();
        var buffer = new byte[64 * 1024];
        while (true)
        {
            var read = await body.ReadAsync(buffer, cancel).ConfigureAwait(false);
            if (read <= 0) return kept.ToArray();
            if (kept.Length + read > limit) throw new SoundFetchRefused(SoundFetchRefused.Reason.TooLarge);
            kept.Write(buffer, 0, read);
        }
    }

    /// <summary>Whether an address may be asked: HTTPS, on the host the fetch began with, with no name or password in it.</summary>
    public static bool Allowed(Uri address, Uri first) =>
        address.Scheme == Uri.UriSchemeHttps &&
        string.Equals(address.Host, first.Host, StringComparison.OrdinalIgnoreCase) &&
        address.Port == first.Port &&
        address.UserInfo.Length == 0;
}
