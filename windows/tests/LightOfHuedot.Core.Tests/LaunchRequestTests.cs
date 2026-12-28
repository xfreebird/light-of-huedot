namespace LightOfHuedot.Core.Tests;

public class LaunchRequestTests
{
    private const string Import = "lightofhuedot://import/1q1bKU7JS8s9LVdJRKlayio42NjDQMdCJjgaRhrFAUAsA";

    [Fact]
    public void AnOrdinaryStartAsksForNothing()
    {
        Assert.Equal(new LaunchRequest(), LaunchRequest.From([]));
        Assert.Equal(new LaunchRequest(), LaunchRequest.From(["", "  "]));
        Assert.Equal(new LaunchRequest(), LaunchRequest.FromCommandLine(null));
        Assert.Equal(new LaunchRequest(), LaunchRequest.FromCommandLine("\"C:\\Program Files\\Light of Huedot\\LightOfHuedot.exe\""));
    }

    [Fact]
    public void TheDemoArgumentMakesTheRunADemo()
    {
        Assert.True(LaunchRequest.From(["--demo"]).Demo);
        Assert.True(LaunchRequest.From(["--DEMO"]).Demo);
        Assert.True(LaunchRequest.From(["/demo"]).Demo);
        Assert.False(LaunchRequest.From(["--demonstration"]).Demo);
        Assert.True(LaunchRequest.FromCommandLine("LightOfHuedot.exe --demo").Demo);
    }

    [Fact]
    public void ALinkIsFoundHoweverWindowsHandsItOver()
    {
        Assert.Equal(Import, LaunchRequest.From([Import]).Link);
        Assert.Equal(Import, LaunchRequest.From(["----ms-protocol:" + Import]).Link);
        Assert.Equal(Import, LaunchRequest.From(["--link", Import]).Link);
        Assert.Equal("lightofhuedot://show/aurora", LaunchRequest.From(["LightOfHuedot://show/aurora".ToLowerInvariant()]).Link);
        Assert.Equal(
            ShowLinkCodec.WebPrefix + "1q1bKU7JS8s9LVdJRKlayio42NjDQMdCJjgaRhrFAUAsA",
            LaunchRequest.From([ShowLinkCodec.WebPrefix + "1q1bKU7JS8s9LVdJRKlayio42NjDQMdCJjgaRhrFAUAsA"]).Link);
        // The first link wins; a demo run can open one too.
        Assert.Equal(new LaunchRequest(true, Import), LaunchRequest.From(["--demo", Import, "lightofhuedot://show/zen"]));
    }

    [Fact]
    public void OtherArgumentsAreNotLinks()
    {
        Assert.Null(LaunchRequest.From(["https://example.com/", "C:\\file.txt", "--verbose"]).Link);
        Assert.Null(LaunchRequest.From(["--link"]).Link);
    }

    [Fact]
    public void AWholeCommandLineIsSplitAtSpacesOutsideQuotes()
    {
        Assert.Equal(
            ["C:\\Program Files\\App\\LightOfHuedot.exe", "--demo", Import],
            LaunchRequest.Split($"\"C:\\Program Files\\App\\LightOfHuedot.exe\"  --demo \"{Import}\""));
        Assert.Equal(
            new LaunchRequest(true, Import),
            LaunchRequest.FromCommandLine($"\"C:\\Program Files\\App\\LightOfHuedot.exe\" --demo \"{Import}\""));
        Assert.Equal(["a", "", "b"], LaunchRequest.Split("a \"\" b"));
    }
}
