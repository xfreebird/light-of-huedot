namespace LightOfHuedot.Core;

/// <summary>One paired bridge and the places it has now. A bridge that cannot be reached has none.</summary>
public sealed record BridgePlaces(string Id, string Name, IReadOnlyList<HueGroup> Places);

/// <summary>
/// The places of every paired bridge as one list, and what each of them is called (spec/bridges.md, sections
/// 1 and 2).
///
/// With one bridge nothing names the bridge, and its places are called what the bridge calls them. With
/// several:
/// - the places are listed bridge by bridge, the bridges in the order they were paired, each under its name;
/// - two bridges of the same name are told apart by the last six characters of their ids;
/// - the place for all the lights of a bridge is named after the bridge;
/// - a place that is named by itself has its bridge's name added only when another bridge has a place of
///   that name.
/// </summary>
public sealed class PlaceList
{
    private const int IdTail = 6;

    /// <summary>A bridge as it is listed: its name as it is written, and its places as they are called.</summary>
    public sealed record Section(string BridgeId, string Name, IReadOnlyList<HueGroup> Places);

    public PlaceList(IReadOnlyList<BridgePlaces> bridges)
    {
        Several = bridges.Count > 1;
        var names = BridgeNames(bridges.Select(bridge => (bridge.Id, bridge.Name)).ToList());
        Sections = bridges.Select(bridge =>
        {
            var name = names[bridge.Id];
            var places = bridge.Places.Select(place =>
            {
                var theirs = place.BridgeId == bridge.Id ? place : place with { BridgeId = bridge.Id };
                // No one bridge of several is the whole home: the place for all its lights has its name.
                return Several && theirs.Kind == GroupKind.Home ? theirs with { Name = name } : theirs;
            }).ToList();
            return new Section(bridge.Id, name, places);
        }).ToList();
        All = Sections.SelectMany(section => section.Places).ToList();
    }

    /// <summary>Whether there is more than one bridge, which is when a bridge is named at all.</summary>
    public bool Several { get; }

    /// <summary>The bridges in the order they were paired.</summary>
    public IReadOnlyList<Section> Sections { get; }

    /// <summary>Every place, bridge by bridge.</summary>
    public IReadOnlyList<HueGroup> All { get; }

    /// <summary>The name of a bridge as it is written, or null with one bridge, which nothing names.</summary>
    public string? BridgeName(string bridgeId) =>
        Several ? Sections.FirstOrDefault(section => section.BridgeId == bridgeId)?.Name : null;

    /// <summary>The place a key (<see cref="HueGroup.Key"/>) stands for, or null when no bridge has it now.</summary>
    public HueGroup? Place(string? key) => All.FirstOrDefault(place => place.Key == key);

    /// <summary>
    /// What a place is called where it stands by itself: on the button that says where shows play, in what is
    /// playing, in a message.
    /// </summary>
    public string NameAlone(HueGroup place)
    {
        // What it is called in the list as it is now: a show may have started when there were more bridges,
        // or fewer. One can also still be playing in a place whose bridge has stopped answering and lists none.
        var listed = Place(place.Key)?.Name;
        if (BridgeName(place.BridgeId) is not { } bridge) return listed ?? place.Name;
        var name = listed ?? (place.Kind == GroupKind.Home ? bridge : place.Name);
        var elsewhere = Sections.Any(section =>
            section.BridgeId != place.BridgeId &&
            section.Places.Any(other => string.Equals(other.Name, name, StringComparison.OrdinalIgnoreCase)));
        return elsewhere ? L10n.PlaceOnBridge(name, bridge) : name;
    }

    /// <summary>
    /// The place the screens act on: the one that was chosen, or, when no bridge has that one now, the first
    /// place of the first bridge that has any.
    /// </summary>
    public HueGroup? Current(string? chosenKey) => Place(chosenKey) ?? First();

    /// <summary>
    /// The first place of the first bridge that has one. A room comes before the place for all the lights of
    /// the bridge, as it does when a bridge has just been paired: nobody should light a whole home by pressing
    /// Play in a place they did not choose.
    /// </summary>
    public HueGroup? First()
    {
        var places = Sections.FirstOrDefault(section => section.Places.Count > 0)?.Places;
        if (places is null) return null;
        return places.FirstOrDefault(place => place.Kind == GroupKind.Room) ?? places[0];
    }

    /// <summary>
    /// What each bridge is called, by its id. Few people rename a bridge, so two often have the same name:
    /// each of those is written with the last six characters of its id after it, in capitals.
    /// </summary>
    public static IReadOnlyDictionary<string, string> BridgeNames(IReadOnlyList<(string Id, string Name)> bridges)
    {
        static string Same(string name) => name.Trim().ToLowerInvariant();
        var times = bridges.GroupBy(bridge => Same(bridge.Name)).ToDictionary(group => group.Key, group => group.Count());
        var names = new Dictionary<string, string>(StringComparer.Ordinal);
        foreach (var (id, name) in bridges)
        {
            var tail = id.Length > IdTail ? id[^IdTail..] : id;
            names[id] = times[Same(name)] > 1 ? L10n.CommonTwoParts(name, tail.ToUpperInvariant()) : name;
        }
        return names;
    }
}
