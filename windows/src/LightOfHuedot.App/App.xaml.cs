using LightOfHuedot.App.Platform;
using LightOfHuedot.Core;
using Microsoft.UI.Xaml;

namespace LightOfHuedot.App;

/// <summary>
/// The app: one window over one <see cref="AppModel"/>. Everything the model does runs on the window's
/// thread; the network and the microphone answer on their own threads and are brought back to it.
/// </summary>
public partial class App : Application
{
    private readonly LaunchRequest _request;
    private MainWindow? _window;
    private AppModel? _model;

    public App(LaunchRequest request)
    {
        _request = request;
        UnhandledException += (_, failure) => AppLog.Write(failure.Exception);
        AppDomain.CurrentDomain.UnhandledException += (_, failure) =>
        {
            if (failure.ExceptionObject is Exception error) AppLog.Write(error);
        };
        InitializeComponent();
    }

    protected override void OnLaunched(LaunchActivatedEventArgs args)
    {
        // The unpackaged app tells Windows itself that lightofhuedot: links are for it; a package says so in its manifest.
        if (!AppPaths.IsPackaged) Links.Register();

        var scheduler = new ContextScheduler(SynchronizationContext.Current!);
        var microphone = new WaveInMicrophone();
        _model = new AppModel(
            scheduler,
            new Storage(new JsonFileSettings(AppPaths.SettingsFile)),
            new VaultSecrets(),
            new HueDiscovery(),
            microphone,
            startInDemo: _request.Demo,
            demoBridges: _request.DemoBridges,
            sounds: new SoundFiles(AppPaths.SoundFolder),
            soundPlayer: new MediaSoundPlayer(scheduler),
            builtInSounds: AppPaths.BuiltInSoundFolder,
            soundFetcher: new WebSoundFetcher());
        // The intro plays when the app is started by itself: not when a link opened it, and not with --no-intro.
        var intro = _request.Intro && _request.Link is null;
        double? introAt = null;
#if DEBUG
        // Only a build made for development holds the intro at one moment (--intro-at 1.2).
        introAt = _request.IntroAt;
#endif
        _window = new MainWindow(_model, scheduler, microphone, intro, introAt);
        _window.Activate();
        if (_request.Link is { } link) _model.OpenLink(link);
    }

    /// <summary>The app was started again while its window is open: the window comes forward and takes the link.</summary>
    public void Arrived(string? link)
    {
        _window?.ComeForward();
        if (link is null) return;
        // The question a link asks is not kept waiting behind the intro.
        _window?.EndIntro();
        _model?.OpenLink(link);
    }
}
