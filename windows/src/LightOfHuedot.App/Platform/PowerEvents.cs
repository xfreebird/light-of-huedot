using System.Runtime.CompilerServices;
using System.Runtime.InteropServices;

namespace LightOfHuedot.App.Platform;

/// <summary>
/// Tells the app when the computer is about to sleep and when it has woken. Windows waits about two seconds
/// for the answer before it sleeps, so what is done before sleeping has to be quick.
/// </summary>
internal static unsafe partial class PowerEvents
{
    private const uint DeviceNotifyCallback = 2;
    private const uint Suspend = 0x0004;        // PBT_APMSUSPEND
    private const uint ResumeAutomatic = 0x0012; // PBT_APMRESUMEAUTOMATIC

    /// <summary>The longest the computer is kept from sleeping while the bridges are told.</summary>
    private const int WaitMs = 1_800;

    private static nint _registration;
    private static Func<Task>? _beforeSleep;
    private static Action? _afterWake;

    /// <summary>
    /// <paramref name="beforeSleep"/> is called on a thread of Windows; the computer sleeps when the task it
    /// gives is done, or after two seconds. <paramref name="afterWake"/> is called on such a thread too.
    /// </summary>
    public static void Watch(Func<Task> beforeSleep, Action afterWake)
    {
        if (_registration != 0) return;
        _beforeSleep = beforeSleep;
        _afterWake = afterWake;
        try
        {
            var subscription = new Subscription { Callback = (nint)(delegate* unmanaged[Stdcall]<nint, uint, nint, uint>)&OnPower };
            if (PowerRegisterSuspendResumeNotification(DeviceNotifyCallback, &subscription, out var registration) == 0) _registration = registration;
        }
        catch (Exception error)
        {
            AppLog.Write(error);
        }
    }

    public static void Unwatch()
    {
        var registration = _registration;
        _registration = 0;
        _beforeSleep = null;
        _afterWake = null;
        if (registration == 0) return;
        try
        {
            _ = PowerUnregisterSuspendResumeNotification(registration);
        }
        catch (Exception error)
        {
            AppLog.Write(error);
        }
    }

    [UnmanagedCallersOnly(CallConvs = [typeof(CallConvStdcall)])]
    private static uint OnPower(nint context, uint type, nint setting)
    {
        try
        {
            if (type == Suspend) _beforeSleep?.Invoke().Wait(WaitMs);
            else if (type == ResumeAutomatic) _afterWake?.Invoke();
        }
        catch (Exception)
        {
            // Nothing may be thrown back into Windows; the computer sleeps or wakes either way.
        }
        return 0;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct Subscription
    {
        public nint Callback;
        public nint Context;
    }

    [LibraryImport("powrprof.dll")]
    private static partial uint PowerRegisterSuspendResumeNotification(uint flags, Subscription* recipient, out nint registration);

    [LibraryImport("powrprof.dll")]
    private static partial uint PowerUnregisterSuspendResumeNotification(nint registration);
}
