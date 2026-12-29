namespace LightOfHuedot.Core;

/// <summary>
/// The three places of demo mode, so that shows in several places can be tried without a bridge
/// (spec/rooms.md): the demo room with six dots, and two more with four and three. They share no dots, and
/// nothing here ever reaches a light.
///
/// Demo mode is one bridge that is not there, which is what a person sees. For checks and pictures it can be
/// started with two (spec/bridges.md, section 6): the first then has the demo room and the place with four
/// dots, the second the place with three.
/// </summary>
public static class DemoPlaces
{
    /// <summary>The demo room, the place demo mode starts in.</summary>
    public const string RoomId = "demo-room";
    public const string KitchenId = "demo-kitchen";
    public const string BedroomId = "demo-bedroom";

    /// <summary>The demo bridge, and the second one of a demo with two.</summary>
    public const string BridgeId = "demo";
    public const string SecondBridgeId = "demo-2";

    /// <summary>The most bridges demo mode can be started with.</summary>
    public const int MaxBridges = 2;

    /// <summary>Demo mode's bridges with their places: one bridge with all three, or two that share them out. Read each time, so that the names follow the language.</summary>
    public static IReadOnlyList<BridgePlaces> Bridges(int count)
    {
        var room = Place(BridgeId, RoomId, L10n.DemoRoom, 6);
        var kitchen = Place(BridgeId, KitchenId, L10n.DemoKitchen, 4);
        if (count < MaxBridges)
        {
            return [new BridgePlaces(BridgeId, L10n.DemoBridgeFirst, [room, kitchen, Place(BridgeId, BedroomId, L10n.DemoBedroom, 3)])];
        }
        return
        [
            new BridgePlaces(BridgeId, L10n.DemoBridgeFirst, [room, kitchen]),
            new BridgePlaces(SecondBridgeId, L10n.DemoBridgeSecond, [Place(SecondBridgeId, BedroomId, L10n.DemoBedroom, 3)]),
        ];
    }

    private static HueGroup Place(string bridgeId, string id, string name, int dots) => new(
        id,
        name,
        GroupKind.Room,
        Enumerable.Range(1, dots).Select(number => $"{id}-{number}").ToList(),
        id,
        bridgeId);
}
