namespace LightOfHuedot.Core;

/// <summary>The shortcuts every app has (spec/keyboard.md). On Windows they are pressed with Control.</summary>
public enum AppShortcut
{
    /// <summary>Control + comma: Settings.</summary>
    Settings,

    /// <summary>Control + N: a new show of one's own.</summary>
    NewShow,

    /// <summary>Control + Enter: play the show on screen, or stop it if it plays here.</summary>
    PlayOrStop,

    /// <summary>Control + full stop: stop every show.</summary>
    StopAll,
}

/// <summary>The part of the model that answers the keyboard shortcuts.</summary>
public sealed partial class AppModel
{
    /// <summary>
    /// Does what a shortcut stands for, where that makes sense right now. Returns false when it changed
    /// nothing: before there is a bridge or demo mode, while a bridge is searched for or paired, and wherever
    /// the screen it would open is the one already open.
    /// </summary>
    public bool Press(AppShortcut shortcut)
    {
        if (Phase != Phase.Ready) return false;
        var top = Stack.Count > 0 ? Stack[^1] : null;
        if (top is Screen.Pairing or Screen.AddBridge) return false;
        switch (shortcut)
        {
            case AppShortcut.Settings:
                if (top is Screen.Settings) return false;
                Open(new Screen.Settings());
                return true;
            case AppShortcut.NewShow:
                // The editor that is open may hold changes: a second one is not opened over it.
                if (Stack.Any(screen => screen is Screen.Editor)) return false;
                OpenEditor(null);
                return true;
            case AppShortcut.PlayOrStop:
                if (top is not Screen.Show onScreen || ShowFor(onScreen.ShowId) is not { } show) return false;
                if (CurrentPlace is { } place && PlayingIn(place.Key) is { } here && here.Config.Id == show.Id)
                {
                    StopShow();
                    return true;
                }
                if (Starting || TargetCount == 0) return false;
                StartShow(show);
                return true;
            case AppShortcut.StopAll:
                if (Playing.Count == 0) return false;
                StopAll();
                return true;
            default:
                return false;
        }
    }
}
