using System.Net;
using System.Net.NetworkInformation;
using System.Net.Sockets;
using System.Text;

namespace LightOfHuedot.Core;

/// <summary>A bridge as it announces itself on the local network. Only what the announcement itself says.</summary>
public sealed record AnnouncedBridge(string Address, string? BridgeId, string? ModelId);

/// <summary>Where announcements of bridges on the local network come from, so tests can stand in for the network.</summary>
public interface IBridgeAnnouncements
{
    /// <summary>Calls <paramref name="heard"/> for every announcement, on any thread, until <paramref name="cancel"/>.</summary>
    Task Listen(Action<AnnouncedBridge> heard, CancellationToken cancel);
}

/// <summary>
/// The few parts of multicast DNS (RFC 6762) and DNS service discovery (RFC 6763) the app needs: asking who
/// offers <c>_hue._tcp</c> and reading the answers.
/// </summary>
public static class MdnsMessage
{
    public const string HueService = "_hue._tcp.local";

    private const ushort TypeA = 1;
    private const ushort TypePtr = 12;
    private const ushort TypeTxt = 16;
    private const ushort TypeSrv = 33;
    private const int MaxPointerJumps = 16;

    /// <summary>
    /// A question for the pointer records of <paramref name="service"/>. With <paramref name="unicastResponse"/>
    /// the answer is asked for directly, to the port the question came from.
    /// </summary>
    public static byte[] BuildQuery(string service = HueService, bool unicastResponse = true)
    {
        var packet = new List<byte>(64)
        {
            0, 0, // id
            0, 0, // flags: a standard query
            0, 1, // one question
            0, 0, 0, 0, 0, 0,
        };
        foreach (var label in service.Split('.', StringSplitOptions.RemoveEmptyEntries))
        {
            var bytes = Encoding.UTF8.GetBytes(label);
            if (bytes.Length > 63) throw new ArgumentException("A label of a service name is at most 63 bytes", nameof(service));
            packet.Add((byte)bytes.Length);
            packet.AddRange(bytes);
        }
        packet.Add(0);
        packet.Add(0);
        packet.Add((byte)TypePtr);
        packet.Add((byte)(unicastResponse ? 0x80 : 0x00));
        packet.Add(1); // class IN
        return packet.ToArray();
    }

    /// <summary>
    /// The bridges an answer names. <paramref name="senderAddress"/> is where the answer came from; it is the
    /// bridge's address when the answer carries none. A packet that cannot be read names no bridges.
    /// </summary>
    public static IReadOnlyList<AnnouncedBridge> ParseBridges(ReadOnlySpan<byte> packet, string? senderAddress, string service = HueService)
    {
        var bridges = new List<AnnouncedBridge>();
        if (packet.Length < 12) return bridges;
        // Only answers count: a question asked by another device names no bridge.
        if ((packet[2] & 0x80) == 0) return bridges;
        var questions = (packet[4] << 8) | packet[5];
        var records = ((packet[6] << 8) | packet[7]) + ((packet[8] << 8) | packet[9]) + ((packet[10] << 8) | packet[11]);
        var at = 12;
        for (var question = 0; question < questions; question++)
        {
            if (ReadName(packet, ref at) is null || at + 4 > packet.Length) return bridges;
            at += 4;
        }

        var instances = new List<string>();
        var targets = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
        var texts = new Dictionary<string, Dictionary<string, string>>(StringComparer.OrdinalIgnoreCase);
        var addresses = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
        var suffix = "." + service;

        void Instance(string name)
        {
            if (!instances.Contains(name, StringComparer.OrdinalIgnoreCase)) instances.Add(name);
        }

        for (var record = 0; record < records; record++)
        {
            var name = ReadName(packet, ref at);
            if (name is null || at + 10 > packet.Length) break;
            var type = (ushort)((packet[at] << 8) | packet[at + 1]);
            var length = (packet[at + 8] << 8) | packet[at + 9];
            at += 10;
            if (at + length > packet.Length) break;
            var data = at;
            at += length;
            switch (type)
            {
                case TypePtr when string.Equals(name, service, StringComparison.OrdinalIgnoreCase):
                    if (ReadName(packet[..(data + length)], ref data) is { } instance) Instance(instance);
                    break;
                case TypeSrv when length > 6 && name.EndsWith(suffix, StringComparison.OrdinalIgnoreCase):
                    var targetAt = data + 6;
                    if (ReadName(packet[..(data + length)], ref targetAt) is { } target)
                    {
                        targets[name] = target;
                        Instance(name);
                    }
                    break;
                case TypeTxt when name.EndsWith(suffix, StringComparison.OrdinalIgnoreCase):
                    texts[name] = ReadTexts(packet.Slice(data, length));
                    Instance(name);
                    break;
                case TypeA when length == 4:
                    addresses[name] = new IPAddress(packet.Slice(data, 4)).ToString();
                    break;
            }
        }

        foreach (var instance in instances)
        {
            string? address = null;
            if (targets.TryGetValue(instance, out var host)) addresses.TryGetValue(host, out address);
            address ??= senderAddress;
            if (string.IsNullOrEmpty(address)) continue;
            texts.TryGetValue(instance, out var attributes);
            string? Attribute(string key) =>
                attributes is not null && attributes.TryGetValue(key, out var value) && value.Length > 0 ? value : null;
            bridges.Add(new AnnouncedBridge(address, Attribute("bridgeid")?.ToLowerInvariant(), Attribute("modelid")));
        }
        return bridges;
    }

    /// <summary>The "key=value" strings of a text record; keys are compared without regard to case.</summary>
    private static Dictionary<string, string> ReadTexts(ReadOnlySpan<byte> data)
    {
        var attributes = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
        var at = 0;
        while (at < data.Length)
        {
            var length = data[at];
            at += 1;
            if (at + length > data.Length) break;
            var entry = Encoding.UTF8.GetString(data.Slice(at, length));
            at += length;
            var equals = entry.IndexOf('=');
            if (equals > 0) attributes.TryAdd(entry[..equals], entry[(equals + 1)..]);
        }
        return attributes;
    }

    /// <summary>
    /// A name at <paramref name="at"/>, labels joined with dots, following the pointers that let a packet say
    /// a name once and refer to it afterwards. Null when the packet is damaged.
    /// </summary>
    private static string? ReadName(ReadOnlySpan<byte> packet, ref int at)
    {
        var name = new StringBuilder();
        var cursor = at;
        var jumps = 0;
        var jumped = false;
        while (true)
        {
            if (cursor >= packet.Length) return null;
            var length = packet[cursor];
            if (length == 0)
            {
                cursor += 1;
                break;
            }
            if ((length & 0xC0) == 0xC0)
            {
                if (cursor + 1 >= packet.Length || ++jumps > MaxPointerJumps) return null;
                var target = ((length & 0x3F) << 8) | packet[cursor + 1];
                if (!jumped) at = cursor + 2;
                jumped = true;
                cursor = target;
                continue;
            }
            if ((length & 0xC0) != 0 || cursor + 1 + length > packet.Length) return null;
            if (name.Length > 0) name.Append('.');
            name.Append(Encoding.UTF8.GetString(packet.Slice(cursor + 1, length)));
            if (name.Length > 1_024) return null;
            cursor += 1 + length;
        }
        if (!jumped) at = cursor;
        return name.ToString();
    }
}

/// <summary>
/// Asks the local network which Hue Bridges are on it and passes on what answers. The question goes out on
/// every network the computer is on, and again every little while, because an answer can get lost and a
/// firewall lets answers in only for a moment after a question went out.
/// </summary>
public sealed class MdnsListener : IBridgeAnnouncements
{
    private static readonly IPEndPoint Everyone = new(IPAddress.Parse("224.0.0.251"), 5353);

    /// <summary>When the question is asked, in milliseconds after listening started; then every two seconds.</summary>
    private static readonly int[] FirstQuestionsMs = [0, 500, 1_500];
    private const int LaterQuestionsEveryMs = 2_000;

    public async Task Listen(Action<AnnouncedBridge> heard, CancellationToken cancel)
    {
        var sockets = Open();
        if (sockets.Count == 0) return;
        try
        {
            var receiving = sockets.Select(socket => Receive(socket, heard, cancel)).ToList();
            var query = MdnsMessage.BuildQuery();
            var asked = 0;
            var elapsed = 0;
            while (!cancel.IsCancellationRequested)
            {
                foreach (var socket in sockets)
                {
                    try
                    {
                        await socket.SendToAsync(query, SocketFlags.None, Everyone, cancel).ConfigureAwait(false);
                    }
                    catch (SocketException)
                    {
                        // This network does not take the question; the others may.
                    }
                }
                asked += 1;
                var next = asked < FirstQuestionsMs.Length ? FirstQuestionsMs[asked] : elapsed + LaterQuestionsEveryMs;
                await Task.Delay(next - elapsed, cancel).ConfigureAwait(false);
                elapsed = next;
            }
            await Task.WhenAll(receiving).ConfigureAwait(false);
        }
        catch (OperationCanceledException)
        {
            // Listening ends when nobody wants to hear more.
        }
        finally
        {
            foreach (var socket in sockets) socket.Dispose();
        }
    }

    private static async Task Receive(Socket socket, Action<AnnouncedBridge> heard, CancellationToken cancel)
    {
        var buffer = new byte[9_000];
        while (!cancel.IsCancellationRequested)
        {
            try
            {
                var received = await socket
                    .ReceiveFromAsync(buffer, SocketFlags.None, new IPEndPoint(IPAddress.Any, 0), cancel)
                    .ConfigureAwait(false);
                var sender = (received.RemoteEndPoint as IPEndPoint)?.Address;
                var from = sender is { AddressFamily: AddressFamily.InterNetwork } ? sender.ToString() : null;
                foreach (var bridge in MdnsMessage.ParseBridges(buffer.AsSpan(0, received.ReceivedBytes), from)) heard(bridge);
            }
            catch (OperationCanceledException)
            {
                return;
            }
            catch (ObjectDisposedException)
            {
                return;
            }
            catch (SocketException)
            {
                // One answer that could not be read; the next may be fine.
                if (cancel.IsCancellationRequested) return;
            }
        }
    }

    /// <summary>One socket per IPv4 address of every network that is up and carries multicast.</summary>
    private static List<Socket> Open()
    {
        var sockets = new List<Socket>();
        IEnumerable<NetworkInterface> interfaces;
        try
        {
            interfaces = NetworkInterface.GetAllNetworkInterfaces();
        }
        catch (NetworkInformationException)
        {
            interfaces = [];
        }
        foreach (var network in interfaces)
        {
            try
            {
                if (network.OperationalStatus != OperationalStatus.Up || !network.SupportsMulticast) continue;
                if (network.NetworkInterfaceType is NetworkInterfaceType.Loopback or NetworkInterfaceType.Tunnel) continue;
                foreach (var address in network.GetIPProperties().UnicastAddresses)
                {
                    if (address.Address.AddressFamily != AddressFamily.InterNetwork) continue;
                    if (TryOpen(address.Address) is { } socket) sockets.Add(socket);
                }
            }
            catch (Exception error) when (error is NetworkInformationException or SocketException or PlatformNotSupportedException)
            {
                // A network that will not describe itself is skipped.
            }
        }
        if (sockets.Count == 0 && TryOpen(IPAddress.Any) is { } any) sockets.Add(any);
        return sockets;
    }

    private static Socket? TryOpen(IPAddress local)
    {
        var socket = new Socket(AddressFamily.InterNetwork, SocketType.Dgram, ProtocolType.Udp);
        try
        {
            socket.Bind(new IPEndPoint(local, 0));
            if (!local.Equals(IPAddress.Any))
            {
                socket.SetSocketOption(SocketOptionLevel.IP, SocketOptionName.MulticastInterface, local.GetAddressBytes());
            }
            socket.SetSocketOption(SocketOptionLevel.IP, SocketOptionName.MulticastTimeToLive, 255);
            return socket;
        }
        catch (SocketException)
        {
            socket.Dispose();
            return null;
        }
    }
}
