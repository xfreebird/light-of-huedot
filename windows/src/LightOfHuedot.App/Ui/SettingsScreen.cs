using LightOfHuedot.Core;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;

namespace LightOfHuedot.App.Ui;

/// <summary>
/// Settings: the Hue Bridges (or the demo), each with what is wrong with it and the way out, and the way to
/// add one more; how the app looks; what happens around a show, with the switch that lets the bridge carry a
/// show on; and things worth knowing.
/// </summary>
internal sealed class SettingsScreen : IScreen
{
    private readonly AppUi _ui;
    private readonly StackPanel _bridge = Keys.Arrows(new StackPanel { Spacing = 12 });
    private readonly Dictionary<Appearance, Button> _appearances = [];
    private readonly StackPanel _refused = new() { Spacing = 6 };
    private string _bridgeShown = "";
    private string _refusedShown = "";

    public SettingsScreen(AppUi ui)
    {
        _ui = ui;
        var model = ui.Model;

        var looks = new Grid { ColumnSpacing = 8 };
        foreach (var appearance in AppearanceKeys.All)
        {
            var label = appearance switch
            {
                Appearance.Light => L10n.SettingsAppearanceLight,
                Appearance.Dark => L10n.SettingsAppearanceDark,
                _ => L10n.SettingsAppearanceSystem,
            };
            var choice = Look.Tonal(label, () => model.UpdateAppearance(appearance));
            choice.HorizontalAlignment = HorizontalAlignment.Stretch;
            looks.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            Grid.SetColumn(choice, looks.Children.Count);
            looks.Children.Add(choice);
            _appearances[appearance] = choice;
        }

        var restore = Look.Switch(model.RestoreOnStop, L10n.SettingsRestoreLights, model.UpdateRestoreOnStop);
        var awake = Look.Switch(model.KeepAwake, L10n.SettingsKeepAwake, model.UpdateKeepAwake);
        // On by default: when the app cannot keep playing, the bridge carries the show on (spec/on-the-bridge.md).
        var carryOn = Look.Switch(model.CarryOn, L10n.SettingsCarryOn, model.UpdateCarryOn);
        // On by default, and this computer's own: off, no show makes a sound (spec/show-sound.md, section 5).
        var playSounds = Look.Switch(model.PlaySounds, L10n.SettingsPlaySounds, model.UpdatePlaySounds);
        var shows = Look.Column(
            16,
            Look.Split(Look.Column(2, Look.Text(L10n.SettingsPlaySounds, 15), Look.Text(L10n.SettingsPlaySoundsDetail, 13, Look.Dim(Look.Palette.Surface))), playSounds),
            Look.Split(Look.Column(2, Look.Text(L10n.SettingsRestoreLights, 15), Look.Text(L10n.SettingsRestoreLightsDetail, 13, Look.Dim(Look.Palette.Surface))), restore),
            Look.Split(Look.Column(2, Look.Text(L10n.SettingsKeepAwake, 15), Look.Text(L10n.SettingsKeepAwakeDetail, 13, Look.Dim(Look.Palette.Surface))), awake),
            Look.Split(Look.Column(2, Look.Text(L10n.SettingsCarryOn, 15), Look.Text(L10n.SettingsCarryOnDetail, 13, Look.Dim(Look.Palette.Surface)), _refused), carryOn));
        AutomationProperties.SetLiveSetting(_refused, Microsoft.UI.Xaml.Automation.Peers.AutomationLiveSetting.Polite);

        var notes = Look.Column(
            12,
            Look.Text(L10n.SettingsFlashingNote, 13.5, Look.Dim(Look.Palette.Surface)),
            Look.Text(L10n.SettingsBackgroundNoteWindows, 13.5, Look.Dim(Look.Palette.Surface)));

        var column = Look.Column(
            10,
            Look.Card(_bridge),
            Heading(L10n.SettingsAppearance),
            Look.Card(looks),
            Heading(L10n.SettingsShowsSection),
            Look.Card(shows),
            Heading(L10n.SettingsGoodToKnow),
            Look.Card(notes),
            Version());
        column.MaxWidth = WindowLayout.ContentMaxWidth;
        column.Margin = new Thickness(24, 8, 24, 32);

        var page = new Grid();
        page.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        page.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });
        page.Children.Add(Look.TopBar(L10n.SettingsTitle, () => model.Back()));
        var scroll = new ScrollViewer { Content = column, VerticalScrollBarVisibility = ScrollBarVisibility.Auto };
        Grid.SetRow(scroll, 1);
        page.Children.Add(scroll);
        View = page;
    }

    public FrameworkElement View { get; }

    private static FrameworkElement Heading(string text)
    {
        var heading = Look.Section(text);
        heading.Margin = new Thickness(6, 14, 0, 0);
        return heading;
    }

    private static TextBlock Version()
    {
        // The version, and the build in brackets when the packaging script gave one: "1.0.0 (5)".
        var version = typeof(SettingsScreen).Assembly.GetName().Version;
        var shown = version is null ? "" : $"{version.Major}.{version.Minor}.{version.Build}";
        if (version is { Revision: > 0 }) shown += $" ({version.Revision})";
        var text = Look.Text(L10n.CommonTwoParts(L10n.AppName, shown), 12.5, Look.Dim(), wrap: false);
        text.HorizontalAlignment = HorizontalAlignment.Center;
        text.Margin = new Thickness(0, 14, 0, 0);
        return text;
    }

    public void Update()
    {
        var model = _ui.Model;
        foreach (var (appearance, button) in _appearances)
        {
            var chosen = appearance == model.Appearance;
            // What is chosen is filled with the tint; the other two are quiet.
            Look.Tint(button, chosen ? Look.Palette.Accent : Look.Palette.SurfaceHigh, chosen ? Look.Palette.OnAccent : Look.Palette.Text);
            if (button.Content is StackPanel { Children.Count: > 0 } content && content.Children[^1] is TextBlock words)
            {
                words.Foreground = Look.Brush(chosen ? Look.Palette.OnAccent : Look.Palette.Text);
            }
            AutomationProperties.SetItemStatus(button, chosen ? "selected" : "");
        }

        var bridges = model.Bridges;
        // A bridge that could not take a show is named under the switch, until it takes one.
        var refused = string.Join("|", bridges.Where(bridge => bridge.CarryRefused).Select(bridge => bridge.Name));
        if (refused != _refusedShown)
        {
            _refusedShown = refused;
            _refused.Children.Clear();
            foreach (var bridge in bridges.Where(bridge => bridge.CarryRefused))
            {
                _refused.Children.Add(Look.Text(L10n.SettingsCarryOnRefused(bridge.Name), 13, Look.Palette.Warning));
            }
            _refused.Visibility = refused.Length == 0 ? Visibility.Collapsed : Visibility.Visible;
        }

        var shown = $"{model.Demo}|{model.Refreshing}|{L10n.LanguageTag}|" + string.Join(
            "|", bridges.Select(bridge => $"{bridge.Bridge.Id}@{bridge.Bridge.Host}@{bridge.Name}@{bridge.State}@{bridge.Problem}@{bridge.Lights}"));
        if (shown == _bridgeShown) return;
        _bridgeShown = shown;
        _bridge.Children.Clear();
        if (model.Demo)
        {
            _bridge.Children.Add(Look.Text(L10n.SettingsDemoMode, 16, bold: true));
            _bridge.Children.Add(Look.Text(L10n.SettingsDemoNote, 13.5, Look.Dim(Look.Palette.Surface)));
            // Started with two bridges, for checks and pictures: they are listed as paired ones would be.
            if (bridges.Count > 1)
            {
                foreach (var bridge in bridges)
                {
                    _bridge.Children.Add(Divider());
                    _bridge.Children.Add(Look.Text(bridge.Name, 15, bold: true));
                    _bridge.Children.Add(Fact(L10n.HueBridge, PlacePicker.StateOf(bridge.State)));
                    _bridge.Children.Add(Fact(L10n.SettingsLights, L10n.CountDots(bridge.Lights)));
                }
                _bridge.Children.Add(Divider());
            }
            var leave = Look.Tonal(L10n.SettingsLeaveDemo, model.LeaveDemo);
            leave.HorizontalAlignment = HorizontalAlignment.Left;
            _bridge.Children.Add(leave);
            return;
        }
        if (bridges.Count == 0) return;
        var several = bridges.Count > 1;
        foreach (var bridge in bridges)
        {
            // With one bridge everything is as it was. With several each stands under its own name.
            if (several && !ReferenceEquals(bridge, bridges[0])) _bridge.Children.Add(Divider());
            _bridge.Children.Add(Look.Text(several ? bridge.Name : L10n.HueBridge, 16, bold: true));
            if (!several) _bridge.Children.Add(Fact(L10n.CommonName, bridge.Name));
            _bridge.Children.Add(Fact(L10n.CommonIpAddress, bridge.Bridge.Host));
            if (bridge.State == BridgeState.Reachable)
            {
                _bridge.Children.Add(Fact(L10n.SettingsLights, AppModel.LightCount(bridge.Lights)));
            }
            else
            {
                // What is wrong, and the way out.
                _bridge.Children.Add(Look.Text(PlacePicker.StateOf(bridge.State), 14, Look.Palette.Danger, bold: true));
                if (bridge.Problem is { } problem) _bridge.Children.Add(Look.Text(problem, 13.5, Look.Dim(Look.Palette.Surface)));
            }
            var known = bridge.Bridge;
            var wayOut = bridge.State switch
            {
                BridgeState.NeedsPairing => Look.Tonal(L10n.HomePairAgain, () => model.BeginPairing(new DiscoveredBridge(known.Id, known.Host, known.Name, null))),
                BridgeState.Unreachable => Look.Tonal(model.Refreshing ? L10n.HomeTrying : L10n.CommonTryAgain, model.Refresh, Glyph.Refresh),
                _ => null,
            };
            if (wayOut is not null) wayOut.IsEnabled = bridge.State == BridgeState.NeedsPairing || !model.Refreshing;
            var disconnect = Look.Plain(L10n.SettingsDisconnect, () => AskToDisconnect(known.Id, several ? bridge.Name : null), color: Look.Palette.Danger);
            if (several) AutomationProperties.SetName(disconnect, L10n.CommonTwoParts(L10n.SettingsDisconnect, bridge.Name));
            if (several || wayOut is not null) _bridge.Children.Add(Look.Row(8, wayOut, several ? disconnect : null));
            if (!several)
            {
                var refresh = Look.Tonal(model.Refreshing ? L10n.SettingsRefreshing : L10n.SettingsRefreshShort, model.Refresh, Glyph.Refresh);
                refresh.IsEnabled = !model.Refreshing;
                _bridge.Children.Add(Look.Row(8, refresh, disconnect));
            }
        }
        if (several)
        {
            _bridge.Children.Add(Divider());
            // Refreshing asks every bridge.
            var refresh = Look.Tonal(model.Refreshing ? L10n.SettingsRefreshing : L10n.SettingsRefreshShort, model.Refresh, Glyph.Refresh);
            refresh.IsEnabled = !model.Refreshing;
            _bridge.Children.Add(Look.Row(8, refresh, AddBridge()));
        }
        else
        {
            var add = AddBridge();
            add.HorizontalAlignment = HorizontalAlignment.Left;
            _bridge.Children.Add(add);
        }
    }

    /// <summary>"Add a bridge" opens the same search the app starts with, for one more Hue Bridge.</summary>
    private Button AddBridge() => Look.Tonal(L10n.SettingsAddBridge, () =>
    {
        _ui.Model.Open(new Screen.AddBridge());
        _ui.Model.StartScan();
    }, Glyph.Add);

    private static Border Divider() => new()
    {
        Height = 1,
        Background = Look.Brush(Look.Palette.Outline),
        Margin = new Thickness(0, 4, 0, 4),
    };

    private static Grid Fact(string name, string value)
    {
        var shown = Look.Text(value, 14, wrap: false);
        shown.IsTextSelectionEnabled = true;
        return Look.Split(Look.Text(name, 14, Look.Dim(Look.Palette.Surface), wrap: false), shown);
    }

    /// <param name="named">The bridge's name when several are paired: the question then says which one, and that only its shows stop.</param>
    private async void AskToDisconnect(string bridgeId, string? named)
    {
        var title = named is null ? L10n.SettingsDisconnectTitle : L10n.SettingsDisconnectNamedTitle(named);
        var message = named is null ? L10n.SettingsDisconnectMessage : L10n.SettingsDisconnectNamedMessage;
        if (await _ui.Confirm(title, message, L10n.SettingsDisconnect, L10n.CommonCancel))
        {
            _ui.Model.DisconnectBridge(bridgeId);
        }
    }
}
