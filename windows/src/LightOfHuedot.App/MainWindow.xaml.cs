using LightOfHuedot.App.Platform;
using LightOfHuedot.App.Ui;
using LightOfHuedot.Core;
using Microsoft.UI.Windowing;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Input;
using Windows.Graphics;

namespace LightOfHuedot.App;

/// <summary>
/// The one window. A show plays for as long as it is open, also behind other windows and while minimised
/// (Live Sound waits while minimised); closing it stops the show and puts the lights back first.
/// </summary>
public sealed partial class MainWindow : Window
{
    private const int DefaultWidth = 1180;
    private const int DefaultHeight = 800;
    private const int MinWidth = 420;
    private const int MinHeight = 560;

    private readonly AppModel _model;
    private readonly Shell _shell;
    private readonly Windows.UI.ViewManagement.UISettings _system = new();
    private readonly Windows.System.Display.DisplayRequest _awake = new();
    private bool _keptAwake;
    private bool _minimised;
    private bool _mayClose;
    private bool _closing;
    private IntroOverlay? _intro;

    /// <param name="intro">True when the intro plays over the first screen (spec/intro.md).</param>
    /// <param name="introAt">For looking at one moment of the intro: it stays at that many seconds.</param>
    public MainWindow(AppModel model, IScheduler scheduler, IDisposable microphone, bool intro = false, double? introAt = null)
    {
        _model = model;
        InitializeComponent();

        AppWindow.Title = L10n.AppName;
        var icon = Path.Combine(AppContext.BaseDirectory, "Assets", "AppIcon.ico");
        if (File.Exists(icon)) AppWindow.SetIcon(icon);
        Resize();
        // Windows asks a new window for its icon while the app is still busy building its first screen. When
        // no answer comes in time the taskbar shows a blank one and keeps it. Given once more when the window
        // is up and has nothing else to do, the icon is taken.
        Root.Loaded += (_, _) => DispatcherQueue.TryEnqueue(Microsoft.UI.Dispatching.DispatcherQueuePriority.Low, () =>
        {
            try
            {
                if (File.Exists(icon)) AppWindow.SetIcon(icon);
            }
            catch (Exception error)
            {
                AppLog.Write(error);
            }
        });

        _shell = new Shell(Root, new AppUi(model, scheduler, this));
        if (intro || introAt is not null) ShowIntro(introAt);
        ApplyAppearance();
        _shell.Refresh();

        var queue = DispatcherQueue;
        model.Changed += OnModelChanged;
        // Windows itself went light or dark; it says so on a thread of its own.
        _system.ColorValuesChanged += (_, _) => queue.TryEnqueue(() =>
        {
            if (_model.Appearance == Appearance.System) ApplyAppearance(rebuild: true);
        });
        AppWindow.Changed += (_, change) =>
        {
            if (change.DidPresenterChange || change.DidVisibilityChange || change.DidSizeChange) WatchMinimised();
        };
        AppWindow.Closing += OnClosing;
        Closed += (_, _) =>
        {
            ReleaseAwake();
            microphone.Dispose();
        };
    }

    public nint Handle => WinRT.Interop.WindowNative.GetWindowHandle(this);

    /// <summary>Brings the window in front of the others, as when the app is started a second time.</summary>
    public void ComeForward()
    {
        if (AppWindow.Presenter is OverlappedPresenter { State: OverlappedPresenterState.Minimized } presenter) presenter.Restore();
        AppWindow.Show();
        Activate();
    }

    /// <summary>
    /// Lays the intro over the screens. They are built and at work underneath: nothing waits for it.
    /// </summary>
    private void ShowIntro(double? heldAt)
    {
        var calm = false;
        try
        {
            // "Animation effects" in the accessibility settings of Windows.
            calm = !_system.AnimationsEnabled;
        }
        catch (Exception)
        {
            // Not told: the intro plays as it is.
        }
        _intro = new IntroOverlay(heldAt, calm, () =>
        {
            if (_intro is null) return;
            Root.Children.Remove(_intro.View);
            _intro = null;
            PictureClock.Suspended = _minimised;
            ColourTitleBar();
        });
        Root.Children.Add(_intro.View);
        // The show pictures under the intro stand still for as long as it covers them.
        PictureClock.Suspended = true;
        // A key ends the intro and does nothing else.
        Root.PreviewKeyDown += (_, key) =>
        {
            if (_intro is not { Held: false } playing) return;
            playing.Skip();
            key.Handled = true;
        };
    }

    /// <summary>Something came in that should not be kept waiting, such as a show link: the intro goes at once.</summary>
    public void EndIntro() => _intro?.Skip();

    private Appearance _shownAppearance = (Appearance)(-1);
    private bool _shownDark;

    private void OnModelChanged()
    {
        // A show that came in, something to say about one, or a screen that was asked for.
        if (_intro is not null && (_model.PendingImport is not null || _model.Notice is not null || _model.Stack.Count > 0)) _intro.Skip();
        if (_model.Appearance != _shownAppearance) ApplyAppearance(rebuild: true);
        else _shell.Refresh();
        KeepAwakeWhilePlaying();
    }

    /// <summary>The setting, or with System what Windows is set to, becomes the look of the whole window.</summary>
    private void ApplyAppearance(bool rebuild = false)
    {
        var dark = _model.Appearance.IsDark(SystemIsDark());
        var changed = rebuild && (dark != _shownDark || _model.Appearance != _shownAppearance);
        _shownAppearance = _model.Appearance;
        _shownDark = dark;
        Look.Use(dark);
        Root.RequestedTheme = dark ? ElementTheme.Dark : ElementTheme.Light;
        ColourTitleBar();
        if (changed) _shell.Refresh(rebuild: true);
        else if (rebuild) _shell.Refresh();
    }

    private bool SystemIsDark()
    {
        try
        {
            // The system's window background: nearly black when Windows is set to dark.
            var background = _system.GetColorValue(Windows.UI.ViewManagement.UIColorType.Background);
            return background.R + background.G + background.B < 384;
        }
        catch (Exception)
        {
            return Application.Current.RequestedTheme == ApplicationTheme.Dark;
        }
    }

    private void ColourTitleBar()
    {
        if (!AppWindowTitleBar.IsCustomizationSupported()) return;
        var bar = AppWindow.TitleBar;
        // The intro's field is dark whatever the appearance, and the bar above it goes with it.
        var intro = _intro is not null;
        var back = intro ? IntroOverlay.Field : Look.Color(Look.Palette.Background);
        var text = intro ? Windows.UI.Color.FromArgb(255, 240, 241, 250) : Look.Color(Look.Palette.Text);
        var quiet = intro ? Windows.UI.Color.FromArgb(255, 150, 154, 184) : Look.Color(Look.Dim());
        var over = intro ? Windows.UI.Color.FromArgb(255, 34, 36, 64) : Look.Color(Look.Palette.SurfaceHigh);
        bar.BackgroundColor = back;
        bar.InactiveBackgroundColor = back;
        bar.ForegroundColor = text;
        bar.InactiveForegroundColor = quiet;
        bar.ButtonBackgroundColor = back;
        bar.ButtonInactiveBackgroundColor = back;
        bar.ButtonForegroundColor = text;
        bar.ButtonInactiveForegroundColor = quiet;
        bar.ButtonHoverBackgroundColor = over;
        bar.ButtonHoverForegroundColor = text;
        bar.ButtonPressedBackgroundColor = over;
        bar.ButtonPressedForegroundColor = text;
    }

    private void Resize()
    {
        var scale = Scale();
        var area = DisplayArea.GetFromWindowId(AppWindow.Id, DisplayAreaFallback.Nearest).WorkArea;
        var width = Math.Min((int)(DefaultWidth * scale), area.Width);
        var height = Math.Min((int)(DefaultHeight * scale), area.Height);
        AppWindow.MoveAndResize(new RectInt32(area.X + (area.Width - width) / 2, area.Y + (area.Height - height) / 2, width, height));
        if (AppWindow.Presenter is OverlappedPresenter presenter)
        {
            presenter.PreferredMinimumWidth = (int)(MinWidth * scale);
            presenter.PreferredMinimumHeight = (int)(MinHeight * scale);
        }
    }

    private double Scale() => GetDpiForWindow(Handle) is var dpi and > 0 ? dpi / 96.0 : 1.0;

    private void WatchMinimised()
    {
        var minimised = AppWindow.Presenter is OverlappedPresenter { State: OverlappedPresenterState.Minimized } || !AppWindow.IsVisible;
        if (minimised == _minimised) return;
        _minimised = minimised;
        PictureClock.Suspended = minimised || _intro is not null;
        if (minimised) _model.OnMinimised();
        else _model.OnRestored();
    }

    private void KeepAwakeWhilePlaying()
    {
        var wanted = _model.ActiveShowId is not null && _model.KeepAwake;
        if (wanted == _keptAwake) return;
        try
        {
            if (wanted) _awake.RequestActive();
            else _awake.RequestRelease();
            _keptAwake = wanted;
        }
        catch (Exception error)
        {
            AppLog.Write(error);
        }
    }

    private void ReleaseAwake()
    {
        if (!_keptAwake) return;
        try
        {
            _awake.RequestRelease();
        }
        catch (Exception)
        {
            // The window is going anyway.
        }
        _keptAwake = false;
    }

    /// <summary>
    /// The show ends as Stop would end it, and the window waits for the last commands to reach the bridge.
    /// Otherwise the lights would stay as they were in that moment.
    /// </summary>
    private async void OnClosing(AppWindow sender, AppWindowClosingEventArgs closing)
    {
        if (_mayClose) return;
        closing.Cancel = true;
        if (_closing) return;
        _closing = true;
        try
        {
            _model.Close();
            await _model.WhenSent();
        }
        catch (Exception error)
        {
            AppLog.Write(error);
        }
        _mayClose = true;
        Close();
    }

    [System.Runtime.InteropServices.LibraryImport("user32.dll")]
    private static partial uint GetDpiForWindow(nint window);
}
