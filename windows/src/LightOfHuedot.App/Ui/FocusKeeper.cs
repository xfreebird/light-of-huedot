using LightOfHuedot.App.Platform;
using Microsoft.UI.Dispatching;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Controls.Primitives;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;

namespace LightOfHuedot.App.Ui;

/// <summary>
/// Sees to it that the keyboard's focus is never lost (spec/keyboard.md). The screens are built in code and
/// build parts of themselves again when something changes: a row that stops playing goes, Play gives way to
/// Stop, a step of the editor is drawn anew, a whole screen takes the place of another. Whenever the control
/// that had the focus is gone, hidden or switched off, the focus is given to the control that stands where
/// it stood: the one with the same name, or else the one at the same place in the order of the screen. A
/// screen one comes back to has the focus where it was left, and a new screen has it on its first control.
///
/// It never takes the focus from a dialog, a flyout or the intro, and never from a control that still has it.
/// </summary>
internal sealed class FocusKeeper
{
    /// <summary>
    /// Where the focus was: the control's name, which of the controls with that name, its place in the order,
    /// and how many controls the screen had.
    /// </summary>
    private sealed record Mark(string Name, int Same, int Order, int Count);

    private readonly FrameworkElement _host;
    private readonly Func<bool> _busy;
    private readonly Dictionary<string, Mark?> _marks = new(StringComparer.Ordinal);
    private string _screen = "";
    private Control? _held;
    private Mark? _last;
    private bool _displaced;
    private bool _waiting;
    private int _tries;

    /// <summary>How often a control that was just built is asked again to take the focus before it is left alone.</summary>
    private const int MaxTries = 12;

    /// <param name="host">What holds the screen that is shown.</param>
    /// <param name="busy">True while something lies over the screen that has the focus by right: a dialog, the intro.</param>
    public FocusKeeper(FrameworkElement host, Func<bool> busy)
    {
        _host = host;
        _busy = busy;
        FocusManager.GotFocus += (_, got) =>
        {
            try
            {
                if (got.NewFocusedElement is not Control control || !Under(control, _host)) return;
                // The focus did not walk here: the control that had it went away under it. Its place is still the one to keep.
                if (_held is not null && !ReferenceEquals(_held, control) && !Usable(_held))
                {
                    _held = control;
                    _displaced = true;
                    Look();
                    return;
                }
                _held = control;
                _last = MarkOf(control);
                _displaced = false;
            }
            catch (Exception error)
            {
                // Keeping the focus is a help; it must never be what stops the app.
                AppLog.Write(error);
            }
        };
        FocusManager.LostFocus += (_, _) => Look();
        // The first screen is built before the window is on screen: it gets the focus when it is.
        _host.Loaded += (_, _) =>
        {
            _displaced = true;
            Look();
        };
    }

    /// <summary>Another screen is shown: the one that was left keeps its place, and the new one gets the focus.</summary>
    public void Entered(string screen)
    {
        if (screen == _screen)
        {
            // The same screen built afresh, for a new appearance.
            _displaced = true;
            Look();
            return;
        }
        _marks[_screen] = _last;
        _screen = screen;
        _last = _marks.GetValueOrDefault(screen);
        _held = null;
        _displaced = true;
        Look();
    }

    /// <summary>Something that had the focus by right has gone: see whether the screen has it now.</summary>
    public void Look()
    {
        if (_waiting) return;
        _waiting = true;
        // After the layout that follows a change, so that what was just built can take the focus.
        if (!_host.DispatcherQueue.TryEnqueue(DispatcherQueuePriority.Low, Mend)) _waiting = false;
    }

    private void Mend()
    {
        _waiting = false;
        try
        {
            GiveBack();
        }
        catch (Exception error)
        {
            AppLog.Write(error);
        }
    }

    private void GiveBack()
    {
        if (_busy() || _host.XamlRoot is not { } root) return;
        // A flyout or a dialog has the focus by right, and gives it back itself when it closes.
        foreach (var popup in VisualTreeHelper.GetOpenPopupsForXamlRoot(root))
        {
            if (popup.Child is not ToolTip) return;
        }
        var focused = FocusManager.GetFocusedElement(root) as DependencyObject;
        if (!_displaced && focused is not null && Under(focused, _host)) return;
        var all = Focusable(_host);
        if (all.Count == 0)
        {
            Again();
            return;
        }
        var target = all[0];
        if (_last is { } mark)
        {
            var named = all.Where(control => NameOf(control) == mark.Name).ToList();
            // With as many controls as before, another stands where it stood (Stop for Play). With fewer, it went
            // without one in its place, and the control before it is the nearer one (Move earlier, and not Delete).
            var place = all.Count < mark.Count ? mark.Order - 1 : mark.Order;
            target = named.Count > 0 ? named[Math.Min(mark.Same, named.Count - 1)] : all[Math.Clamp(place, 0, all.Count - 1)];
        }
        if (ReferenceEquals(target, focused))
        {
            _displaced = false;
            _tries = 0;
            return;
        }
        // Programmatic: the ring shows when the keyboard was used last, and stays away after a click.
        if (target.Focus(FocusState.Programmatic))
        {
            _displaced = false;
            _tries = 0;
        }
        else
        {
            Again();
        }
    }

    /// <summary>What was just built is not on screen yet and cannot take the focus: ask once more in a moment.</summary>
    private void Again()
    {
        if (_tries >= MaxTries)
        {
            _tries = 0;
            return;
        }
        _tries++;
        _displaced = true;
        var timer = _host.DispatcherQueue.CreateTimer();
        timer.Interval = TimeSpan.FromMilliseconds(40);
        timer.IsRepeating = false;
        timer.Tick += (_, _) => Look();
        timer.Start();
    }

    private Mark MarkOf(Control control)
    {
        var all = Focusable(_host);
        var name = NameOf(control);
        var same = all.Where(each => NameOf(each) == name).ToList();
        return new Mark(name, Math.Max(0, same.IndexOf(control)), Math.Max(0, all.IndexOf(control)), all.Count);
    }

    private static string NameOf(Control control)
    {
        var name = AutomationProperties.GetName(control);
        return string.IsNullOrEmpty(name) ? control.GetType().Name : name;
    }

    private bool Usable(Control control)
    {
        if (!control.IsEnabled || !control.IsTabStop) return false;
        for (DependencyObject? at = control; at is not null; at = VisualTreeHelper.GetParent(at))
        {
            if (at is UIElement { Visibility: Visibility.Collapsed }) return false;
            if (ReferenceEquals(at, _host)) return true;
        }
        return false;
    }

    private static bool Under(DependencyObject element, DependencyObject ancestor)
    {
        for (DependencyObject? at = element; at is not null; at = VisualTreeHelper.GetParent(at))
        {
            if (ReferenceEquals(at, ancestor)) return true;
        }
        return false;
    }

    /// <summary>The controls of a screen that take the keyboard, in the order they are drawn in, which is the order Tab goes in.</summary>
    private static List<Control> Focusable(DependencyObject scope)
    {
        var found = new List<Control>();
        Collect(scope, found);
        return found;
    }

    private static void Collect(DependencyObject at, List<Control> found)
    {
        if (at is UIElement { Visibility: Visibility.Collapsed }) return;
        if (at is Control control and (ButtonBase or Slider or ToggleSwitch or TextBox or ComboBox))
        {
            if (control.IsEnabled && control.IsTabStop) found.Add(control);
            return;
        }
        var count = VisualTreeHelper.GetChildrenCount(at);
        for (var index = 0; index < count; index++) Collect(VisualTreeHelper.GetChild(at, index), found);
    }
}
