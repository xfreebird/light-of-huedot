using LightOfHuedot.Core;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Controls.Primitives;

namespace LightOfHuedot.App.Ui;

/// <summary>
/// Where shows play: the list of places, from which the current place is chosen (spec/rooms.md). Choosing
/// one never stops anything. With several Hue Bridges the places stand bridge by bridge, each bridge under its
/// name, and a bridge that does not answer is listed with what is wrong in place of its rooms
/// (spec/bridges.md).
/// </summary>
internal static class PlacePicker
{
    public static void Show(AppUi ui, FrameworkElement anchor)
    {
        var model = ui.Model;
        var places = model.Places;
        var current = model.CurrentPlace?.Key;
        var bridges = model.Bridges.ToDictionary(bridge => bridge.Bridge.Id, StringComparer.Ordinal);
        // Up and down go from place to place, as in a list.
        var list = Keys.Arrows(Look.Column(4));
        var flyout = new Flyout { Placement = FlyoutPlacementMode.BottomEdgeAlignedLeft };
        var title = Look.Text(L10n.HomePlacePickerTitle, 16, bold: true);
        AutomationProperties.SetHeadingLevel(title, Microsoft.UI.Xaml.Automation.Peers.AutomationHeadingLevel.Level2);
        list.Children.Add(new Border { Child = title, Padding = new Thickness(12, 4, 12, 8) });
        foreach (var section in places.Sections)
        {
            if (places.Several)
            {
                var heading = Look.Section(section.Name);
                heading.Margin = new Thickness(12, 10, 12, 2);
                list.Children.Add(heading);
                if (bridges.GetValueOrDefault(section.BridgeId) is { State: not BridgeState.Reachable } bridge)
                {
                    var wrong = Look.Text(StateOf(bridge.State), 13, Look.Palette.Danger);
                    wrong.Margin = new Thickness(12, 0, 12, 6);
                    list.Children.Add(wrong);
                }
            }
            foreach (var place in section.Places)
            {
                var kind = place.Kind switch
                {
                    // With several bridges no one of them is the whole home: the place has the bridge's name.
                    GroupKind.Home => places.Several ? L10n.HueBridge : L10n.PlaceWholeHome,
                    GroupKind.Zone => L10n.PlaceZone,
                    _ => L10n.PlaceRoom,
                };
                var chosen = place.Key == current;
                var count = model.Demo ? L10n.CountDots(place.LightIds.Count) : AppModel.LightCount(place.LightIds.Count);
                var detail = L10n.CommonTwoParts(kind, count);
                var words = Look.Column(1, Look.Text(place.Name, 15, bold: chosen, wrap: false), Look.Text(detail, 12.5, Look.Dim(Look.Palette.Surface), wrap: false));
                var said = L10n.CommonTwoParts(place.Name, detail);
                // What plays there is said too: a place is often chosen to stop or change what it plays.
                if (model.PlayingIn(place.Key) is { } playing)
                {
                    var state = L10n.CommonTwoParts(playing.Config.Name, HomeScreen.StateOf(playing));
                    words.Children.Add(Look.Text(state, 12.5, Look.Palette.Accent, wrap: false));
                    said = L10n.CommonTwoParts(said, state);
                }
                var item = new Button
                {
                    Content = Look.Split(words, chosen ? Look.Icon(Glyph.Check, 14, Look.Palette.Accent) : null),
                    HorizontalAlignment = HorizontalAlignment.Stretch,
                    HorizontalContentAlignment = HorizontalAlignment.Stretch,
                    Padding = new Thickness(12, 8, 12, 8),
                    CornerRadius = new CornerRadius(10),
                    MinWidth = 280,
                };
                AutomationProperties.SetName(item, said);
                AutomationProperties.SetItemStatus(item, chosen ? "selected" : "");
                Look.Tint(item, Look.Palette.Surface, Look.Palette.Text, fillAlpha: 0.0);
                item.Click += (_, _) =>
                {
                    flyout.Hide();
                    model.SelectPlace(place.Key);
                };
                list.Children.Add(item);
            }
        }
        flyout.Content = new ScrollViewer { Content = list, MaxHeight = 440, VerticalScrollBarVisibility = ScrollBarVisibility.Auto };
        flyout.ShowAt(anchor);
    }

    /// <summary>What is wrong with a bridge, or that nothing is, in a word or two.</summary>
    public static string StateOf(BridgeState state) => state switch
    {
        BridgeState.Unreachable => L10n.BridgeStateUnreachable,
        BridgeState.NeedsPairing => L10n.BridgeStateNeedsPairing,
        _ => L10n.BridgeStateReachable,
    };
}
