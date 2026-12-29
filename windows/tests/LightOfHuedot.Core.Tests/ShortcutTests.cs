namespace LightOfHuedot.Core.Tests;

/// <summary>The shortcuts of spec/keyboard.md, as far as the model answers them.</summary>
public class ShortcutTests
{
    [Fact]
    public void ControlCommaOpensSettingsOnceFromAnyScreen()
    {
        var model = new Net().Start(demo: true);

        Assert.True(model.Press(AppShortcut.Settings));

        Assert.IsType<Screen.Settings>(model.Stack[^1]);
        // It is open already: nothing is put on top of it.
        Assert.False(model.Press(AppShortcut.Settings));
        Assert.Single(model.Stack);
        model.Back();
        model.OpenShow("aurora");
        Assert.True(model.Press(AppShortcut.Settings));
        Assert.Equal(2, model.Stack.Count);
        // Back goes to where one came from.
        model.Back();
        Assert.IsType<Screen.Show>(model.Stack[^1]);
    }

    [Fact]
    public void ControlNOpensANewShowAndNeverASecondEditorOverTheFirst()
    {
        var model = new Net().Start(demo: true);

        Assert.True(model.Press(AppShortcut.NewShow));

        Assert.IsType<Screen.Editor>(model.Stack[^1]);
        Assert.True(model.EditorIsNew);
        var draft = model.EditorDraft! with { Name = "Mine" };
        model.UpdateDraft(draft);
        Assert.False(model.Press(AppShortcut.NewShow));
        Assert.Equal(draft, model.EditorDraft);
        // Settings over the editor keeps what was being made.
        Assert.True(model.Press(AppShortcut.Settings));
        Assert.False(model.Press(AppShortcut.NewShow));
        model.Back();
        Assert.Equal(draft, model.EditorDraft);
    }

    [Fact]
    public void ControlEnterPlaysTheShowOnScreenAndStopsItWhenItPlaysHere()
    {
        var net = new Net();
        var model = net.Start(demo: true);
        // On Home no show is on screen.
        Assert.False(model.Press(AppShortcut.PlayOrStop));
        model.OpenShow("aurora");

        Assert.True(model.Press(AppShortcut.PlayOrStop));

        net.Scheduler.AdvanceBy(1_000);
        var playing = Assert.Single(model.Playing);
        Assert.Equal("aurora", playing.Config.Id);
        Assert.Equal(model.CurrentPlace!.Key, playing.Place.Key);

        Assert.True(model.Press(AppShortcut.PlayOrStop));

        Assert.Empty(model.Playing);
        // Another show on screen, while a show plays here: this one takes its place, as its Play button would.
        model.Press(AppShortcut.PlayOrStop);
        net.Scheduler.AdvanceBy(1_000);
        model.OpenShow("ocean");
        Assert.True(model.Press(AppShortcut.PlayOrStop));
        net.Scheduler.AdvanceBy(1_000);
        Assert.Equal("ocean", Assert.Single(model.Playing).Config.Id);
        // A show that plays in another place is not the one that plays here: the key starts it here.
        model.SelectPlace(model.Groups[1].Key);
        Assert.True(model.Press(AppShortcut.PlayOrStop));
        net.Scheduler.AdvanceBy(1_000);
        Assert.Equal(2, model.Playing.Count);
    }

    [Fact]
    public void ControlFullStopStopsEveryShow()
    {
        var net = new Net();
        var model = net.Start(demo: true);
        Assert.False(model.Press(AppShortcut.StopAll));
        model.StartShow(model.ShowFor("aurora")!, model.Groups[0].Key);
        model.StartShow(model.ShowFor("ocean")!, model.Groups[1].Key);
        net.Scheduler.AdvanceBy(1_000);
        model.Press(AppShortcut.Settings);

        Assert.True(model.Press(AppShortcut.StopAll));

        Assert.Empty(model.Playing);
        // It stops shows and leaves the screen alone.
        Assert.IsType<Screen.Settings>(model.Stack[^1]);
    }

    [Fact]
    public void BeforeThereIsABridgeOrTheDemoNoShortcutDoesAnything()
    {
        var net = new Net();
        var model = net.Start();
        Assert.Equal(Phase.Connect, model.Phase);

        foreach (var shortcut in Enum.GetValues<AppShortcut>()) Assert.False(model.Press(shortcut));

        Assert.Empty(model.Stack);
        Assert.Null(model.EditorDraft);
    }

    [Fact]
    public void WhileABridgeIsSearchedForNoShortcutLeavesThatScreen()
    {
        var model = new Net().Start(demo: true);
        model.Open(new Screen.AddBridge());

        foreach (var shortcut in Enum.GetValues<AppShortcut>()) Assert.False(model.Press(shortcut));

        Assert.IsType<Screen.AddBridge>(Assert.Single(model.Stack));
    }

    [Fact]
    public void TheListIsTheContractsList()
    {
        var contract = Repo.Read("spec", "keyboard.md");
        Assert.Contains("| Command or Control + , | Settings |", contract);
        Assert.Contains("| Command or Control + N | A new show of one's own |", contract);
        Assert.Contains("| Command or Control + Return | Play the show on screen, or stop it if it plays here |", contract);
        Assert.Contains("| Command or Control + . | Stop every show |", contract);
        Assert.Equal(4, Enum.GetValues<AppShortcut>().Length);
    }
}
