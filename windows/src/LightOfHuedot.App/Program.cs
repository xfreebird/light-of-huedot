using System.Runtime.InteropServices;
using LightOfHuedot.App.Platform;
using LightOfHuedot.Core;
using Microsoft.UI.Dispatching;
using Microsoft.UI.Xaml;
using Microsoft.Windows.AppLifecycle;
using Windows.ApplicationModel.Activation;

namespace LightOfHuedot.App;

/// <summary>
/// The entry point. The app keeps to one window: a second start (a link pressed on the web page, the icon
/// pressed again) hands what it was started with to the window that is already open and ends.
/// A demo run (<c>--demo</c>) is a window of its own, so it never disturbs the real one.
/// </summary>
public static partial class Program
{
    private const string MainKey = "LightOfHuedot.Main";
    private const string DemoKey = "LightOfHuedot.Demo";

    [STAThread]
    private static int Main(string[] args)
    {
        WinRT.ComWrappersSupport.InitializeComWrappers();

        var request = LaunchRequest.From(args);
        if (args.Any(argument => argument.Equals("--unregister", StringComparison.OrdinalIgnoreCase)))
        {
            Links.Unregister();
            return 0;
        }

        var activation = AppInstance.GetCurrent().GetActivatedEventArgs();
        var link = LinkOf(activation) ?? request.Link;
        var first = AppInstance.FindOrRegisterForKey(request.Demo ? DemoKey : MainKey);
        if (!first.IsCurrent)
        {
            Redirect(first, activation);
            return 0;
        }

        Application.Start(_ =>
        {
            var queue = DispatcherQueue.GetForCurrentThread();
            SynchronizationContext.SetSynchronizationContext(new DispatcherQueueSynchronizationContext(queue));
            var app = new App(request with { Link = link });
            // Another start was handed over to this one: it arrives on a thread of its own.
            first.Activated += (_, again) =>
            {
                var arrived = LinkOf(again) ?? LinkFromLaunch(again);
                queue.TryEnqueue(() => app.Arrived(arrived));
            };
        });
        return 0;
    }

    /// <summary>The link a protocol activation carries (<c>lightofhuedot://…</c>), or null for any other start.</summary>
    private static string? LinkOf(AppActivationArguments activation)
    {
        if (activation.Kind == ExtendedActivationKind.Protocol && activation.Data is IProtocolActivatedEventArgs protocol)
        {
            return protocol.Uri?.OriginalString;
        }
        return null;
    }

    /// <summary>The link among the arguments of a second start that was handed over.</summary>
    private static string? LinkFromLaunch(AppActivationArguments activation) =>
        activation.Kind == ExtendedActivationKind.Launch && activation.Data is ILaunchActivatedEventArgs launch
            ? LaunchRequest.FromCommandLine(launch.Arguments).Link
            : null;

    /// <summary>
    /// Hands this start to the window that is already open and waits until it has it. The wait must keep
    /// this thread's COM calls moving, which an ordinary wait on a single-threaded apartment does not.
    /// </summary>
    private static void Redirect(AppInstance target, AppActivationArguments activation)
    {
        var done = CreateEventW(0, true, false, null);
        _ = Task.Run(() =>
        {
            try
            {
                target.RedirectActivationToAsync(activation).AsTask().Wait();
            }
            catch (Exception)
            {
                // The other window closed in this very moment: there is nobody to hand anything to.
            }
            finally
            {
                SetEvent(done);
            }
        });
        _ = CoWaitForMultipleObjects(0, 10_000, 1, [done], out _);
        CloseHandle(done);
    }

    [LibraryImport("kernel32.dll", StringMarshalling = StringMarshalling.Utf16)]
    private static partial nint CreateEventW(nint attributes, [MarshalAs(UnmanagedType.Bool)] bool manualReset, [MarshalAs(UnmanagedType.Bool)] bool initialState, string? name);

    [LibraryImport("kernel32.dll")]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static partial bool SetEvent(nint handle);

    [LibraryImport("kernel32.dll")]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static partial bool CloseHandle(nint handle);

    [LibraryImport("ole32.dll")]
    private static partial int CoWaitForMultipleObjects(uint flags, uint timeoutMs, uint count, nint[] handles, out uint index);
}
