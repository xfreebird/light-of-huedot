namespace LightOfHuedot.Core;

/// <summary>
/// How every light of one bridge was before any show touched it, so that it can be put back (spec/rooms.md,
/// section 3).
///
/// A record belongs to a light, not to a place. That is what lets it move: when another place takes a light
/// over, the record stays where it is and the new place puts the light back to what it was before any show.
///
/// A light that is on its way back keeps its record until the command that puts it back has gone out. A show
/// that starts on it in that moment takes the record over, where asking the bridge would get the colours of
/// the show that has just stopped.
/// </summary>
public sealed class LightRecords
{
    /// <summary>The lights a show is driving, or is about to.</summary>
    private readonly Dictionary<string, HueLight> _held = new(StringComparer.Ordinal);

    /// <summary>The lights being put back: what they were, and the last command that says so and is still waiting.</summary>
    private readonly Dictionary<string, (HueLight Light, HueCommand Command)> _leaving = new(StringComparer.Ordinal);

    /// <summary>Those of <paramref name="lightIds"/> of which nothing is known yet, so the bridge has to be asked.</summary>
    public IReadOnlyList<string> Missing(IEnumerable<string> lightIds) =>
        lightIds.Where(id => !_held.ContainsKey(id) && !_leaving.ContainsKey(id)).ToList();

    /// <summary>
    /// A show starts on <paramref name="lightIds"/>. A light that has a record keeps it, whichever place had it
    /// before; the others are recorded as <paramref name="fresh"/> describes them, the answer of the bridge.
    /// </summary>
    public void Take(IEnumerable<string> lightIds, IEnumerable<HueLight> fresh)
    {
        var asked = new Dictionary<string, HueLight>(StringComparer.Ordinal);
        foreach (var light in fresh) asked[light.Id] = light;
        foreach (var id in lightIds)
        {
            if (_held.ContainsKey(id)) continue;
            if (_leaving.Remove(id, out var onItsWay)) _held[id] = onItsWay.Light;
            else if (asked.TryGetValue(id, out var light)) _held[id] = light;
        }
    }

    /// <summary>
    /// The show on <paramref name="lightIds"/> is over: returns the commands that put those lights back, in
    /// the order they have to go out. Each record is kept until <see cref="Settled"/> hears that the last
    /// command for its light went out.
    /// </summary>
    public IReadOnlyList<HueCommand> Release(IEnumerable<string> lightIds)
    {
        var commands = new List<HueCommand>();
        foreach (var id in lightIds)
        {
            HueLight record;
            if (_held.Remove(id, out var held)) record = held;
            else if (_leaving.TryGetValue(id, out var onItsWay)) record = onItsWay.Light;
            else continue;
            var back = HueShowOutput.RestoreCommands(record);
            _leaving[id] = (record, back[^1]);
            commands.AddRange(back);
        }
        return commands;
    }

    /// <summary>The show on <paramref name="lightIds"/> is over and the lights stay as they are.</summary>
    public void Forget(IEnumerable<string> lightIds)
    {
        foreach (var id in lightIds)
        {
            _held.Remove(id);
            _leaving.Remove(id);
        }
    }

    /// <summary><paramref name="command"/> went out, or failed for good. If it was the last one putting a light back, that light is done with.</summary>
    public void Settled(HueCommand command)
    {
        if (command.IsGroup || command.Resource != HueCommand.Light) return;
        // By what it says, not by which object it is: the queue folds a command into one that waits.
        if (_leaving.TryGetValue(command.Id, out var onItsWay) && onItsWay.Command.Key == command.Key &&
            HueJson.Encode(onItsWay.Command.Body) == HueJson.Encode(command.Body))
        {
            _leaving.Remove(command.Id);
        }
    }

    /// <summary>The commands that were to put lights back will never go out, for example because the bridge is gone.</summary>
    public void ForgetLeaving() => _leaving.Clear();

    /// <summary>How the light was before any show, while a show drives it or it is on its way back.</summary>
    public HueLight? Of(string lightId) =>
        _held.TryGetValue(lightId, out var held) ? held : _leaving.TryGetValue(lightId, out var onItsWay) ? onItsWay.Light : null;

    /// <summary>True while a show drives the light, false once it is on its way back or was never touched.</summary>
    public bool IsHeld(string lightId) => _held.ContainsKey(lightId);

    /// <summary>The records of the lights a show drives now, for keeping them when a place is handed over.</summary>
    public IReadOnlyList<HueLight> HeldOf(IEnumerable<string> lightIds) =>
        lightIds.Where(_held.ContainsKey).Select(id => _held[id]).ToList();
}
