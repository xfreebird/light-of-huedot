using LightOfHuedot.Core;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;

namespace LightOfHuedot.App.Ui;

/// <summary>
/// The first screen: the app looks for Hue Bridges on the network and lists what it finds. A bridge that
/// does not show up can be reached by its address, and the app can be tried without any bridge.
/// The same search is what "Add a bridge" in Settings opens, for one more bridge: there it has a way back and
/// no demo, and a bridge that is already paired is shown as paired and cannot be chosen (spec/bridges.md).
/// </summary>
internal sealed class ConnectScreen : IScreen
{
    private readonly AppUi _ui;
    private readonly PulsingDot _dot = new(132) { HorizontalAlignment = HorizontalAlignment.Center };
    private readonly TextBlock _status;
    private readonly TextBlock _help;
    private readonly StackPanel _bridges = new() { Spacing = 8 };
    private readonly Button _again;
    private readonly bool _adding;
    private string _listed = "";

    /// <param name="adding">True when it was opened from Settings for one more bridge.</param>
    public ConnectScreen(AppUi ui, bool adding = false)
    {
        _ui = ui;
        _adding = adding;
        var model = ui.Model;
        var name = Look.Text(L10n.AppName, 30, bold: true, wrap: false);
        name.HorizontalAlignment = HorizontalAlignment.Center;
        AutomationProperties.SetHeadingLevel(name, Microsoft.UI.Xaml.Automation.Peers.AutomationHeadingLevel.Level1);
        var intro = Look.Text(L10n.ConnectIntro, 15, Look.Dim());
        intro.TextAlignment = TextAlignment.Center;
        intro.HorizontalAlignment = HorizontalAlignment.Center;

        _status = Look.Text("", 15, bold: true);
        _status.TextAlignment = TextAlignment.Center;
        _status.HorizontalAlignment = HorizontalAlignment.Center;
        AutomationProperties.SetLiveSetting(_status, Microsoft.UI.Xaml.Automation.Peers.AutomationLiveSetting.Polite);
        _help = Look.Text(L10n.ConnectNoneFoundHelpWindows, 14, Look.Dim());
        _help.TextAlignment = TextAlignment.Center;

        _again = Look.Tonal(L10n.ConnectSearchAgain, model.StartScan, Glyph.Refresh);
        var address = Look.Tonal(L10n.ConnectEnterAddress, AskForAddress);
        var demo = Look.Plain(L10n.ConnectTryDemo, model.EnterDemo);
        foreach (var button in new[] { _again, address, demo }) button.HorizontalAlignment = HorizontalAlignment.Stretch;

        var column = Look.Column(
            14,
            _dot,
            adding ? null : name,
            adding ? null : intro,
            new Border { Height = 8 },
            _status,
            _help,
            _bridges,
            new Border { Height = 4 },
            _again,
            address,
            adding ? null : demo);
        column.MaxWidth = 440;
        column.Margin = new Thickness(28, adding ? 12 : 36, 28, 36);
        column.VerticalAlignment = VerticalAlignment.Center;
        var scroll = new ScrollViewer { Content = column, VerticalScrollBarVisibility = ScrollBarVisibility.Auto };
        if (!adding)
        {
            View = scroll;
            return;
        }
        var page = new Grid();
        page.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        page.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });
        page.Children.Add(Look.TopBar(L10n.SettingsAddBridge, () => model.Back()));
        Grid.SetRow(scroll, 1);
        page.Children.Add(scroll);
        View = page;
    }

    public FrameworkElement View { get; }

    public void Update()
    {
        var model = _ui.Model;
        var found = model.Discovered;
        _dot.Active = model.Scanning;
        _status.Text = found.Count > 0 ? L10n.ConnectFoundTitle : model.Scanning ? L10n.ConnectSearching : L10n.ConnectNoneFoundTitle;
        _help.Visibility = found.Count == 0 && !model.Scanning ? Visibility.Visible : Visibility.Collapsed;
        _again.Visibility = model.Scanning ? Visibility.Collapsed : Visibility.Visible;

        var listed = string.Join("|", found.Select(bridge => $"{bridge.Id}@{bridge.Host}@{bridge.Name}@{model.IsPaired(bridge.Id)}"));
        if (listed == _listed) return;
        _listed = listed;
        _bridges.Children.Clear();
        Keys.Arrows(_bridges);
        foreach (var bridge in found) _bridges.Children.Add(BridgeRow(bridge));
    }

    private Button BridgeRow(DiscoveredBridge bridge)
    {
        // The address and the end of the bridge's id tell two bridges with the same name apart.
        var tail = bridge.Id.Length > 6 ? bridge.Id[^6..] : bridge.Id;
        var name = bridge.Name ?? L10n.HueBridge;
        var detail = L10n.CommonTwoParts(bridge.Host, tail.ToUpperInvariant());
        var words = Look.Column(2, Look.Text(name, 15, bold: true, wrap: false), Look.Text(detail, 13, Look.Dim(Look.Palette.Surface), wrap: false));
        // A bridge this device is paired with already is shown as paired and cannot be chosen.
        var paired = _ui.Model.IsPaired(bridge.Id);
        var row = Look.Split(
            words,
            paired ? Look.Text(L10n.ConnectPaired, 13, Look.Dim(Look.Palette.Surface), wrap: false) : Look.Icon(Glyph.Later, 12, Look.Dim(Look.Palette.Surface)));
        var button = new Button
        {
            Content = row,
            HorizontalAlignment = HorizontalAlignment.Stretch,
            HorizontalContentAlignment = HorizontalAlignment.Stretch,
            Padding = new Thickness(18, 12, 16, 12),
            CornerRadius = new CornerRadius(16),
        };
        AutomationProperties.SetName(button, paired ? L10n.CommonTwoParts(L10n.CommonTwoParts(name, detail), L10n.ConnectPaired) : L10n.CommonTwoParts(name, detail));
        button.IsEnabled = !paired;
        button.Click += (_, _) => _ui.Model.BeginPairing(bridge);
        return Look.Tint(button, Look.Palette.Surface, Look.Palette.Text, border: Look.Palette.Outline);
    }

    /// <summary>A bridge the search did not find can still be reached by the address the Hue app shows for it.</summary>
    private async void AskForAddress()
    {
        var box = new TextBox { PlaceholderText = "192.168.1.20", Header = L10n.ConnectBridgeAddress, InputScope = NumberScope() };
        box.Resources["TextControlBorderBrushFocused"] = Look.Brush(Look.Palette.Accent);
        var problem = Look.Text("", 13, Look.Palette.Danger);
        problem.Visibility = Visibility.Collapsed;
        AutomationProperties.SetLiveSetting(problem, Microsoft.UI.Xaml.Automation.Peers.AutomationLiveSetting.Assertive);
        var dialog = new ContentDialog
        {
            Title = L10n.ConnectEnterAddress,
            Content = Look.Column(12, box, Look.Text(L10n.ConnectAddressHint, 13, Look.Dim(Look.Palette.Surface)), problem),
            PrimaryButtonText = L10n.ConnectConnect,
            CloseButtonText = L10n.CommonCancel,
            DefaultButton = ContentDialogButton.Primary,
        };
        dialog.PrimaryButtonClick += async (_, pressed) =>
        {
            // The dialog stays open while the address is checked, and when nothing answers there.
            var wait = pressed.GetDeferral();
            dialog.IsPrimaryButtonEnabled = false;
            dialog.PrimaryButtonText = L10n.ConnectChecking;
            var wrong = await _ui.Model.ConnectManually(box.Text);
            dialog.PrimaryButtonText = L10n.ConnectConnect;
            dialog.IsPrimaryButtonEnabled = true;
            if (wrong is not null)
            {
                problem.Text = wrong;
                problem.Visibility = Visibility.Visible;
                pressed.Cancel = true;
            }
            wait.Complete();
        };
        await _ui.Ask(dialog);
    }

    private static Microsoft.UI.Xaml.Input.InputScope NumberScope()
    {
        var scope = new Microsoft.UI.Xaml.Input.InputScope();
        scope.Names.Add(new Microsoft.UI.Xaml.Input.InputScopeName(Microsoft.UI.Xaml.Input.InputScopeNameValue.Url));
        return scope;
    }
}

/// <summary>Pairing: the user presses the button on the bridge, and the app waits for it for half a minute.</summary>
internal sealed class PairScreen : IScreen
{
    private readonly AppUi _ui;
    private readonly PulsingDot _dot = new(150) { HorizontalAlignment = HorizontalAlignment.Center };
    private readonly TextBlock _heading;
    private readonly TextBlock _state;
    private readonly TextBlock _note;
    private readonly TextBlock _bridge;
    private readonly Button _again;

    public PairScreen(AppUi ui)
    {
        _ui = ui;
        _heading = Centered(Look.Text(L10n.PairPressButton, 24, bold: true));
        AutomationProperties.SetHeadingLevel(_heading, Microsoft.UI.Xaml.Automation.Peers.AutomationHeadingLevel.Level1);
        _state = Centered(Look.Text("", 16, Look.Dim()));
        AutomationProperties.SetLiveSetting(_state, Microsoft.UI.Xaml.Automation.Peers.AutomationLiveSetting.Polite);
        _note = Centered(Look.Text("", 14, Look.Palette.Warning));
        _bridge = Centered(Look.Text("", 13, Look.Dim()));
        _again = Look.Primary(L10n.CommonTryAgain, () =>
        {
            if (_ui.Model.PairTarget is { } target) _ui.Model.BeginPairing(target);
        });
        _again.HorizontalAlignment = HorizontalAlignment.Center;

        var column = Look.Column(16, _dot, _heading, _state, _note, _again, _bridge);
        column.MaxWidth = 460;
        column.Margin = new Thickness(28, 12, 28, 48);
        column.VerticalAlignment = VerticalAlignment.Center;

        var page = new Grid();
        page.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        page.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });
        page.Children.Add(Look.TopBar("", () => ui.Model.Back()));
        var scroll = new ScrollViewer { Content = column, VerticalScrollBarVisibility = ScrollBarVisibility.Auto };
        Grid.SetRow(scroll, 1);
        page.Children.Add(scroll);
        View = page;
    }

    public FrameworkElement View { get; }

    private static TextBlock Centered(TextBlock block)
    {
        block.TextAlignment = TextAlignment.Center;
        block.HorizontalAlignment = HorizontalAlignment.Center;
        return block;
    }

    public void Update()
    {
        var model = _ui.Model;
        var target = model.PairTarget;
        _bridge.Text = target is null ? "" : L10n.CommonTwoParts(target.Name ?? L10n.HueBridge, target.Host);
        var waiting = model.PairState as PairState.Waiting;
        _dot.Active = waiting is not null;
        _note.Text = waiting?.Note ?? "";
        _note.Visibility = string.IsNullOrEmpty(waiting?.Note) ? Visibility.Collapsed : Visibility.Visible;
        _again.Visibility = model.PairState is PairState.TimedOut or PairState.Failed ? Visibility.Visible : Visibility.Collapsed;
        switch (model.PairState)
        {
            case PairState.Waiting counting:
                _state.Text = L10n.PairWaiting(counting.SecondsLeft);
                _state.Foreground = Look.Brush(Look.Dim());
                break;
            case PairState.TimedOut:
                _state.Text = L10n.PairTimedOut;
                _state.Foreground = Look.Brush(Look.Palette.Text);
                break;
            case PairState.Failed failed:
                _state.Text = failed.Message;
                _state.Foreground = Look.Brush(Look.Palette.Danger);
                break;
            default:
                _state.Text = "";
                break;
        }
    }
}

/// <summary>The two dialogs of "Add from a link": where the link is pasted, and the question before a show is kept.</summary>
internal static class ImportDialogs
{
    /// <summary>Asks for a link and hands it to the app, which then offers the show it holds or says why not.</summary>
    public static async Task Paste(AppUi ui)
    {
        var box = new TextBox
        {
            PlaceholderText = ShowLinkCodec.WebPrefix + "…",
            AcceptsReturn = false,
            TextWrapping = TextWrapping.Wrap,
            MinHeight = 84,
            MaxHeight = 160,
        };
        box.Resources["TextControlBorderBrushFocused"] = Look.Brush(Look.Palette.Accent);
        AutomationProperties.SetName(box, L10n.ImportPrompt);
        Action? pasted = null;
        var paste = Look.Tonal(L10n.ImportPaste, async () =>
        {
            if (await Platform.Sharing.Pasted() is not { } text) return;
            box.Text = text.Trim();
            pasted?.Invoke();
        }, Glyph.Paste);
        paste.HorizontalAlignment = HorizontalAlignment.Left;
        var dialog = new ContentDialog
        {
            Title = L10n.ImportPrompt,
            Content = Look.Column(12, box, paste),
            PrimaryButtonText = L10n.ImportContinue,
            CloseButtonText = L10n.CommonCancel,
            DefaultButton = ContentDialogButton.Primary,
            IsPrimaryButtonEnabled = false,
        };
        // The box says that its text changed only once it is on screen, so the button is also set by hand.
        void Sync() => dialog.IsPrimaryButtonEnabled = !string.IsNullOrWhiteSpace(box.Text);
        pasted = Sync;
        box.TextChanged += (_, _) => Sync();
        // A link that is already on the clipboard is most likely the one the user came here with.
        if (await Platform.Sharing.Pasted() is { } waiting && ShowLinkCodec.LooksLikeLink(waiting)) box.Text = waiting.Trim();
        Sync();
        if (await ui.Ask(dialog) != ContentDialogResult.Primary) return;
        ui.Model.OfferImport(box.Text);
    }

    /// <summary>What the person answered to a show a link brought.</summary>
    public enum Choice
    {
        Cancel,
        Add,
        AddWithSound,
    }

    /// <summary>
    /// Shows what a link holds (its name, its steps, how it looks) and asks whether to keep it. When the link
    /// names a sound beside the show, it says so and how large the file is, and offers the show with its sound
    /// or without it; nothing is fetched before that choice (spec/community-sound.md, section 4).
    /// </summary>
    public static async Task<Choice> Confirm(AppUi ui, CustomShow show, CommunitySound? sound)
    {
        var config = show.ToConfig();
        // Small dots, so six of them stand in one row of the dialog.
        var stage = new DotStage(padding: 16, radius: 20) { Height = 120, DotScale = 0.6, Description = L10n.ShowPreviewOf(show.Name) };
        var preview = new ShowEngine(config, AppModel.DemoDots, groupAvailable: true);
        if (Animations.Enabled)
        {
            stage.Follow(preview);
            preview.Start(ui.Scheduler);
        }
        else if (show.Steps.FirstOrDefault(step => step.Colors.Count > 0) is { } first)
        {
            // Windows is set to show no animations: the show's first colours, standing still.
            stage.Set(DotStage.Still(first, AppModel.DemoDots), glide: false);
        }
        var name = Look.Text(show.Name.Length > 0 ? show.Name : CustomShow.DefaultName, 18, bold: true);
        var facts = Look.Text(config.Tagline, 14, Look.Dim(Look.Palette.Surface));
        var note = Look.Text(L10n.ImportNote, 13, Look.Dim(Look.Palette.Surface));
        // With a sound there are two ways to add the show. Three buttons in the dialog's own row are a third of
        // its width each, which cuts their texts; the two stand in the sheet instead, one under the other.
        var choice = Choice.Cancel;
        ContentDialog? asked = null;
        void Choose(Choice chosen)
        {
            choice = chosen;
            asked?.Hide();
        }
        Grid? comesWith = null;
        StackPanel? ways = null;
        if (sound is not null)
        {
            var icon = Look.Icon(Glyph.Sound, 16, Look.Dim(Look.Palette.Surface));
            icon.VerticalAlignment = VerticalAlignment.Top;
            icon.Margin = new Thickness(0, 2, 8, 0);
            var says = Look.Text(L10n.ImportSoundNote(AppModel.SizeText(sound.Size)), 13, Look.Dim(Look.Palette.Surface));
            Grid.SetColumn(says, 1);
            comesWith = new Grid();
            comesWith.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            comesWith.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            comesWith.Children.Add(icon);
            comesWith.Children.Add(says);
            var with = Look.Primary(L10n.ImportAddWithSound, () => Choose(Choice.AddWithSound));
            var without = Look.Tonal(L10n.ImportAddWithoutSound, () => Choose(Choice.Add));
            with.HorizontalAlignment = HorizontalAlignment.Stretch;
            without.HorizontalAlignment = HorizontalAlignment.Stretch;
            ways = Look.Column(8, with, without);
            ways.Margin = new Thickness(0, 4, 0, 0);
        }
        var dialog = new ContentDialog
        {
            Title = L10n.ImportTitle,
            Content = Look.Column(12, stage, name, facts, comesWith, note, ways),
            CloseButtonText = L10n.CommonCancel,
        };
        if (sound is null)
        {
            dialog.PrimaryButtonText = L10n.ImportAdd;
            dialog.DefaultButton = ContentDialogButton.Primary;
        }
        asked = dialog;
        try
        {
            var answer = await ui.Ask(dialog);
            if (sound is null) return answer == ContentDialogResult.Primary ? Choice.Add : Choice.Cancel;
            return choice;
        }
        finally
        {
            preview.Stop();
            stage.Follow(null);
        }
    }
}
