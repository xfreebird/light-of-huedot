using LightOfHuedot.Core;
using Microsoft.Win32;
using Microsoft.Windows.AppLifecycle;

namespace LightOfHuedot.App.Platform;

/// <summary>
/// Tells Windows that <c>lightofhuedot:</c> links are for this app, for the user who runs it. Only the
/// unpackaged app does this; an installed package says the same in its manifest. A link only ever opens a
/// screen or offers a show to add: see <see cref="AppModel.OpenLink"/>.
/// </summary>
internal static class Links
{
    private const string ClassesPath = @"Software\Classes";
    private const string RegisteredPath = @"Software\RegisteredApplications";
    private const string AppsPath = @"Software\Microsoft\WindowsAppRuntimeApplications";

    /// <summary>Where Windows App SDK lists the link schemes of one app. The spelling is its own.</summary>
    private const string LinksOfAnApp = @"Capabilties\UrlAssociations";

    private const string SchemeMark = "URL Protocol";

    public static void Register()
    {
        try
        {
            var exe = Environment.ProcessPath;
            if (exe is null) return;
            var logo = Path.Combine(AppContext.BaseDirectory, "Assets", "AppIcon.ico");
            ActivationRegistrationManager.RegisterForProtocolActivation(ShowLink.Scheme, logo, L10n.AppName, exe);
        }
        catch (Exception error)
        {
            AppLog.Write(error);
        }
    }

    public static void Unregister()
    {
        try
        {
            if (Environment.ProcessPath is not { } exe) return;
            var own = OwnEntry(exe);
            ActivationRegistrationManager.UnregisterForProtocolActivation(ShowLink.Scheme, exe);
            SweepUp(own);
        }
        catch (Exception error)
        {
            AppLog.Write(error);
        }
    }

    /// <summary>
    /// The name under which Windows App SDK keeps this copy of the app, found by the scheme it answers and
    /// the program its links start. Null when this copy is not registered.
    /// </summary>
    private static string? OwnEntry(string exe)
    {
        using var apps = Registry.CurrentUser.OpenSubKey(AppsPath);
        if (apps is null) return null;
        foreach (var name in apps.GetSubKeyNames())
        {
            using var links = apps.OpenSubKey(name + @"\" + LinksOfAnApp);
            if (links?.GetValue(ShowLink.Scheme) is not string handler || handler.Length == 0) continue;
            using var command = Registry.CurrentUser.OpenSubKey($@"{ClassesPath}\{handler}\shell\open\command");
            if (command?.GetValue(null) is string line && line.Contains(exe, StringComparison.OrdinalIgnoreCase)) return name;
        }
        return null;
    }

    /// <summary>
    /// Windows App SDK takes the app off the scheme and leaves three things standing: the app's entry, empty
    /// by now, its line in the list of registered applications, and the key that marks the scheme as a link.
    /// They go as well, each only when nothing is left in it, so that another copy of the app, or another
    /// app, that still answers these links keeps what it needs.
    /// </summary>
    private static void SweepUp(string? own)
    {
        if (own is not null)
        {
            using var apps = Registry.CurrentUser.OpenSubKey(AppsPath, writable: true);
            var empty = false;
            using (var entry = apps?.OpenSubKey(own)) empty = entry is not null && HoldsNothing(entry);
            if (empty)
            {
                apps!.DeleteSubKeyTree(own, throwOnMissingSubKey: false);
                using var registered = Registry.CurrentUser.OpenSubKey(RegisteredPath, writable: true);
                registered?.DeleteValue(own, throwOnMissingValue: false);
            }
        }

        if (SomeAppStillAnswers()) return;
        using var classes = Registry.CurrentUser.OpenSubKey(ClassesPath, writable: true);
        if (classes is null) return;
        using (var scheme = classes.OpenSubKey(ShowLink.Scheme))
        {
            // Anything beyond the mark itself was put there by someone else.
            if (scheme is null || scheme.SubKeyCount > 0) return;
            if (scheme.GetValueNames().Any(name => name.Length > 0 && !name.Equals(SchemeMark, StringComparison.OrdinalIgnoreCase))) return;
        }
        classes.DeleteSubKey(ShowLink.Scheme, throwOnMissingSubKey: false);
    }

    private static bool SomeAppStillAnswers()
    {
        using var apps = Registry.CurrentUser.OpenSubKey(AppsPath);
        if (apps is null) return false;
        foreach (var name in apps.GetSubKeyNames())
        {
            using var links = apps.OpenSubKey(name + @"\" + LinksOfAnApp);
            if (links?.GetValue(ShowLink.Scheme) is not null) return true;
        }
        return false;
    }

    private static bool HoldsNothing(RegistryKey key)
    {
        if (key.ValueCount > 0) return false;
        foreach (var name in key.GetSubKeyNames())
        {
            using var inner = key.OpenSubKey(name);
            if (inner is null || !HoldsNothing(inner)) return false;
        }
        return true;
    }
}
