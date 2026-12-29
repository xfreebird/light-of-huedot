namespace LightOfHuedot.Core;

/// <summary>
/// How a show's tile on the home screen looks at one moment (spec/tiles.md). Under a pointer (a mouse, a
/// trackpad, a pen that hovers) it rises a little and lights up, and sinks while it is pressed. A finger
/// changes nothing: it never hovers. With "Animation effects" switched off in Windows the tile neither grows
/// nor sinks, and its lighter edge alone says where the pointer is. Keyboard focus shows that same edge.
///
/// It says how a tile looks and nothing else: being under a pointer starts no show, no sound and no request
/// to a bridge.
/// </summary>
/// <param name="Scale">The tile's size, 1 being its own.</param>
/// <param name="Lit">Whether its edge is the lighter one.</param>
/// <param name="Raised">Whether its shadow is the deeper one.</param>
public readonly record struct TileLook(double Scale, bool Lit, bool Raised)
{
    /// <summary>The size of a tile under a pointer, and of one that is pressed there.</summary>
    public const double Over = 1.03;
    public const double Pressed = 0.98;

    /// <summary>How long the change takes, easing out, in either direction.</summary>
    public const int ChangeMs = 150;

    /// <summary>How far the edge goes from its own colour towards the colour of the text.</summary>
    public const double EdgeMix = 0.5;

    public static TileLook AtRest => new(1.0, Lit: false, Raised: false);

    /// <summary>
    /// The look of a tile that a pointer is over (<paramref name="hovered"/>), that is held down
    /// (<paramref name="pressed"/>) or that the keyboard is on (<paramref name="focused"/>).
    /// <paramref name="animations"/> is false when the system has them switched off.
    /// </summary>
    public static TileLook Of(bool hovered, bool pressed, bool focused, bool animations)
    {
        // A press without a pointer over the tile is a finger's or the keyboard's, which is as it always was.
        var held = hovered && pressed;
        return new TileLook(
            !animations ? 1.0 : held ? Pressed : hovered ? Over : 1.0,
            Lit: hovered || focused,
            Raised: hovered && !held && animations);
    }

    /// <summary>The lighter edge: the tile's own edge, half way to the colour of the text.</summary>
    public static Rgb LitEdge(Rgb edge, Rgb text) => Rgb.Lerp(edge, text, EdgeMix);
}
