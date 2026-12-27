namespace LightOfHuedot.Core.Tests;

public class ShowLinkTests
{
    [Fact]
    public void ALinkNamesItsShow()
    {
        Assert.Equal("aurora", ShowLink.ShowId("lightofhuedot://show/aurora"));
        Assert.Equal("running-dot", ShowLink.ShowId("lightofhuedot://show/running-dot"));
        Assert.Equal("custom-1b9d6bcd", ShowLink.ShowId("lightofhuedot://show/custom-1b9d6bcd"));
    }

    [Fact]
    public void TheLinkAShowGetsLeadsBackToIt()
    {
        Assert.Equal("lightofhuedot://show/aurora", ShowLink.ForShow("aurora"));
        foreach (var id in new[] { "sound", "running-dot", "custom-1b9d6bcd-bbfd-4b2d-9b5d-ab8dfbbd4bed" })
        {
            Assert.Equal(id, ShowLink.ShowId(ShowLink.ForShow(id)));
        }
    }

    [Fact]
    public void WhatComesAfterTheShowIsIgnored()
    {
        Assert.Equal("aurora", ShowLink.ShowId("lightofhuedot://show/aurora/"));
        Assert.Equal("aurora", ShowLink.ShowId("lightofhuedot://show/aurora?play=1"));
        Assert.Equal("aurora", ShowLink.ShowId("lightofhuedot://show/aurora#now"));
        Assert.Equal("aurora", ShowLink.ShowId("LightOfHuedot://Show/aurora"));
    }

    [Fact]
    public void AnythingElseIsNotALinkToAShow()
    {
        Assert.Null(ShowLink.ShowId(null));
        Assert.Null(ShowLink.ShowId(""));
        Assert.Null(ShowLink.ShowId("lightofhuedot://show"));
        Assert.Null(ShowLink.ShowId("lightofhuedot://show/"));
        Assert.Null(ShowLink.ShowId("lightofhuedot://show/aurora/play"));
        Assert.Null(ShowLink.ShowId("lightofhuedot://play/aurora"));
        Assert.Null(ShowLink.ShowId("lightofhuedot:show/aurora"));
        Assert.Null(ShowLink.ShowId("https://show/aurora"));
        Assert.Null(ShowLink.ShowId("lightofhuedot://show/au rora"));
        // A link that holds a show to add is not a link to a show's screen.
        Assert.Null(ShowLink.ShowId("lightofhuedot://import/1q1bKU7JSslTyq8"));
    }
}
