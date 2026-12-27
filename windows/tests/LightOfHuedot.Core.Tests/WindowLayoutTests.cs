namespace LightOfHuedot.Core.Tests;

public class WindowLayoutTests
{
    [Fact]
    public void AWindowIsCompactBelow600AndExpandedFrom840()
    {
        Assert.Equal(WidthClass.Compact, WindowLayout.WidthClassFor(320));
        Assert.Equal(WidthClass.Compact, WindowLayout.WidthClassFor(411));
        Assert.Equal(WidthClass.Compact, WindowLayout.WidthClassFor(599.9));
        Assert.Equal(WidthClass.Medium, WindowLayout.WidthClassFor(600));
        Assert.Equal(WidthClass.Medium, WindowLayout.WidthClassFor(839.9));
        Assert.Equal(WidthClass.Expanded, WindowLayout.WidthClassFor(840));
        Assert.Equal(WidthClass.Expanded, WindowLayout.WidthClassFor(1280));
    }

    [Fact]
    public void TheHomeGridGrowsWithTheWindow()
    {
        Assert.Equal(2, WindowLayout.HomeColumnsFor(360));
        Assert.Equal(2, WindowLayout.HomeColumnsFor(411));
        Assert.Equal(3, WindowLayout.HomeColumnsFor(600));
        Assert.Equal(4, WindowLayout.HomeColumnsFor(840));
        Assert.Equal(6, WindowLayout.HomeColumnsFor(1280));
    }

    [Fact]
    public void TheHomeGridNeverHasFewerThanTwoColumns()
    {
        Assert.Equal(2, WindowLayout.HomeColumnsFor(0));
        Assert.Equal(2, WindowLayout.HomeColumnsFor(200));
        Assert.Equal(2, WindowLayout.HomeColumnsFor(280));
    }

    [Fact]
    public void AWiderWindowNeverGetsFewerColumns()
    {
        var last = 0;
        for (var width = 200; width <= 2_000; width += 10)
        {
            var columns = WindowLayout.HomeColumnsFor(width);
            Assert.True(columns >= last, $"{width} gives {columns} columns after {last}");
            last = columns;
        }
    }

    [Fact]
    public void EveryCardKeepsAtLeast160WhenThereAreMoreThanTwoColumns()
    {
        for (var width = 360; width <= 2_000; width += 10)
        {
            var columns = WindowLayout.HomeColumnsFor(width);
            if (columns > 2)
            {
                var card = (width - 32.0 - 12.0 * (columns - 1)) / columns;
                Assert.True(card >= 160, $"{width} gives cards of {card}");
            }
        }
    }
}
