namespace LightOfHuedot.Core.Tests;

public class VectorPathTests
{
    [Fact]
    public void EveryKindOfCommandIsRead()
    {
        Assert.Equal(
            [
                VectorCommand.MoveTo(10f, 20f),
                VectorCommand.LineTo(30.5f, -4f),
                VectorCommand.QuadTo(1f, 2f, 3f, 4f),
                VectorCommand.CubicTo(1f, 2f, 3f, 4f, 5f, 6f),
                VectorCommand.Close,
            ],
            VectorPath.Parse("M 10 20 L 30.5 -4 Q 1 2 3 4 C 1 2 3 4 5 6 Z"));
    }

    [Fact]
    public void ExtraSpacesDoNotMatter()
    {
        Assert.Equal(
            [VectorCommand.MoveTo(1f, 2f), VectorCommand.LineTo(3f, 4f)],
            VectorPath.Parse("  M 1  2   L 3 4 "));
    }

    [Fact]
    public void NothingComesFromNothing()
    {
        Assert.Empty(VectorPath.Parse(""));
        Assert.Empty(VectorPath.Parse("   "));
    }

    [Fact]
    public void ReadingStopsAtTheFirstThingThatDoesNotFit()
    {
        VectorCommand[] start = [VectorCommand.MoveTo(1f, 2f), VectorCommand.LineTo(3f, 4f)];
        Assert.Equal(start, VectorPath.Parse("M 1 2 L 3 4 X 5 6 L 7 8"));
        Assert.Equal(start, VectorPath.Parse("M 1 2 L 3 4 L 5"));
        Assert.Equal(start, VectorPath.Parse("M 1 2 L 3 4 Q 5 six 7 8"));
        Assert.Equal(start, VectorPath.Parse("M 1 2 L 3 4 L NaN 2"));
        Assert.Equal(start, VectorPath.Parse("M 1 2 L 3 4 m 5 6"));
        Assert.Empty(VectorPath.Parse("1 2 L 3 4"));
    }
}
