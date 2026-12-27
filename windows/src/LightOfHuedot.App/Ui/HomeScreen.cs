using LightOfHuedot.Core;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Controls.Primitives;

namespace LightOfHuedot.App.Ui;

/// <summary>
/// Home: where shows play (a room, a zone or the whole home), every show as a card with its picture, the
/// user's own shows with a way to make one or add one from a link, and what is playing right now.
/// </summary>
internal sealed class HomeScreen : IScreen
{
    private readonly AppUi _ui;
    private readonly Button _place;
    private readonly TextBlock _placeText;
    private readonly FontIcon _placeArrow;
    private readonly Border _problem;
    private readonly TextBlock _problemText;
    private readonly Button _problemAction;
    private readonly CardGrid _shows = new();
    private readonly CardGrid _own = new();
    private readonly Border _playing;
    private readonly TextBlock _playingName;
    private readonly Dictionary<string, Border> _badges = [];
    private string _built = "";
    private string? _marked;

    public HomeScreen(AppUi ui)
    {
        _ui = ui;
        var model = ui.Model;

        // The wordmark: the dot that is the app's sign, and its name.
        var mark = Look.Row(10, new Dot(34) { VerticalAlignment = VerticalAlignment.Center }, Look.Text(L10n.AppName, 24, bold: true, wrap: false));
        ((Dot)mark.Children[0]).Show(Look.Palette.Accent, 1.0);
        ((TextBlock)mark.Children[1]).VerticalAlignment = VerticalAlignment.Center;
        AutomationProperties.SetHeadingLevel((TextBlock)mark.Children[1], Microsoft.UI.Xaml.Automation.Peers.AutomationHeadingLevel.Level1);
        var header = Look.Split(mark, Look.Symbol(Glyph.Settings, L10n.SettingsTitle, () => model.Open(new Screen.Settings())));

        _placeText = Look.Text("", 14, bold: true, wrap: false);
        _placeArrow = Look.Icon(Glyph.Down, 11);
        _place = new Button
        {
            Content = Look.Row(8, _placeText, _placeArrow),
            Padding = new Thickness(16, 8, 14, 8),
            CornerRadius = new CornerRadius(18),
            HorizontalAlignment = HorizontalAlignment.Left,
        };
        _placeArrow.VerticalAlignment = VerticalAlignment.Center;
        Look.Tint(_place, Look.Palette.SurfaceHigh, Look.Palette.Text);
        _place.Click += (_, _) => ChoosePlace();

        _problemText = Look.Text("", 14, Look.Palette.Danger);
        _problemAction = Look.Tonal("", () =>
        {
            if (model.NeedsPairing && model.Bridge is { } bridge)
            {
                model.BeginPairing(new DiscoveredBridge(bridge.Id, bridge.Host, bridge.Name, null));
            }
            else
            {
                model.Refresh();
            }
        });
        _problemAction.HorizontalAlignment = HorizontalAlignment.Left;
        _problem = Look.Card(Look.Column(10, _problemText, _problemAction), padding: 16, radius: 16);
        AutomationProperties.SetLiveSetting(_problem, Microsoft.UI.Xaml.Automation.Peers.AutomationLiveSetting.Assertive);

        var ownHeading = Look.Split(
            Look.Column(2, Look.Text(L10n.HomeYourShows, 18, bold: true, wrap: false), Look.Text(L10n.HomeYourShowsHint, 13, Look.Dim())),
            Look.Tonal(L10n.ImportAction, async () => await ImportDialogs.Paste(ui), Glyph.Link));
        AutomationProperties.SetHeadingLevel((TextBlock)((StackPanel)ownHeading.Children[0]).Children[0], Microsoft.UI.Xaml.Automation.Peers.AutomationHeadingLevel.Level2);

        var column = Look.Column(16, header, _place, _problem, _shows, new Border { Height = 6 }, ownHeading, _own);
        column.Padding = new Thickness(24, 18, 24, 28);

        _playingName = Look.Text("", 15, bold: true, wrap: false);
        var playingWords = Look.Column(1, Look.Text(L10n.HomeNowPlaying, 12, Look.Dim(Look.Palette.SurfaceHigh), wrap: false), _playingName);
        var open = new Button
        {
            Content = Look.Row(12, new PulsingDot(30), playingWords),
            HorizontalAlignment = HorizontalAlignment.Stretch,
            HorizontalContentAlignment = HorizontalAlignment.Left,
            Padding = new Thickness(6, 4, 6, 4),
            CornerRadius = new CornerRadius(14),
        };
        Look.Tint(open, Look.Palette.SurfaceHigh, Look.Palette.Text, fillAlpha: 0.0);
        open.Click += (_, _) =>
        {
            if (model.ActiveShowId is { } id) model.OpenShow(id);
        };
        _playing = new Border
        {
            Child = Look.Split(open, Look.Quiet(L10n.CommonStop, model.StopShow, Glyph.Stop)),
            Background = Look.Brush(Look.Palette.SurfaceHigh),
            CornerRadius = new CornerRadius(22),
            Padding = new Thickness(10, 8, 12, 8),
            Margin = new Thickness(20, 0, 20, 18),
            MaxWidth = 760,
            VerticalAlignment = VerticalAlignment.Bottom,
            Visibility = Visibility.Collapsed,
        };

        var page = new Grid();
        page.Children.Add(new ScrollViewer { Content = column, VerticalScrollBarVisibility = ScrollBarVisibility.Auto });
        page.Children.Add(_playing);
        View = page;
    }

    public FrameworkElement View { get; }

    public void Update()
    {
        var model = _ui.Model;
        _placeText.Text = model.TargetLabel;
        // In the demo there is one made-up room; with a bridge the place can be chosen once its rooms are known.
        var canChoose = !model.Demo && model.Groups.Count > 0;
        _place.IsHitTestVisible = canChoose;
        _place.IsTabStop = canChoose;
        _placeArrow.Visibility = canChoose ? Visibility.Visible : Visibility.Collapsed;
        AutomationProperties.SetName(_place, canChoose ? L10n.CommonTwoParts(model.TargetLabel, L10n.HomeChoosePlaceHint) : model.TargetLabel);

        var problem = model.Demo ? null : model.ErrorMessage;
        _problem.Visibility = problem is null ? Visibility.Collapsed : Visibility.Visible;
        if (problem is not null)
        {
            _problemText.Text = problem;
            var label = model.NeedsPairing ? L10n.HomePairAgain : model.Refreshing ? L10n.HomeTrying : L10n.CommonTryAgain;
            Look.Relabel(_problemAction, label);
            _problemAction.IsEnabled = model.NeedsPairing || !model.Refreshing;
        }

        // The cards are built again only when the list of shows itself has changed.
        var built = string.Join("|", model.CustomShows.Select(show => $"{show.Id}:{show.GetHashCode()}")) + "#" + L10n.LanguageTag;
        if (built != _built)
        {
            _built = built;
            _badges.Clear();
            _marked = null;
            _shows.Children.Clear();
            foreach (var show in ShowCatalog.All) _shows.Children.Add(ShowCard(show));
            _own.Children.Clear();
            foreach (var show in model.CustomShows) _own.Children.Add(ShowCard(show.ToConfig()));
            _own.Children.Add(NewShowCard());
        }

        var active = model.ActiveShowId;
        if (active != _marked)
        {
            if (_marked is not null && _badges.TryGetValue(_marked, out var old)) old.Visibility = Visibility.Collapsed;
            if (active is not null && _badges.TryGetValue(active, out var now)) now.Visibility = Visibility.Visible;
            _marked = active;
        }
        var playing = active is null ? null : model.ShowFor(active);
        _playing.Visibility = playing is null ? Visibility.Collapsed : Visibility.Visible;
        if (playing is not null) _playingName.Text = playing.Name;
        // Room at the end of the list, so the last cards are not hidden under the bar.
        ((StackPanel)((ScrollViewer)((Grid)View).Children[0]).Content).Padding = new Thickness(24, 18, 24, playing is null ? 28 : 104);
    }

    private Button ShowCard(ShowConfig show)
    {
        var badge = new Border
        {
            Child = Look.Text(L10n.CommonPlaying, 12, Look.Palette.OnAccent, bold: true, wrap: false),
            Background = Look.Brush(Look.Palette.Accent),
            CornerRadius = new CornerRadius(11),
            Padding = new Thickness(10, 3, 10, 4),
            Margin = new Thickness(8),
            HorizontalAlignment = HorizontalAlignment.Left,
            VerticalAlignment = VerticalAlignment.Top,
            Visibility = Visibility.Collapsed,
        };
        _badges[show.Id] = badge;
        var picture = new Grid();
        picture.Children.Add(new ShowPicture(show));
        picture.Children.Add(badge);
        var name = Look.Text(show.Name, 15, bold: true, wrap: false);
        var tagline = Look.Text(show.Tagline, 12.5, Look.Dim(Look.Palette.Surface), maxLines: 2);
        tagline.MinHeight = 34;
        var words = Look.Column(2, name, tagline);
        words.Margin = new Thickness(6, 8, 6, 4);
        var card = new Button
        {
            Content = Look.Column(0, picture, words),
            HorizontalAlignment = HorizontalAlignment.Stretch,
            HorizontalContentAlignment = HorizontalAlignment.Stretch,
            VerticalContentAlignment = VerticalAlignment.Top,
            Padding = new Thickness(8),
            CornerRadius = new CornerRadius(20),
        };
        AutomationProperties.SetName(card, L10n.HomeOpenShow(L10n.CommonTwoParts(show.Name, show.Tagline)));
        card.Click += (_, _) => _ui.Model.OpenShow(show.Id);
        return Look.Tint(card, Look.Palette.Surface, Look.Palette.Text, border: Look.Palette.Outline);
    }

    private Button NewShowCard()
    {
        // The same shape as a show's card, with a plus where the picture would be.
        var plus = new Border
        {
            Child = Look.Icon(Glyph.Add, 26, Look.Palette.Accent),
            Width = 56,
            Height = 56,
            CornerRadius = new CornerRadius(28),
            Background = Look.Brush(Look.Palette.Accent, 0.14),
            HorizontalAlignment = HorizontalAlignment.Center,
            VerticalAlignment = VerticalAlignment.Center,
        };
        var space = new AspectBox { Child = plus };
        var name = Look.Text(L10n.HomeNewShow, 15, bold: true, wrap: false);
        var hint = Look.Text(L10n.HomeNewShowHint, 12.5, Look.Dim(Look.Palette.Background), maxLines: 2);
        hint.MinHeight = 34;
        var words = Look.Column(2, name, hint);
        words.Margin = new Thickness(6, 8, 6, 4);
        var card = new Button
        {
            Content = Look.Column(0, space, words),
            HorizontalAlignment = HorizontalAlignment.Stretch,
            HorizontalContentAlignment = HorizontalAlignment.Stretch,
            VerticalContentAlignment = VerticalAlignment.Top,
            Padding = new Thickness(8),
            CornerRadius = new CornerRadius(20),
        };
        AutomationProperties.SetName(card, L10n.HomeCreateNewShow);
        card.Click += (_, _) => _ui.Model.OpenEditor(null);
        return Look.Tint(card, Look.Palette.Background, Look.Palette.Text, fillAlpha: 0.0, border: Rgb.Lerp(Look.Palette.Background, Look.Palette.Text, 0.22));
    }

    /// <summary>Where shows play: the whole home, a room or a zone.</summary>
    private void ChoosePlace()
    {
        var model = _ui.Model;
        var list = Look.Column(4);
        var flyout = new Flyout { Placement = FlyoutPlacementMode.BottomEdgeAlignedLeft };
        list.Children.Add(new Border { Child = Look.Text(L10n.HomePlacePickerTitle, 16, bold: true), Padding = new Thickness(12, 4, 12, 8) });
        foreach (var group in model.Groups)
        {
            var kind = group.Kind switch
            {
                GroupKind.Home => L10n.PlaceWholeHome,
                GroupKind.Zone => L10n.PlaceZone,
                _ => L10n.PlaceRoom,
            };
            var chosen = group.Id == model.SelectedGroup?.Id;
            var detail = L10n.CommonTwoParts(kind, AppModel.LightCount(group.LightIds.Count));
            var words = Look.Column(1, Look.Text(group.Name, 15, bold: chosen, wrap: false), Look.Text(detail, 12.5, Look.Dim(Look.Palette.Surface), wrap: false));
            var row = Look.Split(words, chosen ? Look.Icon(Glyph.Check, 14, Look.Palette.Accent) : null);
            var item = new Button
            {
                Content = row,
                HorizontalAlignment = HorizontalAlignment.Stretch,
                HorizontalContentAlignment = HorizontalAlignment.Stretch,
                Padding = new Thickness(12, 8, 12, 8),
                CornerRadius = new CornerRadius(10),
                MinWidth = 260,
            };
            AutomationProperties.SetName(item, L10n.CommonTwoParts(group.Name, detail));
            Look.Tint(item, Look.Palette.Surface, Look.Palette.Text, fillAlpha: 0.0);
            item.Click += (_, _) =>
            {
                flyout.Hide();
                model.SelectGroup(group.Id);
            };
            list.Children.Add(item);
        }
        flyout.Content = new ScrollViewer { Content = list, MaxHeight = 420, VerticalScrollBarVisibility = ScrollBarVisibility.Auto };
        flyout.ShowAt(_place);
    }
}

/// <summary>A box that is always three wide and two high, like a show's picture, with its child in the middle.</summary>
internal sealed class AspectBox : Grid
{
    public UIElement? Child
    {
        set
        {
            Children.Clear();
            if (value is not null) Children.Add(value);
        }
    }

    protected override Windows.Foundation.Size MeasureOverride(Windows.Foundation.Size availableSize)
    {
        var width = double.IsInfinity(availableSize.Width) ? 240.0 : availableSize.Width;
        var size = new Windows.Foundation.Size(width, width * IllustrationData.Height / IllustrationData.Width);
        base.MeasureOverride(size);
        return size;
    }
}
