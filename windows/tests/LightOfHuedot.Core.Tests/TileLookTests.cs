namespace LightOfHuedot.Core.Tests;

/// <summary>A show's tile under a pointer (spec/tiles.md).</summary>
public class TileLookTests
{
    private static TileLook Look(bool hovered = false, bool pressed = false, bool focused = false, bool animations = true) =>
        TileLook.Of(hovered, pressed, focused, animations);

    [Fact]
    public void TheNumbersAreTheRules()
    {
        Assert.Equal(1.03, TileLook.Over);
        Assert.Equal(0.98, TileLook.Pressed);
        Assert.Equal(150, TileLook.ChangeMs);
        Assert.Contains("1.03", Repo.Read("spec", "tiles.md"));
        Assert.Contains("0.98", Repo.Read("spec", "tiles.md"));
        Assert.Contains("150 ms", Repo.Read("spec", "tiles.md"));
    }

    [Fact]
    public void UnderAPointerATileGrowsItsEdgeGetsLighterAndItsShadowDeeper()
    {
        Assert.Equal(TileLook.AtRest, Look());
        Assert.Equal(new TileLook(1.03, Lit: true, Raised: true), Look(hovered: true));
        // Leaving it undoes that.
        Assert.Equal(new TileLook(1.0, Lit: false, Raised: false), Look(hovered: false));
    }

    [Fact]
    public void PressedItSinksForAsLongAsItIsHeld()
    {
        Assert.Equal(new TileLook(0.98, Lit: true, Raised: false), Look(hovered: true, pressed: true));
        Assert.Equal(1.03, Look(hovered: true, pressed: false).Scale);
    }

    [Fact]
    public void WithAnimationsOffOnlyTheEdgeChanges()
    {
        Assert.Equal(new TileLook(1.0, Lit: true, Raised: false), Look(hovered: true, animations: false));
        Assert.Equal(new TileLook(1.0, Lit: true, Raised: false), Look(hovered: true, pressed: true, animations: false));
        Assert.Equal(TileLook.AtRest, Look(animations: false));
    }

    [Fact]
    public void KeyboardFocusShowsTheSameEdgeAndNothingElse()
    {
        Assert.Equal(new TileLook(1.0, Lit: true, Raised: false), Look(focused: true));
        Assert.Equal(new TileLook(1.0, Lit: true, Raised: false), Look(focused: true, pressed: true));
        Assert.Equal(Look(hovered: true).Lit, Look(focused: true).Lit);
    }

    [Fact]
    public void AFingerChangesNothing()
    {
        // A finger never hovers: its press comes without a pointer over the tile.
        Assert.Equal(TileLook.AtRest, Look(pressed: true));
        Assert.Equal(TileLook.AtRest, Look(pressed: true, animations: false));
    }

    [Fact]
    public void TheLighterEdgeIsHalfWayToTheColourOfTheText()
    {
        var edge = new Rgb(0.2, 0.2, 0.3);
        var text = new Rgb(1.0, 1.0, 1.0);
        Assert.Equal(Rgb.Lerp(edge, text, 0.5), TileLook.LitEdge(edge, text));
        Assert.NotEqual(edge, TileLook.LitEdge(edge, text));
    }
}
