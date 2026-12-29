using System.Globalization;

namespace LightOfHuedot.Core;

/// <summary>
/// What the app was started with: whether this run is a demo, a link to open, and what was said about the
/// intro. Windows hands a link over in more than one way (as the argument of a registered protocol, as a
/// plain argument, or inside the whole command line of a second start that is passed to the window already
/// open), so all of them are read here.
/// </summary>
/// <param name="Demo"><c>--demo</c>: every show plays on screen and no bridge is touched.</param>
/// <param name="Link">The link to open, however it was handed over.</param>
/// <param name="Intro">False with <c>--no-intro</c>: the app starts on its first screen at once (spec/intro.md).</param>
/// <param name="IntroAt"><c>--intro-at 1.2</c>: the intro stays at that many seconds, to compare it with the other apps'.</param>
public sealed record LaunchRequest(bool Demo = false, string? Link = null, bool Intro = true, double? IntroAt = null, int DemoBridges = 1)
{
    /// <summary>What Windows puts before a link when it starts an app that registered a protocol for itself.</summary>
    private const string ProtocolArgument = "----ms-protocol:";

    public static LaunchRequest From(IEnumerable<string> arguments)
    {
        var demo = false;
        string? link = null;
        var intro = true;
        double? introAt = null;
        var demoBridges = 1;
        var linkComesNext = false;
        var momentComesNext = false;
        var bridgesComeNext = false;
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
            if (momentComesNext)
            {
                // Seconds, written with a point whatever the regional format is.
                if (double.TryParse(argument, NumberStyles.Float, CultureInfo.InvariantCulture, out var at) && double.IsFinite(at) && at >= 0)
                {
                    introAt ??= at;
                }
                momentComesNext = false;
                continue;
            }
            if (bridgesComeNext)
            {
                if (int.TryParse(argument, NumberStyles.None, CultureInfo.InvariantCulture, out var bridges))
                {
                    demoBridges = Math.Clamp(bridges, 1, DemoPlaces.MaxBridges);
                }
                bridgesComeNext = false;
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
            else if (argument.Equals("--no-intro", StringComparison.OrdinalIgnoreCase))
            {
                intro = false;
            }
            else if (argument.Equals("--intro-at", StringComparison.OrdinalIgnoreCase))
            {
                momentComesNext = true;
            }
            else if (argument.Equals("--demo-bridges", StringComparison.OrdinalIgnoreCase))
            {
                bridgesComeNext = true;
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
        return new LaunchRequest(demo, link, intro, introAt, demoBridges);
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
