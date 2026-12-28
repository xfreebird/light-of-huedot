namespace LightOfHuedot.Core;

/// <summary>
/// What the app was started with: whether this run is a demo, and a link to open. Windows hands a link over
/// in more than one way (as the argument of a registered protocol, as a plain argument, or inside the whole
/// command line of a second start that is passed to the window already open), so all of them are read here.
/// </summary>
public sealed record LaunchRequest(bool Demo = false, string? Link = null)
{
    /// <summary>What Windows puts before a link when it starts an app that registered a protocol for itself.</summary>
    private const string ProtocolArgument = "----ms-protocol:";

    public static LaunchRequest From(IEnumerable<string> arguments)
    {
        var demo = false;
        string? link = null;
        var linkComesNext = false;
        foreach (var raw in arguments)
        {
            var argument = raw.Trim().Trim('"');
            if (argument.Length == 0) continue;
            if (linkComesNext)
            {
                link ??= argument;
                linkComesNext = false;
                continue;
            }
            if (argument.Equals("--demo", StringComparison.OrdinalIgnoreCase) || argument.Equals("/demo", StringComparison.OrdinalIgnoreCase))
            {
                demo = true;
            }
            else if (argument.Equals("--link", StringComparison.OrdinalIgnoreCase))
            {
                linkComesNext = true;
            }
            else if (argument.StartsWith(ProtocolArgument, StringComparison.OrdinalIgnoreCase))
            {
                link ??= argument[ProtocolArgument.Length..];
            }
            else if (IsLink(argument))
            {
                link ??= argument;
            }
        }
        return new LaunchRequest(demo, link);
    }

    /// <summary>The same, from a command line in one piece: split at spaces, except inside double quotes.</summary>
    public static LaunchRequest FromCommandLine(string? commandLine) => From(Split(commandLine ?? ""));

    private static bool IsLink(string argument) =>
        argument.StartsWith(ShowLink.Scheme + ":", StringComparison.OrdinalIgnoreCase) ||
        argument.StartsWith(ShowLinkCodec.WebPrefix, StringComparison.Ordinal);

    internal static IReadOnlyList<string> Split(string commandLine)
    {
        var parts = new List<string>();
        var current = new System.Text.StringBuilder();
        var quoted = false;
        var started = false;
        foreach (var c in commandLine)
        {
            if (c == '"')
            {
                quoted = !quoted;
                started = true;
            }
            else if (char.IsWhiteSpace(c) && !quoted)
            {
                if (started) parts.Add(current.ToString());
                current.Clear();
                started = false;
            }
            else
            {
                current.Append(c);
                started = true;
            }
        }
        if (started) parts.Add(current.ToString());
        return parts;
    }
}
