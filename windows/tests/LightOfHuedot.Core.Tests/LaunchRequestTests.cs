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
    public void TheIntroPlaysUnlessTheStartSaysOtherwise()
    {
        Assert.True(new LaunchRequest().Intro);
        Assert.Null(new LaunchRequest().IntroAt);
        Assert.True(LaunchRequest.From(["--demo"]).Intro);
        Assert.False(LaunchRequest.From(["--no-intro"]).Intro);
        Assert.False(LaunchRequest.From(["--demo", "--NO-INTRO"]).Intro);
        Assert.True(LaunchRequest.From(["--no-introduction"]).Intro);
        Assert.Equal(new LaunchRequest(Demo: true, Intro: false), LaunchRequest.FromCommandLine("LightOfHuedot.exe --demo --no-intro"));

        // One moment to hold, in seconds with a point, whatever the regional format of Windows is.
        Assert.Equal(1.2, LaunchRequest.From(["--intro-at", "1.2"]).IntroAt);
        Assert.Equal(0.0, LaunchRequest.From(["--intro-at", "0"]).IntroAt);
        Assert.Equal(new LaunchRequest(Demo: true, IntroAt: 2.2), LaunchRequest.From(["--demo", "--intro-at", "2.2"]));
        Assert.Null(LaunchRequest.From(["--intro-at"]).IntroAt);
        Assert.Null(LaunchRequest.From(["--intro-at", "soon"]).IntroAt);
        Assert.Null(LaunchRequest.From(["--intro-at", "-1"]).IntroAt);
        Assert.Null(LaunchRequest.From(["--intro-at", "NaN"]).IntroAt);
        // What follows the option is its moment, never a link or another option.
        Assert.Equal(new LaunchRequest(IntroAt: 1.5, Link: Import), LaunchRequest.From(["--intro-at", "1.5", Import]));
        Assert.False(LaunchRequest.From(["--intro-at", "--demo"]).Demo);
    }

    [Fact]
    public void ADemoCanBeStartedWithTwoBridges()
    {
        Assert.Equal(1, LaunchRequest.From(["--demo"]).DemoBridges);
        Assert.Equal(new LaunchRequest(Demo: true, DemoBridges: 2), LaunchRequest.From(["--demo", "--demo-bridges", "2"]));
        Assert.Equal(2, LaunchRequest.FromCommandLine("LightOfHuedot.exe --demo --demo-bridges 2 --no-intro").DemoBridges);
        // Never more than two, never fewer than one, and what is not a number changes nothing.
        Assert.Equal(2, LaunchRequest.From(["--demo-bridges", "9"]).DemoBridges);
        Assert.Equal(1, LaunchRequest.From(["--demo-bridges", "0"]).DemoBridges);
        Assert.Equal(1, LaunchRequest.From(["--demo-bridges", "two"]).DemoBridges);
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
