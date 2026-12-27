using System.Net.Http.Headers;
using System.Net.Security;
using System.Net.Sockets;
using System.Security.Cryptography;
using System.Security.Cryptography.X509Certificates;
using System.Text;

namespace LightOfHuedot.Core;

public sealed record HttpResponse(int Status, string Body);

/// <summary>The one thing the API layer needs from the network, so tests can stand in for a bridge.</summary>
public interface IHueTransport
{
    string Host { get; }

    Task<HttpResponse> Request(
        string method,
        string path,
        string? body = null,
        IReadOnlyDictionary<string, string>? headers = null,
        int readTimeoutMs = HueTimeouts.DefaultReadMs,
        CancellationToken cancel = default);
}

public static class HueTimeouts
{
    public const int ConnectMs = 4_000;
    public const int DefaultReadMs = 5_000;
    public const int CommandReadMs = 3_000;
}

/// <summary>
/// Decides whether the certificate a bridge presents is acceptable.
///
/// A Hue Bridge's certificate is issued by the manufacturer's private authority for the bridge's id, and the
/// app connects by IP address, so the usual checks cannot pass. Instead the certificate is pinned: while
/// pairing (<c>expectedFingerprint</c> is null) whatever the bridge presents is recorded in
/// <see cref="SeenFingerprint"/> and stored once the user has pressed the bridge's button; from then on only
/// that exact certificate is accepted.
/// </summary>
public sealed class BridgeTrust(string? expectedFingerprint)
{
    private volatile string? _seenFingerprint;
    private volatile bool _mismatch;

    /// <summary>SHA-256 of the certificate most recently presented, as lowercase hex.</summary>
    public string? SeenFingerprint => _seenFingerprint;

    /// <summary>True when the last handshake was refused because the certificate was not the pinned one.</summary>
    public bool Mismatch => _mismatch;

    /// <summary>
    /// Looks at the certificate the other side presented, as DER, and says whether the connection may go on.
    /// No certificate at all is refused.
    /// </summary>
    public bool Accepts(byte[]? der)
    {
        if (der is null || der.Length == 0) return false;
        var fingerprint = FingerprintOf(der);
        _seenFingerprint = fingerprint;
        if (expectedFingerprint is not null && !string.Equals(fingerprint, expectedFingerprint, StringComparison.OrdinalIgnoreCase))
        {
            _mismatch = true;
            return false;
        }
        _mismatch = false;
        return true;
    }

    public static string FingerprintOf(byte[] der) => Convert.ToHexStringLower(SHA256.HashData(der));
}

/// <summary>
/// HTTPS to one bridge. The trust decision belongs to this connection only; nothing is changed for the rest
/// of the app.
/// </summary>
public sealed class HttpsTransport : IHueTransport, IDisposable
{
    private static readonly HttpRequestOptionsKey<RequestClock> ClockKey = new("LightOfHuedot.Clock");

    /// <summary>The time a request may still take; it is set again once its connection is open.</summary>
    private sealed class RequestClock(CancellationTokenSource source, int readTimeoutMs)
    {
        public void Connected()
        {
            try
            {
                source.CancelAfter(readTimeoutMs);
            }
            catch (ObjectDisposedException)
            {
                // The request ended while its connection was being opened.
            }
        }
    }

    // Kept for the life of the transport so connections are reused between commands.
    private readonly HttpClient _client;

    public HttpsTransport(string host, BridgeTrust trust)
    {
        Host = host;
        Trust = trust;
        var handler = new SocketsHttpHandler
        {
            UseProxy = false,
            UseCookies = false,
            AllowAutoRedirect = false,
            AutomaticDecompression = System.Net.DecompressionMethods.None,
            PooledConnectionIdleTimeout = TimeSpan.FromSeconds(30),
            ConnectTimeout = TimeSpan.FromMilliseconds(HueTimeouts.ConnectMs),
            SslOptions = new SslClientAuthenticationOptions
            {
                // The name and the chain cannot be checked for a bridge (see BridgeTrust); the pin decides.
                RemoteCertificateValidationCallback = (_, certificate, _, _) => Trust.Accepts(RawData(certificate)),
            },
            ConnectCallback = async (context, cancel) =>
            {
                var socket = new Socket(SocketType.Stream, ProtocolType.Tcp) { NoDelay = true };
                try
                {
                    await socket.ConnectAsync(context.DnsEndPoint, cancel).ConfigureAwait(false);
                    if (context.InitialRequestMessage.Options.TryGetValue(ClockKey, out var clock)) clock.Connected();
                    return new NetworkStream(socket, ownsSocket: true);
                }
                catch
                {
                    socket.Dispose();
                    throw;
                }
            },
        };
        _client = new HttpClient(handler, disposeHandler: true) { Timeout = Timeout.InfiniteTimeSpan };
    }

    public string Host { get; }

    public BridgeTrust Trust { get; }

    public async Task<HttpResponse> Request(
        string method,
        string path,
        string? body = null,
        IReadOnlyDictionary<string, string>? headers = null,
        int readTimeoutMs = HueTimeouts.DefaultReadMs,
        CancellationToken cancel = default)
    {
        using var limit = CancellationTokenSource.CreateLinkedTokenSource(cancel);
        // Until the connection is open the request has the time to connect as well; then only the time to answer.
        limit.CancelAfter(HueTimeouts.ConnectMs + readTimeoutMs);
        try
        {
            using var request = new HttpRequestMessage(new HttpMethod(method), $"https://{Host}{path}");
            request.Options.Set(ClockKey, new RequestClock(limit, readTimeoutMs));
            request.Headers.Accept.Add(new MediaTypeWithQualityHeaderValue("application/json"));
            if (headers is not null)
            {
                foreach (var (name, value) in headers) request.Headers.TryAddWithoutValidation(name, value);
            }
            if (body is not null)
            {
                request.Content = new ByteArrayContent(Encoding.UTF8.GetBytes(body));
                request.Content.Headers.ContentType = new MediaTypeHeaderValue("application/json");
            }
            using var response = await _client.SendAsync(request, HttpCompletionOption.ResponseContentRead, limit.Token)
                .ConfigureAwait(false);
            // Reading the answer to its end hands the connection back for the next request.
            var bytes = await response.Content.ReadAsByteArrayAsync(limit.Token).ConfigureAwait(false);
            return new HttpResponse((int)response.StatusCode, Encoding.UTF8.GetString(bytes));
        }
        catch (OperationCanceledException) when (cancel.IsCancellationRequested)
        {
            throw;
        }
        catch (Exception error) when (error is HttpRequestException or IOException or OperationCanceledException or SocketException)
        {
            if (Trust.Mismatch) throw new HueException.CertificateChanged();
            throw new HueException.Unreachable(error);
        }
    }

    public void Dispose() => _client.Dispose();

    private static byte[]? RawData(X509Certificate? certificate)
    {
        try
        {
            return certificate?.GetRawCertData();
        }
        catch (CryptographicException)
        {
            return null;
        }
    }
}
