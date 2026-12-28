using LightOfHuedot.Core;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;

namespace LightOfHuedot.App.Ui;

/// <summary>Settings: the bridge (or the demo), how the app looks, what happens around a show, and things worth knowing.</summary>
internal sealed class SettingsScreen : IScreen
{
    private readonly AppUi _ui;
    private readonly StackPanel _bridge = new() { Spacing = 12 };
    private readonly Dictionary<Appearance, Button> _appearances = [];
    private string _bridgeShown = "";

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
        var shows = Look.Column(
            16,
            Look.Split(Look.Column(2, Look.Text(L10n.SettingsRestoreLights, 15), Look.Text(L10n.SettingsRestoreLightsDetail, 13, Look.Dim(Look.Palette.Surface))), restore),
            Look.Split(Look.Column(2, Look.Text(L10n.SettingsKeepAwake, 15), Look.Text(L10n.SettingsKeepAwakeDetail, 13, Look.Dim(Look.Palette.Surface))), awake));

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

        var shown = $"{model.Demo}|{model.Bridge?.Id}|{model.Bridge?.Host}|{model.Bridge?.Name}|{model.Lights.Count}|{model.Refreshing}";
        if (shown == _bridgeShown) return;
        _bridgeShown = shown;
        _bridge.Children.Clear();
        if (model.Demo)
        {
            _bridge.Children.Add(Look.Text(L10n.SettingsDemoMode, 16, bold: true));
            _bridge.Children.Add(Look.Text(L10n.SettingsDemoNote, 13.5, Look.Dim(Look.Palette.Surface)));
            var leave = Look.Tonal(L10n.SettingsLeaveDemo, model.LeaveDemo);
            leave.HorizontalAlignment = HorizontalAlignment.Left;
            _bridge.Children.Add(leave);
            return;
        }
        if (model.Bridge is not { } bridge) return;
        _bridge.Children.Add(Look.Text(L10n.HueBridge, 16, bold: true));
        _bridge.Children.Add(Fact(L10n.CommonName, bridge.Name));
        _bridge.Children.Add(Fact(L10n.CommonIpAddress, bridge.Host));
        _bridge.Children.Add(Fact(L10n.SettingsLights, AppModel.LightCount(model.Lights.Count(light => light.SupportsDimming))));
        var refresh = Look.Tonal(model.Refreshing ? L10n.SettingsRefreshing : L10n.SettingsRefreshShort, model.Refresh, Glyph.Refresh);
        refresh.IsEnabled = !model.Refreshing;
        var disconnect = Look.Plain(L10n.SettingsDisconnect, AskToDisconnect, color: Look.Palette.Danger);
        _bridge.Children.Add(Look.Row(8, refresh, disconnect));
    }

    private static Grid Fact(string name, string value)
    {
        var shown = Look.Text(value, 14, wrap: false);
        shown.IsTextSelectionEnabled = true;
        return Look.Split(Look.Text(name, 14, Look.Dim(Look.Palette.Surface), wrap: false), shown);
    }

    private async void AskToDisconnect()
    {
        if (await _ui.Confirm(L10n.SettingsDisconnectTitle, L10n.SettingsDisconnectMessage, L10n.SettingsDisconnect, L10n.CommonCancel))
        {
            _ui.Model.DisconnectBridge();
        }
    }
}
