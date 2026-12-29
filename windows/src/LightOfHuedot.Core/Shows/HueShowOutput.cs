namespace LightOfHuedot.Core;

/// <summary>
/// Turns engine frames into bridge commands for a fixed list of lights (dot <c>i</c> is <c>lights[i]</c>).
///
/// Every setting in a command costs the bridge a separate radio message, so only what actually changed since
/// the last command to that light is sent.
/// </summary>
public sealed class HueShowOutput
{
    private const double OffThreshold = 0.001;
    private const double BrightnessThreshold = 0.5;
    private const double XyThreshold = 0.002;
    private const int RestoreTransitionMs = 400;

    /// <summary>What a light was last told, as far as we know. Null means "not known".</summary>
    private sealed class Sent
    {
        public bool? On;
        public double? Brightness;
        public double? X;
        public double? Y;
        public int? Mirek;

        public void Forget()
        {
            On = null;
            Brightness = null;
            X = null;
            Y = null;
            Mirek = null;
        }
    }

    private readonly IReadOnlyList<HueLight> _lights;
    private readonly string? _groupedLightId;
    private readonly Action<HueCommand> _submit;
    private readonly Func<long>? _now;
    private readonly Dictionary<string, Sent> _sent = new(StringComparer.Ordinal);

    /// <summary>What the show last asked of each light, and when the light has faded there.</summary>
    private readonly Dictionary<string, (DotState State, double FadedAtMs)> _told = new(StringComparer.Ordinal);

    /// <param name="lights">The lights in dot order.</param>
    /// <param name="groupedLightId">What reaches all of them at once, or null.</param>
    /// <param name="submit">Where the commands go.</param>
    /// <param name="now">The clock fades are measured by; without one a fade never gets any shorter.</param>
    public HueShowOutput(IReadOnlyList<HueLight> lights, string? groupedLightId, Action<HueCommand> submit, Func<long>? now = null)
    {
        _now = now;
        _lights = lights;
        _groupedLightId = groupedLightId;
        _submit = submit;
        foreach (var light in lights) _sent[light.Id] = new Sent();
    }

    /// <summary>Sends what <paramref name="frame"/> asks for and returns how many commands that took.</summary>
    public int Apply(RenderedFrame frame)
    {
        var commands = 0;
        if (frame.All is { } all)
        {
            if (_groupedLightId is { } groupId && _lights.Count > 1)
            {
                _submit(GroupCommand(groupId, all));
                commands += 1;
            }
            else
            {
                foreach (var light in _lights)
                {
                    if (Send(light, all)) commands += 1;
                }
            }
        }
        foreach (var (index, command) in frame.Dots)
        {
            if (index < 0 || index >= _lights.Count) continue;
            if (Send(_lights[index], command)) commands += 1;
        }
        return commands;
    }

    /// <summary>Call when <paramref name="command"/> did not reach the bridge: the next command to those lights is then complete again.</summary>
    public void Forget(HueCommand command)
    {
        if (command.IsGroup)
        {
            foreach (var memory in _sent.Values) memory.Forget();
        }
        else if (_sent.TryGetValue(command.Id, out var memory))
        {
            memory.Forget();
        }
    }

    /// <summary>
    /// Sends each light what the show last told it, complete, whatever the light is thought to know. It fades
    /// over what is left of its fade, and at least as long as a light that is put back.
    /// </summary>
    public void Repeat()
    {
        var now = _now?.Invoke() ?? 0L;
        foreach (var light in _lights)
        {
            if (!_told.TryGetValue(light.Id, out var told)) continue;
            _sent[light.Id].Forget();
            Send(light, new DotCommand(told.State, Math.Max(RestoreTransitionMs, told.FadedAtMs - now)));
        }
    }

    private void Told(HueLight light, DotCommand command) =>
        _told[light.Id] = (command.State, (_now?.Invoke() ?? 0L) + Math.Max(0.0, command.TransitionMs));

    private bool Send(HueLight light, DotCommand command)
    {
        if (!_sent.TryGetValue(light.Id, out var memory)) return false;
        var body = new JsonMap();
        var state = command.State;
        if (state.Brightness <= OffThreshold)
        {
            if (memory.On != false)
            {
                body["on"] = new JsonMap { ["on"] = false };
                // A lamp that was switched off gets its full state again when it comes back.
                memory.Forget();
                memory.On = false;
            }
        }
        else
        {
            if (memory.On != true)
            {
                body["on"] = new JsonMap { ["on"] = true };
                memory.On = true;
            }
            var percent = Percent(state.Brightness);
            if (memory.Brightness is not { } before || Math.Abs(before - percent) >= BrightnessThreshold)
            {
                body["dimming"] = new JsonMap { ["brightness"] = percent };
                memory.Brightness = percent;
            }
            if (light.SupportsColor)
            {
                var xy = DotColor.ToXy(state.Color);
                if (memory.X is not { } beforeX || memory.Y is not { } beforeY ||
                    Math.Abs(beforeX - xy.X) >= XyThreshold || Math.Abs(beforeY - xy.Y) >= XyThreshold)
                {
                    body["color"] = new JsonMap { ["xy"] = new JsonMap { ["x"] = xy.X, ["y"] = xy.Y } };
                    memory.X = xy.X;
                    memory.Y = xy.Y;
                }
            }
            else if (light.SupportsColorTemperature)
            {
                var mirek = DotColor.ToMirek(state.Color, light.MirekMin, light.MirekMax);
                if (memory.Mirek != mirek)
                {
                    body["color_temperature"] = new JsonMap { ["mirek"] = mirek };
                    memory.Mirek = mirek;
                }
            }
        }
        if (body.Count == 0) return false;
        Told(light, command);
        body["dynamics"] = new JsonMap { ["duration"] = Duration(command.TransitionMs) };
        _submit(new HueCommand(HueCommand.Light, light.Id, body));
        return true;
    }

    private HueCommand GroupCommand(string groupId, DotCommand command)
    {
        foreach (var light in _lights) Told(light, command);
        var body = new JsonMap();
        var state = command.State;
        if (state.Brightness <= OffThreshold)
        {
            body["on"] = new JsonMap { ["on"] = false };
            foreach (var memory in _sent.Values)
            {
                memory.Forget();
                memory.On = false;
            }
        }
        else
        {
            var percent = Percent(state.Brightness);
            var xy = DotColor.ToXy(state.Color);
            if (_sent.Values.Any(memory => memory.On != true)) body["on"] = new JsonMap { ["on"] = true };
            body["dimming"] = new JsonMap { ["brightness"] = percent };
            if (_lights.Any(light => light.SupportsColor))
            {
                body["color"] = new JsonMap { ["xy"] = new JsonMap { ["x"] = xy.X, ["y"] = xy.Y } };
            }
            foreach (var light in _lights)
            {
                if (!_sent.TryGetValue(light.Id, out var memory)) continue;
                memory.On = true;
                memory.Brightness = percent;
                if (light.SupportsColor)
                {
                    memory.X = xy.X;
                    memory.Y = xy.Y;
                }
                // A room command carries no colour temperature, so white-only lamps get theirs next time.
                memory.Mirek = null;
            }
        }
        body["dynamics"] = new JsonMap { ["duration"] = Duration(command.TransitionMs) };
        return new HueCommand(HueCommand.GroupedLight, groupId, body);
    }

    /// <summary>Engine brightness (0..1) as the bridge's percentage: 1..100, one decimal.</summary>
    public static double Percent(double brightness) =>
        Numbers.RoundToLong(Math.Clamp(brightness * 100.0, 1.0, 100.0) * 10.0) / 10.0;

    private static int Duration(double transitionMs) => Math.Max(0, Numbers.RoundToInt(transitionMs));

    /// <summary>
    /// The commands that put a light back the way <paramref name="light"/> describes it, as it was before the
    /// show began, in the order they go out. Colour and brightness are always written, also for a light that
    /// was off, and only then is such a light switched off: writing its state is what ends a drift the bridge
    /// may have left in the light (spec/on-the-bridge.md, section 6).
    /// </summary>
    public static IReadOnlyList<HueCommand> RestoreCommands(HueLight light)
    {
        if (light.IsOn) return [RestoreCommand(light)];
        var off = new HueCommand(
            HueCommand.Light, light.Id, new JsonMap { ["on"] = new JsonMap { ["on"] = false } }, Lane: HueCommand.OffLane);
        var state = StateOf(light);
        return state.Count == 0 ? [off] : [new HueCommand(HueCommand.Light, light.Id, state), off];
    }

    /// <summary>
    /// Gives a light the colour and the brightness <paramref name="light"/> describes, without switching it on
    /// or off: this ends a drift and leaves the rest to whoever uses the light now. Null when the light has
    /// neither.
    /// </summary>
    public static HueCommand? StateCommand(HueLight light)
    {
        var state = StateOf(light);
        return state.Count == 0 ? null : new HueCommand(HueCommand.Light, light.Id, state);
    }

    /// <summary>Puts a light that was on back the way <paramref name="light"/> describes it; one that was off is switched off.</summary>
    public static HueCommand RestoreCommand(HueLight light)
    {
        var body = new JsonMap();
        if (!light.IsOn)
        {
            body["on"] = new JsonMap { ["on"] = false };
            return new HueCommand(HueCommand.Light, light.Id, body);
        }
        body["on"] = new JsonMap { ["on"] = true };
        foreach (var (name, value) in StateOf(light)) body[name] = value;
        body["dynamics"] = new JsonMap { ["duration"] = RestoreTransitionMs };
        return new HueCommand(HueCommand.Light, light.Id, body);
    }

    private static JsonMap StateOf(HueLight light)
    {
        var body = new JsonMap();
        if (light.SupportsDimming)
        {
            body["dimming"] = new JsonMap { ["brightness"] = Math.Clamp(light.Brightness, 1.0, 100.0) };
        }
        if (light.Mirek is { } mirek && light.SupportsColorTemperature)
        {
            body["color_temperature"] = new JsonMap { ["mirek"] = mirek };
        }
        else if (light.X is { } x && light.Y is { } y && light.SupportsColor)
        {
            body["color"] = new JsonMap { ["xy"] = new JsonMap { ["x"] = x, ["y"] = y } };
        }
        return body;
    }
}
