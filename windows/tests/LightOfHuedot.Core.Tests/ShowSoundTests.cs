namespace LightOfHuedot.Core.Tests;

/// <summary>A sound for a show (spec/show-sound.md, sections 1 to 3).</summary>
public class ShowSoundTests
{
    private static ShowConfig Show(AppModel model, string id) => model.ShowFor(id)!;

    private static (Net Net, AppModel Model, string Kept) Demo(TempFolder folder)
    {
        var kept = Path.Combine(folder.Path, "kept");
        var net = new Net { SoundFolder = kept };
        return (net, net.Start(demo: true), kept);
    }

    [Fact]
    public async Task ThePickedFileIsCopiedAndTheCopyIsWhatTheShowHas()
    {
        using var folder = new TempFolder();
        var (net, model, kept) = Demo(folder);
        var picked = folder.File("Rain on a roof.MP3");
        Assert.Null(model.SoundOf("aurora"));
        Assert.True(model.CanHaveSound("aurora"));

        Assert.Null(await model.AddSound("aurora", picked));

        Assert.Equal(new ShowSound("Rain on a roof.MP3", 1.0), model.SoundOf("aurora"));
        Assert.False(model.SoundMissing("aurora"));
        Assert.Equal(["aurora.mp3"], Directory.GetFiles(kept).Select(Path.GetFileName));
        Assert.Equal("Rain on a roof.MP3", net.Settings.Get("tuning.soundName.aurora"));
        Assert.Equal("1", net.Settings.Get("tuning.soundVolume.aurora"));
        // The original can be deleted: the show has its own copy, also after a restart.
        File.Delete(picked);
        var again = net.Start(demo: true);
        Assert.Equal("Rain on a roof.MP3", again.SoundOf("aurora")?.FileName);
        Assert.False(again.SoundMissing("aurora"));
    }

    [Fact]
    public async Task AFileThatIsTooLargeOrCannotBePlayedIsRefusedAndNothingChanges()
    {
        using var folder = new TempFolder();
        var (net, model, kept) = Demo(folder);
        Assert.Null(await model.AddSound("aurora", folder.File("rain.mp3")));

        var large = Path.Combine(folder.Path, "large.wav");
        using (var stream = File.Create(large)) stream.SetLength(SoundFiles.MaxBytes + 1);
        Assert.Equal(L10n.ShowSoundTooLarge, await model.AddSound("aurora", large));
        Assert.Equal(L10n.ShowSoundUnplayable, await model.AddSound("aurora", folder.File("notes.txt")));
        Assert.Equal(L10n.ShowSoundUnplayable, await model.AddSound("aurora", Path.Combine(folder.Path, "not-there.mp3")));

        Assert.Equal("rain.mp3", model.SoundOf("aurora")?.FileName);
        Assert.Equal(["aurora.mp3"], Directory.GetFiles(kept).Select(Path.GetFileName));
        Assert.False(model.AddingSound);
        // Exactly 100 MB is still taken.
        var limit = Path.Combine(folder.Path, "limit.wav");
        using (var stream = File.Create(limit)) stream.SetLength(SoundFiles.MaxBytes);
        Assert.Null(await model.AddSound("ocean", limit));
        Assert.Empty(net.Player.Log);
    }

    [Fact]
    public async Task TheSoundStartsWithTheShowAndStopsWithItAndItsVolumeActsAtOnce()
    {
        using var folder = new TempFolder();
        var (net, model, _) = Demo(folder);
        await model.AddSound("aurora", folder.File("rain.m4a"));
        model.SetSoundVolume("aurora", 0.4);
        model.SaveSoundVolume("aurora");
        Assert.Empty(net.Player.Log);

        model.StartShow(Show(model, "aurora"));
        net.Scheduler.AdvanceBy(1_000);
        Assert.Equal(["start aurora.m4a 0.4"], net.Player.Log);
        Assert.Equal(model.CurrentPlace?.Key, model.HeardPlace);

        model.SetSoundVolume("aurora", 0.9);
        model.SetSoundVolume("aurora", 7.0);
        Assert.Equal(["start aurora.m4a 0.4", "volume 0.9", "volume 1"], net.Player.Log);
        Assert.Equal("0.4", net.Settings.Get("tuning.soundVolume.aurora"));

        model.StopShow();
        Assert.Equal("stop", net.Player.Log[^1]);
        Assert.Null(model.HeardPlace);
        // A show without a sound plays without one.
        model.StartShow(Show(model, "ocean"));
        net.Scheduler.AdvanceBy(1_000);
        Assert.Equal(4, net.Player.Log.Count);
    }

    [Fact]
    public async Task OneSoundAtATimeThatOfTheShowStartedLastAmongThoseThatHaveOne()
    {
        using var folder = new TempFolder();
        var (net, model, _) = Demo(folder);
        await model.AddSound("aurora", folder.File("rain.mp3"));
        await model.AddSound("campfire", folder.File("fire.wav"));
        var (room, kitchen, bedroom) = (model.Groups[0].Key, model.Groups[1].Key, model.Groups[2].Key);

        model.StartShow(Show(model, "aurora"), room);
        model.StartShow(Show(model, "campfire"), kitchen);
        // The show started last has no sound, so the one before it is still the one that is heard.
        model.StartShow(Show(model, "ocean"), bedroom);
        net.Scheduler.AdvanceBy(1_000);
        Assert.Equal(["start aurora.mp3 1", "start campfire.wav 1"], net.Player.Log);
        Assert.Equal(kitchen, model.HeardPlace);

        // When it stops, the sound of the one started before it comes back, from its beginning.
        model.StopIn(kitchen);
        Assert.Equal(["start aurora.mp3 1", "start campfire.wav 1", "start aurora.mp3 1"], net.Player.Log);
        Assert.Equal(room, model.HeardPlace);
        model.StopIn(bedroom);
        Assert.Equal(3, net.Player.Log.Count);
        model.StopAll();
        Assert.Equal("stop", net.Player.Log[^1]);
    }

    [Fact]
    public async Task LiveSoundNeverHasASound()
    {
        using var folder = new TempFolder();
        var (_, model, kept) = Demo(folder);

        Assert.False(model.CanHaveSound("sound"));
        Assert.NotNull(await model.AddSound("sound", folder.File("rain.mp3")));
        Assert.Null(model.SoundOf("sound"));
        Assert.False(Directory.Exists(kept) && Directory.GetFiles(kept).Length > 0);
    }

    [Fact]
    public async Task RemovingTheSoundDeletesTheCopyAndDeletingAShowDeletesItsSound()
    {
        using var folder = new TempFolder();
        var (net, model, kept) = Demo(folder);
        var mine = model.NewCustomShow();
        model.SaveCustomShow(mine);
        await model.AddSound("aurora", folder.File("rain.mp3"));
        await model.AddSound(mine.Id, folder.File("mine.wav"));
        Assert.Equal(2, Directory.GetFiles(kept).Length);

        model.StartShow(Show(model, "aurora"));
        net.Scheduler.AdvanceBy(500);
        model.RemoveSound("aurora");
        // The player lets go of the file before it is deleted, and the show plays on without it.
        Assert.Equal(["start aurora.mp3 1", "let go"], net.Player.Log);
        Assert.Equal("aurora", model.ActiveShowId);
        Assert.Null(model.SoundOf("aurora"));
        Assert.Null(net.Settings.Get("tuning.soundName.aurora"));
        Assert.Null(net.Settings.Get("tuning.soundVolume.aurora"));

        model.DeleteCustomShow(mine.Id);
        Assert.Empty(Directory.GetFiles(kept));
        Assert.Null(net.Settings.Get("tuning.soundName." + mine.Id));
    }

    [Fact]
    public async Task AnotherFileReplacesTheSoundAndKeepsItsVolume()
    {
        using var folder = new TempFolder();
        var (net, model, kept) = Demo(folder);
        await model.AddSound("aurora", folder.File("rain.mp3"));
        model.SetSoundVolume("aurora", 0.5);
        model.StartShow(Show(model, "aurora"));
        net.Scheduler.AdvanceBy(500);

        Assert.Null(await model.AddSound("aurora", folder.File("wind.wav")));
        Assert.Equal(new ShowSound("wind.wav", 0.5), model.SoundOf("aurora"));
        Assert.Equal(["aurora.wav"], Directory.GetFiles(kept).Select(Path.GetFileName));
        Assert.Equal(["start aurora.mp3 0.5", "let go", "start aurora.wav 0.5"], net.Player.Log);
    }

    [Fact]
    public async Task AShowWhoseCopyIsGoneOrDamagedPlaysSilentlyAndSaysTheSoundIsMissing()
    {
        using var folder = new TempFolder();
        var (net, model, kept) = Demo(folder);
        await model.AddSound("aurora", folder.File("rain.mp3"));
        await model.AddSound("ocean", folder.File("waves.mp3"));
        File.Delete(Path.Combine(kept, "aurora.mp3"));

        model.StartShow(Show(model, "aurora"));
        net.Scheduler.AdvanceBy(1_000);
        Assert.Equal("aurora", model.ActiveShowId);
        Assert.True(model.SoundMissing("aurora"));
        Assert.Empty(net.Player.Log);
        // It still has its sound as far as the show knows, so the person can choose the file again or remove it.
        Assert.NotNull(model.SoundOf("aurora"));

        model.StartShow(Show(model, "ocean"), model.Groups[1].Key);
        net.Scheduler.AdvanceBy(1_000);
        Assert.False(model.SoundMissing("ocean"));
        net.Player.Fail();
        Assert.True(model.SoundMissing("ocean"));
        Assert.Null(model.HeardPlace);
        Assert.Equal(2, model.Playing.Count);

        // Choosing the file again mends it.
        Assert.Null(await model.AddSound("ocean", folder.File("waves2.mp3")));
        Assert.False(model.SoundMissing("ocean"));
        Assert.Equal("start ocean.mp3 1", net.Player.Log[^1]);
    }

    [Fact]
    public async Task WithABridgeTheSoundFollowsTheShowsOfItsPlaces()
    {
        using var folder = new TempFolder();
        var home = Net.First();
        var net = new Net { SoundFolder = Path.Combine(folder.Path, "kept") }.Paired(home);
        var model = net.Start();
        await model.AddSound("aurora", folder.File("rain.mp3"));

        model.StartShow(Show(model, "aurora"), Net.Key(home, "r1"));
        net.Scheduler.AdvanceBy(1_000);
        Assert.Equal(["start aurora.mp3 1"], net.Player.Log);
        // The same show in a second place is a later start: its sound is the one heard, from its beginning.
        model.StartShow(Show(model, "aurora"), Net.Key(home, "r2"));
        net.Scheduler.AdvanceBy(1_000);
        Assert.Equal(["start aurora.mp3 1", "start aurora.mp3 1"], net.Player.Log);
        Assert.Equal(Net.Key(home, "r2"), model.HeardPlace);
    }

    [Fact]
    public void ACopyIsNamedAfterItsShowWhateverTheIdHoldsAndLeftoversAreClearedAway()
    {
        Assert.Equal("aurora", SoundFiles.FileName("aurora"));
        Assert.Equal("custom-1a_2", SoundFiles.FileName("custom-1a_2"));
        Assert.Equal("%41%2E%2F%C3%A9", SoundFiles.FileName("A./é"));
        Assert.Equal(120, SoundFiles.FileName(new string('x', 500)).Length);

        using var folder = new TempFolder();
        folder.File("aurora.incoming.mp3");
        folder.File("aurora.mp3");
        folder.File("aurora-2.mp3");
        var files = new SoundFiles(folder.Path, inBackground: false);
        files.ClearLeftovers();
        Assert.Equal(["aurora-2.mp3", "aurora.mp3"], Directory.GetFiles(folder.Path).Select(Path.GetFileName).Order());
        // The copy of one show is never taken for that of a show whose id begins the same way.
        Assert.Equal("aurora.mp3", Path.GetFileName(files.PathOf("aurora")));
        files.Delete("aurora");
        Assert.Equal(["aurora-2.mp3"], Directory.GetFiles(folder.Path).Select(Path.GetFileName));
    }
}
