using LightOfHuedot.Core;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;

namespace LightOfHuedot.App.Ui;

/// <summary>
/// Home: the place the screens act on (a room, a zone or all the lights of a bridge), every show as a card
/// with its picture, the user's own shows with a way to make one or add one from a link, and what plays right
/// now: every playing place with its show, each with its own Stop (spec/rooms.md).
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
    private readonly StackPanel _playingList = new() { Spacing = 2 };
    private readonly StackPanel _column;
    private readonly Dictionary<string, Border> _badges = [];
    private string _built = "";
    private string _listed = "";
    private HashSet<string> _marked = [];

    public HomeScreen(AppUi ui)
    {
        _ui = ui;
        var model = ui.Model;

        // The wordmark: the dot that is the app's sign, and its name.
        var mark = Look.Row(10, new Dot(34) { VerticalAlignment = VerticalAlignment.Center }, Look.Text(L10n.AppName, 24, bold: true, wrap: false));
        ((Dot)mark.Children[0]).Show(Look.Palette.Accent, 1.0);
        ((TextBlock)mark.Children[1]).VerticalAlignment = VerticalAlignment.Center;
        AutomationProperties.SetHeadingLevel((TextBlock)mark.Children[1], Microsoft.UI.Xaml.Automation.Peers.AutomationHeadingLevel.Level1);
        var header = Look.Split(mark, Keys.Says(Look.Symbol(Glyph.Settings, L10n.SettingsTitle, () => model.Open(new Screen.Settings())), L10n.SettingsTitle, Keys.Settings));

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
        _place.Click += (_, _) => PlacePicker.Show(ui, _place);

        _problemText = Look.Text("", 14, Look.Palette.Danger);
        _problemAction = Look.Tonal("", () =>
        {
            if (model.NeedsPairing && model.ProblemBridge is { } bridge)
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

        // Tab stops at a grid of tiles once; the arrows go from tile to tile (spec/keyboard.md).
        Keys.Arrows(_shows, oneStop: true);
        Keys.Arrows(_own, oneStop: true);
        Keys.Arrows(_playingList);
        _column = Look.Column(16, header, _place, _problem, _shows, new Border { Height = 6 }, ownHeading, _own);
        _column.Padding = new Thickness(24, 18, 24, 28);

        _playing = new Border
        {
            Child = new ScrollViewer { Content = _playingList, MaxHeight = 248, VerticalScrollBarVisibility = ScrollBarVisibility.Auto },
            Background = Look.Brush(Look.Palette.SurfaceHigh),
            CornerRadius = new CornerRadius(22),
            Padding = new Thickness(10, 8, 12, 8),
            Margin = new Thickness(20, 0, 20, 18),
            MaxWidth = 760,
            VerticalAlignment = VerticalAlignment.Bottom,
            Visibility = Visibility.Collapsed,
        };
        // Room at the end of the list, so the last cards are not hidden under what plays.
        _playing.SizeChanged += (_, _) => MakeRoom();

        var page = new Grid();
        page.Children.Add(new ScrollViewer { Content = _column, VerticalScrollBarVisibility = ScrollBarVisibility.Auto });
        page.Children.Add(_playing);
        View = page;
    }

    public FrameworkElement View { get; }

    public void Update()
    {
        var model = _ui.Model;
        _placeText.Text = model.TargetLabel;
        // The place can be chosen once there are places: the demo has three, a bridge has them when it has answered.
        var canChoose = model.Groups.Count > 0;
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
            _marked = [];
            _shows.Children.Clear();
            foreach (var show in ShowCatalog.All) _shows.Children.Add(ShowCard(show));
            _own.Children.Clear();
            foreach (var show in model.CustomShows) _own.Children.Add(ShowCard(show.ToConfig()));
            _own.Children.Add(NewShowCard());
        }

        // Every show that plays is marked, in whichever place it plays.
        var marked = model.Playing.Select(playing => playing.Config.Id).ToHashSet();
        if (!marked.SetEquals(_marked))
        {
            foreach (var (id, badge) in _badges) badge.Visibility = marked.Contains(id) ? Visibility.Visible : Visibility.Collapsed;
            _marked = marked;
        }
        ListPlaying();
    }

    private void MakeRoom()
    {
        var shown = _playing.Visibility == Visibility.Visible;
        _column.Padding = new Thickness(24, 18, 24, shown ? Math.Max(104, _playing.ActualHeight + 44) : 28);
    }

    /// <summary>What a playing place is doing, in a word or two: playing, paused, or carried on by its bridge.</summary>
    internal static string StateOf(PlayingPlace playing) =>
        playing.OnTheBridge ? L10n.CommonOnTheBridge : playing.Engine?.IsPaused == true ? L10n.CommonPaused : L10n.CommonPlaying;

    /// <summary>
    /// The playing places in the order their shows were started, each with its show, its state and its own
    /// Stop. With several there is a line above them that counts them, and a button that stops all.
    /// </summary>
    private void ListPlaying()
    {
        var model = _ui.Model;
        var playing = model.Playing;
        var listed = string.Join("|", playing.Select(each => $"{each.Place.Key}:{each.Config.Id}:{each.Config.Name}:{each.PlaceName}:{StateOf(each)}")) + "#" + L10n.LanguageTag;
        if (listed == _listed) return;
        _listed = listed;
        _playingList.Children.Clear();
        _playing.Visibility = playing.Count == 0 ? Visibility.Collapsed : Visibility.Visible;
        if (playing.Count > 1)
        {
            var count = Look.Text(L10n.PlayingInPlaces(playing.Count), 12.5, Look.Dim(Look.Palette.SurfaceHigh), bold: true, wrap: false);
            count.VerticalAlignment = VerticalAlignment.Center;
            count.Margin = new Thickness(8, 0, 0, 0);
            AutomationProperties.SetHeadingLevel(count, Microsoft.UI.Xaml.Automation.Peers.AutomationHeadingLevel.Level2);
            _playingList.Children.Add(Look.Split(count, Keys.Says(Look.Quiet(L10n.PlayingStopAll, model.StopAll, Glyph.Stop), L10n.PlayingStopAll, Keys.StopAll)));
        }
        foreach (var each in playing)
        {
            var place = each.Place.Key;
            var show = each.Config;
            var state = playing.Count == 1 && !each.OnTheBridge && each.Engine?.IsPaused != true ? L10n.HomeNowPlaying : StateOf(each);
            var words = Look.Column(
                1,
                Look.Text(L10n.CommonTwoParts(each.PlaceName, state), 12, Look.Dim(Look.Palette.SurfaceHigh), wrap: false),
                Look.Text(show.Name, 15, bold: true, wrap: false));
            // The dot stands still where the app itself is not the one playing.
            var dot = new PulsingDot(30) { Active = !each.OnTheBridge && each.Engine?.IsPaused != true };
            var open = new Button
            {
                Content = Look.Row(12, dot, words),
                HorizontalAlignment = HorizontalAlignment.Stretch,
                HorizontalContentAlignment = HorizontalAlignment.Left,
                Padding = new Thickness(6, 4, 6, 4),
                CornerRadius = new CornerRadius(14),
            };
            AutomationProperties.SetName(open, L10n.CommonTwoParts(show.Name, L10n.CommonTwoParts(each.PlaceName, StateOf(each))));
            Look.Tint(open, Look.Palette.SurfaceHigh, Look.Palette.Text, fillAlpha: 0.0);
            // Opening what plays in a place makes that place the current one, so that the show's screen is about it.
            open.Click += (_, _) =>
            {
                model.SelectPlace(place);
                model.OpenShow(show.Id);
            };
            var stop = Look.Quiet(L10n.CommonStop, () => model.StopIn(place), Glyph.Stop);
            AutomationProperties.SetName(stop, L10n.PlayingStopIn(show.Name, each.PlaceName));
            _playingList.Children.Add(Look.Split(open, stop));
        }
        MakeRoom();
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
        // Under a pointer the tile rises and lights up (spec/tiles.md); opening it is still the click's work alone.
        return TilePointer.Attach(Look.Tint(card, Look.Palette.Surface, Look.Palette.Text, border: Look.Palette.Outline), Look.Palette.Outline);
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
        Keys.Says(card, L10n.HomeCreateNewShow, Keys.NewShow);
        card.Click += (_, _) => _ui.Model.OpenEditor(null);
        var edge = Rgb.Lerp(Look.Palette.Background, Look.Palette.Text, 0.22);
        // It stands among the tiles of the shows and answers a pointer as they do.
        return TilePointer.Attach(Look.Tint(card, Look.Palette.Background, Look.Palette.Text, fillAlpha: 0.0, border: edge), edge, shadow: false);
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
