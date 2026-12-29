using System.Runtime.InteropServices;

namespace LightOfHuedot.App.Platform;

/// <summary>Where the app keeps what it remembers, and whether it runs from a package.</summary>
internal static partial class AppPaths
{
    private const int NoPackage = 15_700; // APPMODEL_ERROR_NO_PACKAGE

    private static readonly Lazy<bool> Packaged = new(() =>
    {
        try
        {
            uint length = 0;
            return GetCurrentPackageFullName(ref length, null) != NoPackage;
        }
        catch (Exception)
        {
            return false;
        }
    });

    /// <summary>True when the app was installed from an MSIX; false for a plain folder or a debug build.</summary>
    public static bool IsPackaged => Packaged.Value;

    /// <summary>
    /// The folder for settings: the package's own local folder, or <c>%LOCALAPPDATA%\LightOfHuedot</c> for
    /// the unpackaged app. Nothing secret is kept here: the bridge key is in the Windows credential store.
    /// </summary>
    public static string DataFolder
    {
        get
        {
            if (IsPackaged)
            {
                try
                {
                    return Windows.Storage.ApplicationData.Current.LocalFolder.Path;
                }
                catch (Exception)
                {
                    // Fall through to the folder an unpackaged app uses.
                }
            }
            return Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "LightOfHuedot");
        }
    }

    public static string SettingsFile => Path.Combine(DataFolder, "settings.json");

    /// <summary>Where the copies of the shows' sounds are kept (spec/show-sound.md): beside the settings, never anywhere else.</summary>
    public static string SoundFolder => Path.Combine(DataFolder, "sounds");

    /// <summary>
    /// Where the sounds the built-in shows come with are: a folder beside the app, in a package as in a plain
    /// folder. They are read from there and never copied.
    /// </summary>
    public static string BuiltInSoundFolder => Path.Combine(AppContext.BaseDirectory, Core.BuiltInSounds.Folder);

    public static string LogFile => Path.Combine(DataFolder, "last-error.txt");

    [LibraryImport("kernel32.dll", StringMarshalling = StringMarshalling.Utf16)]
    private static partial int GetCurrentPackageFullName(ref uint length, [Out] char[]? name);
}

/// <summary>What went wrong last, for the person who has to find out why. No light, key or address is written.</summary>
internal static class AppLog
{
    /// <summary>Something that went wrong without an exception, such as a sound Windows would not play.</summary>
    public static void Write(string what)
    {
        try
        {
            Directory.CreateDirectory(AppPaths.DataFolder);
            File.WriteAllText(AppPaths.LogFile, $"{DateTime.UtcNow:O}\n{what}\n");
        }
        catch (Exception)
        {
            // There is nowhere left to say so.
        }
    }


    public static void Write(Exception error)
    {
        try
        {
            Directory.CreateDirectory(AppPaths.DataFolder);
            File.WriteAllText(AppPaths.LogFile, $"{DateTime.UtcNow:O}\n{error.GetType().FullName}\n{error.StackTrace}\n");
        }
        catch (Exception)
        {
            // There is nowhere left to say so.
        }
    }
}
