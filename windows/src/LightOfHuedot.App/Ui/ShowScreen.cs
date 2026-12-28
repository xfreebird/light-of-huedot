using System.Globalization;
using LightOfHuedot.Core;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;

namespace LightOfHuedot.App.Ui;

/// <summary>
/// One show: a live picture of the lights, its controls, its sound, and play/stop for the current place, which
/// can be chosen here as well. While the show is not playing there the dots run a silent preview, so the user
/// sees what it does before it reaches the lights. The preview of the show that follows sound plays a made-up
/// tune: the microphone is opened only when the show itself plays.
/// </summary>
internal sealed class ShowScreen : IScreen
{
    private const double PaneWidth = 400;
    private const double StageHeightWhenStacked = 300;

    private readonly AppUi _ui;
    private readonly string _showId;
    private readonly Grid _page = new();
    private readonly Grid _body = new();
    private readonly DotStage _stage = new();
    private readonly ScrollViewer _details;
    private readonly StackPanel _column;
    private readonly Slider _speed;
    private readonly TextBlock _speedValue;
    private readonly FrameworkElement _speedBlock;
    private readonly Slider _brightness;
    private readonly TextBlock _brightnessValue;
    private readonly Button _play;
    private readonly Button _stop;
    private readonly Button _place;
    private readonly TextBlock _placeText;
    private readonly FontIcon _placeArrow;
    private readonly TextBlock _carried;
    private readonly TextBlock _problem;
    private readonly StackPanel _sound = new() { Spacing = 10 };
    private Slider? _volume;
    private TextBlock? _volumeValue;
    private ToggleSwitch? _soundSwitch;
    private string _soundShown = "";
    private string? _soundProblem;
    private bool _left;
    private readonly Border _microphone;
    private ShowConfig? _config;
    private CustomShow? _custom;
    private ShowEngine? _preview;
    private int _previewCount;
    private bool _previewGroup;
    private bool _wide;
    private bool _laidOut;

    public ShowScreen(AppUi ui, string showId)
    {
        _ui = ui;
        _showId = showId;
        var model = ui.Model;
        var config = model.ShowFor(showId) ?? ShowCatalog.All[0];

        var actions = new List<UIElement>();
        if (config.IsCustom)
        {
            actions.Add(Look.Symbol(Glyph.Share, L10n.ShareAction, () => ui.Share(model.ShareTextFor(showId))));
            actions.Add(Look.Symbol(Glyph.Edit, L10n.EditorEditShow, () => model.OpenEditor(showId)));
        }

        // What the show is: its picture, its name and what it does.
        var picture = new ShowPicture(config) { Width = 132 };
        var name = Look.Text(config.Name, 22, bold: true);
        AutomationProperties.SetHeadingLevel(name, Microsoft.UI.Xaml.Automation.Peers.AutomationHeadingLevel.Level1);
        var about = Look.Column(4, name, Look.Text(config.Tagline, 14, Look.Dim()));
        about.VerticalAlignment = VerticalAlignment.Center;
        var head = new Grid { ColumnSpacing = 16 };
        head.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        head.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        head.Children.Add(picture);
        Grid.SetColumn(about, 1);
        head.Children.Add(about);

        _column = Look.Column(18, head, Look.Text(config.Description, 14, Look.Dim()));

        if (config.Intense)
        {
            // A caution, in the caution colour: it must not look like a link or a button.
            var words = Look.Column(
                3,
                Look.Text(L10n.ShowFlashesTitle, 14, Look.Palette.Warning, bold: true),
                Look.Text(L10n.ShowFlashesDetail, 13, Look.Palette.Text));
            var icon = Look.Icon(Glyph.Warning, 18, Look.Palette.Warning);
            icon.VerticalAlignment = VerticalAlignment.Top;
            icon.Margin = new Thickness(0, 2, 0, 0);
            var caution = new Grid { ColumnSpacing = 12 };
            caution.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            caution.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            caution.Children.Add(icon);
            Grid.SetColumn(words, 1);
            caution.Children.Add(words);
            _column.Children.Add(new Border
            {
                Child = caution,
                Background = Look.Brush(Look.Palette.Warning, 0.14),
                CornerRadius = new CornerRadius(16),
                Padding = new Thickness(16, 14, 16, 14),
            });
        }

        if (config.Listens)
        {
            var listening = Look.Row(10, Look.Icon(Glyph.Microphone, 16, Look.Dim()), Look.Text(L10n.ShowListeningNoteWindows, 13, Look.Dim()));
            ((TextBlock)listening.Children[1]).MaxWidth = 320;
            _column.Children.Add(listening);
        }
        var openSettings = Look.Tonal(L10n.ShowMicrophoneOpenSettings, OpenMicrophoneSettings);
        openSettings.HorizontalAlignment = HorizontalAlignment.Left;
        _microphone = Look.Card(
            Look.Column(
                8,
                Look.Text(L10n.ShowMicrophoneNeededTitle, 15, bold: true),
                Look.Text(L10n.ShowMicrophoneNeededTextWindows, 13, Look.Dim(Look.Palette.Surface)),
                openSettings),
            padding: 16,
            radius: 16);
        AutomationProperties.SetLiveSetting(_microphone, Microsoft.UI.Xaml.Automation.Peers.AutomationLiveSetting.Assertive);
        _column.Children.Add(_microphone);

        var tuning = model.TuningFor(showId);
        _speedValue = Look.Text("", 14, Look.Dim(), wrap: false);
        _speed = Look.Slide(
            ShowTuning.MinSpeed, ShowTuning.MaxSpeed, tuning.Speed, 0.05, L10n.CommonSpeed,
            value => model.SetSpeed(showId, value),
            () => model.SaveTuning(showId));
        _speedBlock = Look.Column(2, Look.Split(Look.Text(L10n.CommonSpeed, 14, bold: true, wrap: false), _speedValue), _speed);
        // A show that follows sound has no pace of its own to set.
        if (!config.Listens) _column.Children.Add(_speedBlock);

        _brightnessValue = Look.Text("", 14, Look.Dim(), wrap: false);
        _brightness = Look.Slide(
            ShowTuning.MinBrightness, ShowTuning.MaxBrightness, tuning.Brightness, 0.01, L10n.CommonBrightness,
            value => model.SetBrightness(showId, value),
            () => model.SaveTuning(showId));
        _column.Children.Add(Look.Column(2, Look.Split(Look.Text(L10n.CommonBrightness, 14, bold: true, wrap: false), _brightnessValue), _brightness));

        _play = Look.Primary(L10n.ShowPlay, () =>
        {
            if (model.ShowFor(showId) is { } show) model.StartShow(show);
        }, Glyph.Play, height: 58);
        _stop = Look.Quiet(L10n.CommonStop, model.StopShow, Glyph.Stop, height: 58);
        Keys.Says(_play, L10n.ShowPlay, Keys.PlayOrStop);
        Keys.Says(_stop, L10n.CommonStop, Keys.PlayOrStop);
        _play.HorizontalAlignment = HorizontalAlignment.Stretch;
        _stop.HorizontalAlignment = HorizontalAlignment.Stretch;
        // Where Play starts the show, and what Stop stops: the current place. It can be changed here too.
        _placeText = Look.Text("", 13, Look.Dim(), wrap: false);
        _placeArrow = Look.Icon(Glyph.Down, 10, Look.Dim());
        _placeArrow.VerticalAlignment = VerticalAlignment.Center;
        _place = new Button
        {
            Content = Look.Row(6, _placeText, _placeArrow),
            Padding = new Thickness(12, 5, 12, 6),
            CornerRadius = new CornerRadius(14),
            HorizontalAlignment = HorizontalAlignment.Center,
        };
        Look.Tint(_place, Look.Palette.Background, Look.Palette.Text, fillAlpha: 0.0);
        _place.Click += (_, _) => PlacePicker.Show(ui, _place);
        _carried = Look.Text(L10n.CarriedNote, 13, Look.Dim());
        _carried.TextAlignment = TextAlignment.Center;
        _carried.HorizontalAlignment = HorizontalAlignment.Center;
        _problem = Look.Text("", 14, Look.Palette.Danger);
        _problem.TextAlignment = TextAlignment.Center;
        AutomationProperties.SetLiveSetting(_problem, Microsoft.UI.Xaml.Automation.Peers.AutomationLiveSetting.Assertive);
        _column.Children.Add(_sound);
        _column.Children.Add(Look.Column(10, _play, _stop, _carried, _place, _problem));

        _column.Padding = new Thickness(24, 8, 24, 28);
        _details = new ScrollViewer { Content = _column, VerticalScrollBarVisibility = ScrollBarVisibility.Auto };

        _body.Children.Add(_stage);
        _body.Children.Add(_details);
        _page.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        _page.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });
        _page.Children.Add(Look.TopBar("", () => model.Back(), [.. actions]));
        Grid.SetRow(_body, 1);
        _page.Children.Add(_body);
        // The layout follows the window, so a narrow or snapped window gets the stacked one.
        _page.SizeChanged += (_, size) => Arrange(size.NewSize.Width, size.NewSize.Height);
        Arrange(WindowLayout.ExpandedWidth, 720);
    }

    public FrameworkElement View => _page;

    private void Arrange(double width, double height)
    {
        var wide = WindowLayout.WidthClassFor(width) == WidthClass.Expanded;
        if (_laidOut && wide == _wide)
        {
            SizeDots(width, height);
            return;
        }
        _laidOut = true;
        _wide = wide;
        _body.ColumnDefinitions.Clear();
        _body.RowDefinitions.Clear();
        if (wide)
        {
            // Wide window: the lights fill the left side, everything to read and set sits in a column beside them.
            _body.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            _body.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(PaneWidth) });
            Grid.SetRow(_details, 0);
            Grid.SetColumn(_details, 1);
            _stage.Margin = new Thickness(24, 0, 0, 24);
            _stage.Height = double.NaN;
        }
        else
        {
            _body.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
            _body.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });
            Grid.SetRow(_details, 1);
            Grid.SetColumn(_details, 0);
            _stage.Margin = new Thickness(20, 0, 20, 8);
            _stage.Height = StageHeightWhenStacked;
        }
        _column.MaxWidth = wide ? double.PositiveInfinity : WindowLayout.ContentMaxWidth;
        SizeDots(width, height);
    }

    /// <summary>Larger dots only where the stage has the room for them in both directions.</summary>
    private void SizeDots(double width, double height)
    {
        var stageWidth = _wide ? width - PaneWidth - 24 : width - 40;
        var stageHeight = _wide ? height - 60 - 24 : StageHeightWhenStacked;
        _stage.DotScale = _wide && stageWidth >= WindowLayout.RoomyPaneWidth && stageHeight >= WindowLayout.ShortWindowHeight ? 1.5 : 1.0;
    }

    public void Update()
    {
        var model = _ui.Model;
        var config = model.ShowFor(_showId);
        if (config is null) return;
        // The show of the current place. A place the bridge carries counts as playing, and has no engine here.
        var here = model.PlayingIn(model.CurrentPlace?.Key);
        var playing = here?.Config.Id == _showId;
        var count = model.TargetCount;
        var group = model.GroupAvailable;
        var tuning = model.TuningFor(_showId);

        // Keyed on the whole show, so a show changed in the editor gets a fresh preview. A built-in show is
        // always the same object; one of the user's is compared by what is in it.
        var custom = model.CustomShowFor(_showId);
        var sameShow = custom is not null ? custom.Equals(_custom) : ReferenceEquals(config, _config);
        if (_preview is null || !sameShow || count != _previewCount || group != _previewGroup)
        {
            _preview?.Stop();
            _config = config;
            _custom = custom;
            _previewCount = count;
            _previewGroup = group;
            _preview = count > 0 ? new ShowEngine(config, count, group) : null;
        }
        if (_preview is { } preview)
        {
            preview.Speed = tuning.Speed;
            preview.Brightness = tuning.Brightness;
        }

        if (playing && model.ActiveEngine is { } live)
        {
            _preview?.Stop();
            _stage.Follow(live);
            _stage.Description = L10n.ShowIsPlayingOn(config.Name, AppModel.LightCount(count));
        }
        else if (_preview is not null && Animations.Enabled)
        {
            _stage.Follow(_preview);
            if (!_preview.IsRunning) _preview.Start(_ui.Scheduler);
            _stage.Description = L10n.ShowPreviewOf(config.Name);
        }
        else
        {
            // Animations are switched off in Windows, or there are no lights: a still picture of the colours.
            _preview?.Stop();
            _stage.Follow(null);
            _stage.Set(Still(config, count), glide: false);
            _stage.Description = L10n.ShowPreviewOf(config.Name);
        }

        _speed.Value = tuning.Speed;
        _speedValue.Text = tuning.Speed.ToString("0.00", CultureInfo.CurrentCulture) + "×";
        _brightness.Value = tuning.Brightness;
        _brightnessValue.Text = L10n.CommonPercent(Numbers.RoundToInt(tuning.Brightness * 100));

        _play.Visibility = playing ? Visibility.Collapsed : Visibility.Visible;
        _stop.Visibility = playing ? Visibility.Visible : Visibility.Collapsed;
        Look.Relabel(_play, model.Starting ? L10n.ShowStarting : L10n.ShowPlay);
        _play.IsEnabled = !model.Starting && count > 0;
        _carried.Visibility = playing && here!.OnTheBridge ? Visibility.Visible : Visibility.Collapsed;
        var label = count > 0 ? model.TargetLabel : L10n.ShowNoLights;
        var canChoose = model.Groups.Count > 1;
        _placeText.Text = label;
        _place.IsHitTestVisible = canChoose;
        _place.IsTabStop = canChoose;
        _placeArrow.Visibility = canChoose ? Visibility.Visible : Visibility.Collapsed;
        AutomationProperties.SetName(_place, canChoose ? L10n.CommonTwoParts(label, L10n.HomeChoosePlaceHint) : label);
        ShowSound();

        _microphone.Visibility = config.Listens && model.MicrophoneBlocked ? Visibility.Visible : Visibility.Collapsed;
        var problem = model.Demo && !config.Listens ? null : model.ErrorMessage;
        _problem.Text = problem ?? "";
        _problem.Visibility = problem is null ? Visibility.Collapsed : Visibility.Visible;
    }

    /// <summary>
    /// The show's sound (spec/show-sound.md): an audio file that plays in a loop with the show. A built-in show
    /// comes with one, which can be switched off here or replaced by a file of one's own; any other show gets
    /// one picked here, or fetched when it came from the community with a sound (spec/community-sound.md).
    /// It is heard on the default output of Windows; there is nothing here for choosing other speakers,
    /// because Windows gives an app no such button.
    /// </summary>
    private void ShowSound()
    {
        var model = _ui.Model;
        if (!model.CanHaveSound(_showId))
        {
            _sound.Visibility = Visibility.Collapsed;
            return;
        }
        var sound = model.SoundOf(_showId);
        var missing = model.SoundMissing(_showId);
        var comesWith = model.ComesWithSound(_showId);
        var fetching = model.FetchingSound(_showId);
        var fetchFailed = model.SoundFetchFailed(_showId);
        var shown = $"{sound?.FileName}|{sound?.CameWithApp}|{comesWith}|{missing}|{model.AddingSound}|{model.PlaySounds}|{fetching}|{fetchFailed}|{_soundProblem}|{L10n.LanguageTag}";
        if (shown != _soundShown)
        {
            _soundShown = shown;
            _sound.Children.Clear();
            _volume = null;
            _volumeValue = null;
            _soundSwitch = null;
            var heading = Look.Text(L10n.ShowSoundTitle, 14, bold: true, wrap: false);
            AutomationProperties.SetHeadingLevel(heading, Microsoft.UI.Xaml.Automation.Peers.AutomationHeadingLevel.Level2);
            _sound.Children.Add(heading);
            if (!model.PlaySounds) _sound.Children.Add(Look.Text(L10n.ShowSoundOffInSettings, 13, Look.Palette.Warning));
            if (sound is null && fetching)
            {
                // The show can be played meanwhile; the sound joins when it is there.
                var ring = new ProgressRing { IsActive = true, Width = 16, Height = 16, VerticalAlignment = VerticalAlignment.Center };
                var waiting = Look.Row(10, ring, Look.Text(L10n.ShowSoundFetching, 14, Look.Dim()));
                AutomationProperties.SetLiveSetting(waiting, Microsoft.UI.Xaml.Automation.Peers.AutomationLiveSetting.Polite);
                _sound.Children.Add(waiting);
            }
            else if (sound is null && fetchFailed)
            {
                var failed = Look.Text(L10n.ShowSoundFetchFailed, 13, Look.Palette.Warning);
                AutomationProperties.SetLiveSetting(failed, Microsoft.UI.Xaml.Automation.Peers.AutomationLiveSetting.Polite);
                _sound.Children.Add(failed);
                var again = Look.Tonal(L10n.ShowSoundFetchAgain, () => _ = model.FetchSoundAgain(_showId));
                var leave = Look.Plain(L10n.ShowSoundFetchLeave, () => model.LeaveSound(_showId));
                _sound.Children.Add(Look.Row(8, again, leave));
            }
            else if (sound is null)
            {
                _sound.Children.Add(Look.Text(L10n.ShowSoundHint, 13, Look.Dim()));
                var add = Look.Tonal(L10n.ShowSoundAdd, PickSound, Glyph.Add);
                add.HorizontalAlignment = HorizontalAlignment.Left;
                add.IsEnabled = !model.AddingSound;
                _sound.Children.Add(add);
            }
            else
            {
                if (comesWith)
                {
                    _soundSwitch = Look.Switch(model.SoundOn(_showId), L10n.ShowSoundOn, on => model.SetSoundOn(_showId, on));
                    _sound.Children.Add(Look.Split(Look.Text(L10n.ShowSoundOn, 14), _soundSwitch));
                }
                var icon = Look.Icon(Glyph.Sound, 16, Look.Dim());
                icon.VerticalAlignment = VerticalAlignment.Top;
                icon.Margin = new Thickness(0, 2, 0, 0);
                // The sound a built-in show came with has no file name to show.
                var name = Look.Text(sound.CameWithApp ? L10n.ShowSoundCameWithApp : sound.FileName, 14);
                name.IsTextSelectionEnabled = true;
                var file = new Grid { ColumnSpacing = 10 };
                file.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
                file.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
                file.Children.Add(icon);
                Grid.SetColumn(name, 1);
                file.Children.Add(name);
                _sound.Children.Add(file);
                if (missing) _sound.Children.Add(Look.Text(L10n.ShowSoundMissing, 13, Look.Palette.Warning));
                _volumeValue = Look.Text("", 14, Look.Dim(), wrap: false);
                _volume = Look.Slide(
                    Core.ShowSound.MinVolume, Core.ShowSound.MaxVolume, sound.Volume, 0.01, L10n.ShowSoundVolume,
                    value => model.SetSoundVolume(_showId, value),
                    () => model.SaveSoundVolume(_showId));
                _sound.Children.Add(Look.Column(2, Look.Split(Look.Text(L10n.ShowSoundVolume, 14, Look.Dim(), wrap: false), _volumeValue), _volume));
                var replace = Look.Tonal(sound.CameWithApp ? L10n.ShowSoundUseOwn : L10n.ShowSoundReplace, PickSound);
                replace.IsEnabled = !model.AddingSound;
                if (sound.CameWithApp)
                {
                    replace.HorizontalAlignment = HorizontalAlignment.Left;
                    _sound.Children.Add(replace);
                }
                else
                {
                    // A built-in show goes back to the sound it came with, which deletes the copy; any other show loses its sound.
                    var remove = comesWith
                        ? Look.Plain(L10n.ShowSoundBackToOwn, () =>
                        {
                            _soundProblem = null;
                            model.BackToBuiltInSound(_showId);
                        })
                        : Look.Plain(L10n.ShowSoundRemove, () =>
                        {
                            _soundProblem = null;
                            model.RemoveSound(_showId);
                        }, color: Look.Palette.Danger);
                    remove.IsEnabled = !model.AddingSound;
                    _sound.Children.Add(comesWith ? Look.Column(8, Left(replace), Left(remove)) : Look.Row(8, replace, remove));
                }
            }
            if (_soundProblem is not null)
            {
                var problem = Look.Text(_soundProblem, 13, Look.Palette.Danger);
                AutomationProperties.SetLiveSetting(problem, Microsoft.UI.Xaml.Automation.Peers.AutomationLiveSetting.Assertive);
                _sound.Children.Add(problem);
            }
        }
        if (_soundSwitch is { } toggle && toggle.IsOn != model.SoundOn(_showId)) toggle.IsOn = model.SoundOn(_showId);
        if (sound is not null && _volume is not null && _volumeValue is not null)
        {
            _volume.Value = sound.Volume;
            _volumeValue.Text = L10n.CommonPercent(Numbers.RoundToInt(sound.Volume * 100));
        }
    }

    private static Button Left(Button button)
    {
        button.HorizontalAlignment = HorizontalAlignment.Left;
        return button;
    }

    /// <summary>The person picks an audio file; the app copies it and plays the copy. A file that cannot be used is refused with a message.</summary>
    private async void PickSound()
    {
        var model = _ui.Model;
        if (model.AddingSound) return;
        if (await Platform.Files.PickSound(_ui.Window.Handle) is not { } path) return;
        _soundProblem = null;
        var refused = await model.AddSound(_showId, path);
        if (_left) return;
        _soundProblem = refused;
        ShowSound();
    }

    public void Leave()
    {
        _left = true;
        _preview?.Stop();
        _preview = null;
        _stage.Follow(null);
    }

    /// <summary>The dots as a still picture of the show's colours.</summary>
    internal static IReadOnlyList<DotVisual> Still(ShowConfig config, int count)
    {
        var dots = new DotVisual[Math.Max(0, count)];
        for (var index = 0; index < dots.Length; index++)
        {
            dots[index] = new DotVisual(new DotState(DotColor.SamplePalette(config.Palette, index / (double)dots.Length), 0.8), 0);
        }
        return dots;
    }

    private static async void OpenMicrophoneSettings()
    {
        try
        {
            await Windows.System.Launcher.LaunchUriAsync(new Uri("ms-settings:privacy-microphone"));
        }
        catch (Exception error)
        {
            Platform.AppLog.Write(error);
        }
    }
}
