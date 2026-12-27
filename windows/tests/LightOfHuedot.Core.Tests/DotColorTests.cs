namespace LightOfHuedot.Core.Tests;

public class DotColorTests
{
    [Fact]
    public void WhiteMapsToTheWhitePoint()
    {
        var xy = DotColor.ToXy(Rgb.White);
        Assert.Equal(0.3127, xy.X, 0.001);
        Assert.Equal(0.3290, xy.Y, 0.001);
    }

    [Fact]
    public void PureRedMapsToTheRedPrimary()
    {
        var xy = DotColor.ToXy(new Rgb(1.0, 0.0, 0.0));
        Assert.Equal(0.64, xy.X, 0.001);
        Assert.Equal(0.33, xy.Y, 0.001);
    }

    [Fact]
    public void BlackFallsBackToTheWhitePoint()
    {
        Assert.Equal(DotColor.WhitePoint, DotColor.ToXy(Rgb.Black));
    }

    [Fact]
    public void XyIsRoundedToFourDecimals()
    {
        var xy = DotColor.ToXy(Rgb.Hex("#7C4DFF"));
        Assert.Equal(xy.X, Math.Floor(xy.X * 10_000.0 + 0.5) / 10_000.0);
        Assert.Equal(xy.Y, Math.Floor(xy.Y * 10_000.0 + 0.5) / 10_000.0);
    }

    [Fact]
    public void HexIsParsedPerChannel()
    {
        var color = Rgb.Hex("#FF8000");
        Assert.Equal(1.0, color.R, 1e-9);
        Assert.Equal(128 / 255.0, color.G, 1e-9);
        Assert.Equal(0.0, color.B, 1e-9);
    }

    [Fact]
    public void PaletteStartsAtItsFirstColourAndWrapsAround()
    {
        Rgb[] palette = [new(1.0, 0.0, 0.0), new(0.0, 1.0, 0.0), new(0.0, 0.0, 1.0), new(1.0, 1.0, 1.0)];
        Assert.Equal(palette[0], DotColor.SamplePalette(palette, 0.0));
        Assert.Equal(palette[0], DotColor.SamplePalette(palette, 1.0));
        Assert.Equal(palette[1], DotColor.SamplePalette(palette, 0.25));
        Assert.Equal(DotColor.SamplePalette(palette, 0.25), DotColor.SamplePalette(palette, 1.25));
        Assert.Equal(DotColor.SamplePalette(palette, 0.75), DotColor.SamplePalette(palette, -0.25));
    }

    [Fact]
    public void PaletteBlendsBetweenNeighboursAndFromLastBackToFirst()
    {
        Rgb[] palette = [new(1.0, 0.0, 0.0), new(0.0, 1.0, 0.0), new(0.0, 0.0, 1.0), new(1.0, 1.0, 1.0)];
        var between = DotColor.SamplePalette(palette, 0.125);
        Assert.Equal(0.5, between.R, 1e-9);
        Assert.Equal(0.5, between.G, 1e-9);
        Assert.Equal(0.0, between.B, 1e-9);
        // Half-way between the last colour (white) and the first (red).
        var closing = DotColor.SamplePalette(palette, 0.875);
        Assert.Equal(1.0, closing.R, 1e-9);
        Assert.Equal(0.5, closing.G, 1e-9);
        Assert.Equal(0.5, closing.B, 1e-9);
    }

    [Fact]
    public void ASingleColourPaletteIsThatColourEverywhere()
    {
        var only = Rgb.Hex("#FFC857");
        Assert.Equal(only, DotColor.SamplePalette([only], 0.37));
    }

    [Fact]
    public void WarmColoursGetWarmWhiteAndCoolColoursCoolWhite()
    {
        Assert.Equal(500, DotColor.ToMirek(new Rgb(1.0, 0.0, 0.0), 153, 500));
        Assert.Equal(153, DotColor.ToMirek(new Rgb(0.0, 0.0, 1.0), 153, 500));
        Assert.Equal(327, DotColor.ToMirek(Rgb.White, 153, 500));
    }

    [Fact]
    public void TypedAddressesAreCleanedOrRejected()
    {
        Assert.Equal("192.168.1.20", HueHost.Normalise("  192.168.1.20 "));
        Assert.Equal("192.168.1.20", HueHost.Normalise("https://192.168.1.20/"));
        Assert.Equal("ecb5fa1a2b3c.local", HueHost.Normalise("ECB5FA1A2B3C.local"));
        Assert.Null(HueHost.Normalise(""));
        Assert.Null(HueHost.Normalise("192.168.1.20:8080"));
        Assert.Null(HueHost.Normalise("bridge name"));
        Assert.Null(HueHost.Normalise("user@host"));
    }

    [Fact]
    public void HalvesAreRoundedUpAsTheOtherAppsRoundThem()
    {
        Assert.Equal(3, Numbers.RoundToInt(2.5));
        Assert.Equal(-2, Numbers.RoundToInt(-2.5));
        Assert.Equal(4L, Numbers.RoundToLong(3.5));
        Assert.Equal(2, Numbers.RoundToInt(2.4999));
    }
}
