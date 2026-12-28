using LightOfHuedot.App.Platform;
using LightOfHuedot.Core;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using Windows.System;

namespace LightOfHuedot.App.Ui;

/// <summary>What every screen can reach: the app's state, its clock, and the window it is shown in.</summary>
internal sealed class AppUi(AppModel model, IScheduler scheduler, MainWindow window)
{
    private bool _asking;

    public AppModel Model { get; } = model;

    public IScheduler Scheduler { get; } = scheduler;

    public MainWindow Window { get; } = window;

    /// <summary>The root of what the window shows; dialogs and flyouts belong to it.</summary>
    public FrameworkElement? Root { get; set; }

    /// <summary>True while a dialog is open. Windows shows one at a time, so a second one waits or is dropped.</summary>
    public bool Asking => _asking;

    /// <summary>Shows a dialog and gives its answer; <see cref="ContentDialogResult.None"/> when another one is open.</summary>
    public async Task<ContentDialogResult> Ask(ContentDialog dialog)
    {
        if (_asking || Root?.XamlRoot is not { } xamlRoot) return ContentDialogResult.None;
        _asking = true;
        try
        {
            dialog.XamlRoot = xamlRoot;
            dialog.RequestedTheme = Look.IsDark ? ElementTheme.Dark : ElementTheme.Light;
            return await dialog.ShowAsync();
        }
        catch (Exception error)
        {
            AppLog.Write(error);
            return ContentDialogResult.None;
        }
        finally
        {
            _asking = false;
            AfterAsk?.Invoke();
        }
    }

    /// <summary>Told when a dialog has closed: something that had to wait for it can be shown now.</summary>
    public Action? AfterAsk { get; set; }

    public async Task<bool> Confirm(string title, string message, string yes, string no)
    {
        var dialog = new ContentDialog
        {
            Title = title,
            Content = Look.Text(message, 14, Look.Dim(Look.Palette.Surface)),
            PrimaryButtonText = yes,
            CloseButtonText = no,
            DefaultButton = ContentDialogButton.Close,
        };
        return await Ask(dialog) == ContentDialogResult.Primary;
    }

    /// <summary>Hands a show's message and link to Windows to share; on the clipboard when Windows cannot.</summary>
    public void Share(string? text)
    {
        if (text is null) return;
        if (Sharing.Share(Window.Handle, L10n.AppName, text)) return;
        if (Sharing.Copy(text)) Toast?.Invoke(L10n.ShareCopied);
    }

    /// <summary>Shows a short message at the bottom of the window for a few seconds.</summary>
    public Action<string>? Toast { get; set; }
}

/// <summary>One screen of the app. It is built once and told whenever something it may show has changed.</summary>
internal interface IScreen
{
    FrameworkElement View { get; }

    /// <summary>Brings what is shown into line with the app's state. Called often; it must be cheap.</summary>
    void Update();

    /// <summary>The screen is going away: stop what only it kept running.</summary>
    void Leave()
    {
    }

    /// <summary>Back was asked for. True when the screen dealt with it itself (the editor asks before it discards).</summary>
    bool Back() => false;
}

/// <summary>
/// Puts the right screen in the window: Connect and Pair until there is a bridge or the demo, then Home with
/// whatever is open on top of it. It also shows what arrives from outside a screen: a show a link offers,
/// and the short messages about links.
/// </summary>
internal sealed class Shell
{
    private readonly Grid _root;
    private readonly AppUi _ui;
    private readonly Grid _host = new();
    private readonly Border _toast;
    private readonly TextBlock _toastText;
    private IScreen? _screen;
    private string _key = "";
    private string? _shownNotice;
    private IDisposable? _toastTimer;
    private CustomShow? _offered;
    private bool _waitingForWindow;

    public Shell(Grid root, AppUi ui)
    {
        _root = root;
        _ui = ui;
        ui.Root = root;
        ui.Toast = ShowToast;
        // A show that arrived while another dialog was open is offered when that one has closed.
        ui.AfterAsk = () => root.DispatcherQueue.TryEnqueue(OfferImport);
        _toastText = new TextBlock { TextWrapping = TextWrapping.WrapWholeWords, FontSize = 14, VerticalAlignment = VerticalAlignment.Center };
        _toast = new Border
        {
            Child = _toastText,
            HorizontalAlignment = HorizontalAlignment.Center,
            VerticalAlignment = VerticalAlignment.Bottom,
            Margin = new Thickness(24, 0, 24, 28),
            Padding = new Thickness(20, 12, 20, 12),
            CornerRadius = new CornerRadius(22),
            MaxWidth = 560,
            Visibility = Visibility.Collapsed,
        };
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetLiveSetting(_toast, Microsoft.UI.Xaml.Automation.Peers.AutomationLiveSetting.Polite);
        root.Children.Add(_host);
        root.Children.Add(_toast);

        // Back: Escape, Alt+Left, the Back key of a keyboard and the back button of a mouse.
        root.KeyboardAccelerators.Add(BackKey(VirtualKey.Escape, VirtualKeyModifiers.None));
        root.KeyboardAccelerators.Add(BackKey(VirtualKey.Left, VirtualKeyModifiers.Menu));
        root.KeyboardAccelerators.Add(BackKey(VirtualKey.GoBack, VirtualKeyModifiers.None));
        root.KeyboardAcceleratorPlacementMode = KeyboardAcceleratorPlacementMode.Hidden;
        root.PointerPressed += (_, pressed) =>
        {
            if (pressed.GetCurrentPoint(root).Properties.IsXButton1Pressed)
            {
                pressed.Handled = true;
                GoBack();
            }
        };
    }

    private KeyboardAccelerator BackKey(VirtualKey key, VirtualKeyModifiers modifiers)
    {
        var accelerator = new KeyboardAccelerator { Key = key, Modifiers = modifiers };
        accelerator.Invoked += (_, invoked) =>
        {
            if (_ui.Asking) return;
            invoked.Handled = GoBack();
        };
        return accelerator;
    }

    public bool GoBack()
    {
        if (_screen?.Back() == true) return true;
        return _ui.Model.Back();
    }

    /// <summary>Shows the screen the app's state asks for; with <paramref name="rebuild"/> it is built afresh (a new appearance).</summary>
    public void Refresh(bool rebuild = false)
    {
        var model = _ui.Model;
        var top = model.Stack.Count > 0 ? model.Stack[^1] : null;
        var key = (model.Phase, top) switch
        {
            (_, Screen.Pairing) => "pair",
            (Phase.Connect, _) => "connect",
            (_, Screen.AddBridge) => "add-bridge",
            (_, Screen.Settings) => "settings",
            (_, Screen.Show show) => "show:" + show.ShowId,
            (_, Screen.Editor) => "editor",
            _ => "home",
        };
        if (rebuild || key != _key || _screen is null)
        {
            _screen?.Leave();
            _key = key;
            _root.Background = Look.Brush(Look.Palette.Background);
            _screen = top switch
            {
                Screen.Pairing => new PairScreen(_ui),
                _ when model.Phase == Phase.Connect => new ConnectScreen(_ui),
                Screen.AddBridge => new ConnectScreen(_ui, adding: true),
                Screen.Settings => new SettingsScreen(_ui),
                Screen.Show show => new ShowScreen(_ui, show.ShowId),
                Screen.Editor => new EditorScreen(_ui),
                _ => new HomeScreen(_ui),
            };
            _host.Children.Clear();
            _host.Children.Add(_screen.View);
        }
        _screen.Update();
        ShowNotice();
        OfferImport();
    }

    private void ShowNotice()
    {
        var notice = _ui.Model.Notice;
        if (notice == _shownNotice) return;
        _shownNotice = notice;
        if (notice is null) return;
        ShowToast(notice);
        _ui.Model.ClearNotice();
        _shownNotice = null;
    }

    private void ShowToast(string text)
    {
        _toastText.Text = text;
        _toastText.Foreground = Look.Brush(Look.Palette.OnQuietButton);
        _toast.Background = Look.Brush(Look.Palette.QuietButton);
        _toast.BorderBrush = Look.Brush(Rgb.Lerp(Look.Palette.QuietButton, Look.Palette.OnQuietButton, 0.25));
        _toast.BorderThickness = new Thickness(1);
        _toast.Visibility = Visibility.Visible;
        _toastTimer?.Dispose();
        _toastTimer = _ui.Scheduler.After(4_500, () => _toast.Visibility = Visibility.Collapsed);
    }

    private void OnWindowShown(object sender, RoutedEventArgs shown)
    {
        _root.Loaded -= OnWindowShown;
        _waitingForWindow = false;
        OfferImport();
    }

    /// <summary>A link brought a show: ask before anything is kept, as the contract for links says.</summary>
    private async void OfferImport()
    {
        var model = _ui.Model;
        if (model.PendingImport is not { } show || ReferenceEquals(show, _offered) || _ui.Asking) return;
        if (_root.XamlRoot is null)
        {
            // The window is not on screen yet (the app was started with the link): ask as soon as it is.
            if (!_waitingForWindow)
            {
                _waitingForWindow = true;
                _root.Loaded += OnWindowShown;
            }
            return;
        }
        _offered = show;
        var choice = await ImportDialogs.Confirm(_ui, show, model.PendingImportSound);
        _offered = null;
        if (!ReferenceEquals(model.PendingImport, show)) return;
        if (choice == ImportDialogs.Choice.Cancel) model.DeclineImport();
        else model.AcceptImport(withSound: choice == ImportDialogs.Choice.AddWithSound);
    }
}
