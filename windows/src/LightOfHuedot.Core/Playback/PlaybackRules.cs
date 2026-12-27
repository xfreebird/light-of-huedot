namespace LightOfHuedot.Core;

public static class PlaybackRules
{
    /// <summary>
    /// Whether a show may keep sending to the lights.
    ///
    /// On screen it always may. Off screen it may only while something visible still offers to stop it, and a
    /// show that listens never runs off screen: the microphone is closed the moment the app leaves the screen.
    ///
    /// On Windows "off screen" is a minimised window, and the visible way to stop is the app's button on the
    /// taskbar, which is always there. So a show carries on behind other windows and while minimised, and Live
    /// Sound waits while the window is minimised.
    /// </summary>
    public static bool ShowMayRun(bool onScreen, bool stopIsVisible, bool listens) => onScreen || (stopIsVisible && !listens);
}

/// <summary>The microphone as the app model needs it. The app opens the real one; tests and previews do not.</summary>
public interface IMicrophone
{
    /// <summary>False when Windows is set not to let this app use the microphone.</summary>
    bool IsAllowed { get; }

    /// <summary>Starts listening; true when it is listening afterwards. Does nothing when already listening.</summary>
    bool Start();

    void Stop();

    /// <summary>What is being heard right now; silence when not listening.</summary>
    SoundReading Reading();
}

/// <summary>A microphone that is never there: Live Sound says the microphone could not be opened.</summary>
public sealed class NoMicrophone : IMicrophone
{
    public bool IsAllowed => true;

    public bool Start() => false;

    public void Stop()
    {
    }

    public SoundReading Reading() => SoundReading.Silent;
}
