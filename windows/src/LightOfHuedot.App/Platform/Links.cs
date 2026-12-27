using LightOfHuedot.Core;
using Microsoft.Windows.AppLifecycle;

namespace LightOfHuedot.App.Platform;

/// <summary>
/// Tells Windows that <c>lightofhuedot:</c> links are for this app, for the user who runs it. Only the
/// unpackaged app does this; an installed package says the same in its manifest. A link only ever opens a
/// screen or offers a show to add: see <see cref="AppModel.OpenLink"/>.
/// </summary>
internal static class Links
{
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
            if (Environment.ProcessPath is { } exe) ActivationRegistrationManager.UnregisterForProtocolActivation(ShowLink.Scheme, exe);
        }
        catch (Exception error)
        {
            AppLog.Write(error);
        }
    }
}
