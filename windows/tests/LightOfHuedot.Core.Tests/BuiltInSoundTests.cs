using System.Security.Cryptography;
using System.Text.Json;

namespace LightOfHuedot.Core.Tests;

/// <summary>The sounds that come with the app, and silence (spec/show-sound.md, section 5).</summary>
public class BuiltInSoundTests
{
    private static readonly string InRepository = Path.Combine(Repo.Root, "sounds", "builtin");

    private static ShowConfig Show(AppModel model, string id) => model.ShowFor(id)!;

    private static (Net Net, AppModel Model, string Kept) Demo(TempFolder folder)
    {
        var kept = Path.Combine(folder.Path, "kept");
        var net = new Net { SoundFolder = kept, BuiltInFolder = InRepository };
        return (net, net.Start(demo: true), kept);
    }

    [Fact]
    public void TheAppsListOfBuiltInSoundsIsTheRepositorysList()
    {
        using var list = JsonDocument.Parse(Repo.Read("sounds", "builtin", "sounds.json"));
        var listed = list.RootElement.GetProperty("sounds").EnumerateArray().ToList();

        Assert.Equal(BuiltInSounds.ShowIds.Order(StringComparer.Ordinal), listed.Select(sound => sound.GetProperty("id").GetString()!).Order(StringComparer.Ordinal));
        foreach (var sound in listed)
        {
            var id = sound.GetProperty("id").GetString()!;
            Assert.Equal(sound.GetProperty("file").GetString(), BuiltInSounds.FileOf(id));
            // The file the app is built with is the one the list describes.
            var bytes = File.ReadAllBytes(Path.Combine(InRepository, BuiltInSounds.FileOf(id)!));
            Assert.Equal(sound.GetProperty("size").GetInt64(), bytes.LongLength);
            Assert.Equal(sound.GetProperty("sha256").GetString(), Convert.ToHexStringLower(SHA256.HashData(bytes)));
        }
        Assert.Equal(BuiltInSounds.ShowIds, BuiltInSounds.In(InRepository).Keys.OrderBy(id => BuiltInSounds.ShowIds.ToList().IndexOf(id)));
        Assert.Empty(BuiltInSounds.In(null));
    }

    [Fact]
    public void EveryBuiltInShowButLiveSoundComesWithASound()
    {
        Assert.Contains(ShowCatalog.All, show => show.Listens);
        foreach (var show in ShowCatalog.All)
        {
            Assert.Equal(!show.Listens, BuiltInSounds.FileOf(show.Id) is not null);
        }
        Assert.Equal(ShowCatalog.All.Where(show => !show.Listens).Select(show => show.Id), BuiltInSounds.ShowIds);

        using var folder = new TempFolder();
        var (_, model, _) = Demo(folder);
        foreach (var show in ShowCatalog.All)
        {
            Assert.Equal(!show.Listens, model.ComesWithSound(show.Id));
            Assert.Equal(show.Listens ? null : new ShowSound("", 1.0, CameWithApp: true), model.SoundOf(show.Id));
            Assert.Equal(!show.Listens, model.SoundHeard(show.Id));
            Assert.False(model.SoundMissing(show.Id));
        }
    }

    [Fact]
    public void ABuiltInShowPlaysTheSoundThatCameWithTheAppAndAShowOfOnesOwnHasNone()
    {
        using var folder = new TempFolder();
        var (net, model, kept) = Demo(folder);
        model.OpenEditor(null);
        model.SaveDraft();
        var own = model.CustomShows[^1];
        Assert.Null(model.SoundOf(own.Id));
        Assert.False(model.ComesWithSound(own.Id));
        Assert.False(model.SoundHeard(own.Id));

        model.StartShow(Show(model, "aurora"), model.Groups[0].Key);
        model.StartShow(Show(model, own.Id), model.Groups[1].Key);
        net.Scheduler.AdvanceBy(1_000);

        // At volume 1, from the app's own folder: nothing is copied.
        Assert.Equal(["start aurora.mp3 1"], net.Player.Log);
        Assert.Equal(model.Groups[0].Key, model.HeardPlace);
        Assert.False(Directory.Exists(kept) && Directory.EnumerateFiles(kept).Any());
    }

    [Fact]
    public void AShowsSoundIsSwitchedOffAndOnAgainAndStaysItsSound()
    {
        using var folder = new TempFolder();
        var (net, model, _) = Demo(folder);
        Assert.True(model.SoundOn("aurora"));
        model.StartShow(Show(model, "aurora"));
        net.Scheduler.AdvanceBy(1_000);

        model.SetSoundOn("aurora", false);

        Assert.Equal(["start aurora.mp3 1", "stop"], net.Player.Log);
        Assert.Null(model.HeardPlace);
        Assert.False(model.SoundOn("aurora"));
        Assert.False(model.SoundHeard("aurora"));
        Assert.True(model.SoundOf("aurora")!.CameWithApp);
        // The show plays on, and another show is not touched.
        Assert.Single(model.Playing);
        Assert.True(model.SoundOn("ocean"));
        var again = net.Start(demo: true);
        Assert.False(again.SoundOn("aurora"));
        again.StartShow(Show(again, "aurora"));
        net.Scheduler.AdvanceBy(1_000);
        Assert.Equal(2, net.Player.Log.Count);

        again.SetSoundOn("aurora", true);

        Assert.Equal("start aurora.mp3 1", net.Player.Log[^1]);
        Assert.True(net.Start(demo: true).SoundOn("aurora"));
        Assert.Null(net.Settings.Get("tuning.soundOff.aurora"));
    }

    [Fact]
    public async Task AFileOfOnesOwnTakesThePlaceOfTheSoundThatCameWithTheAppAndGoingBackDeletesTheCopy()
    {
        using var folder = new TempFolder();
        var (net, model, kept) = Demo(folder);
        model.StartShow(Show(model, "aurora"));
        net.Scheduler.AdvanceBy(1_000);

        Assert.Null(await model.AddSound("aurora", folder.File("My rain.wav")));

        Assert.Equal(new ShowSound("My rain.wav", 1.0), model.SoundOf("aurora"));
        Assert.True(model.ComesWithSound("aurora"));
        Assert.Equal(["aurora.wav"], Directory.GetFiles(kept).Select(Path.GetFileName));
        Assert.Equal(["start aurora.mp3 1", "let go", "start aurora.wav 1"], net.Player.Log);
        model.SetSoundVolume("aurora", 0.4);
        model.SaveSoundVolume("aurora");
        Assert.Equal("My rain.wav", net.Start(demo: true).SoundOf("aurora")?.FileName);

        model.BackToBuiltInSound("aurora");

        // The copy is deleted, and the sound is as it came: at volume 1.
        Assert.Equal(new ShowSound("", 1.0, CameWithApp: true), model.SoundOf("aurora"));
        Assert.Empty(Directory.GetFiles(kept));
        Assert.Null(net.Settings.Get("tuning.soundName.aurora"));
        Assert.Null(net.Settings.Get("tuning.soundVolume.aurora"));
        Assert.Equal(["let go", "start aurora.mp3 1"], net.Player.Log.TakeLast(2));
        Assert.True(net.Start(demo: true).SoundOf("aurora")!.CameWithApp);
        // Taking the file away is the same for a built-in show: the sound that came with the app is never taken away.
        Assert.Null(await model.AddSound("ocean", folder.File("waves.mp3")));
        model.RemoveSound("ocean");
        Assert.True(model.SoundOf("ocean")!.CameWithApp);
        // Going back where there is nothing to go back from changes nothing.
        var before = net.Player.Log.Count;
        model.BackToBuiltInSound("aurora");
        Assert.Equal(before, net.Player.Log.Count);
    }

    [Fact]
    public void TheVolumeOfASoundThatCameWithTheAppIsKeptWithoutAFileOfOnesOwn()
    {
        using var folder = new TempFolder();
        var (net, model, kept) = Demo(folder);
        model.StartShow(Show(model, "lava"));
        net.Scheduler.AdvanceBy(1_000);

        model.SetSoundVolume("lava", 0.25);
        model.SaveSoundVolume("lava");

        Assert.Equal(["start lava.mp3 1", "volume 0.25"], net.Player.Log);
        Assert.Null(net.Settings.Get("tuning.soundName.lava"));
        Assert.Equal(new ShowSound("", 0.25, CameWithApp: true), net.Start(demo: true).SoundOf("lava"));
        Assert.False(Directory.Exists(kept) && Directory.EnumerateFiles(kept).Any());
    }

    [Fact]
    public async Task WithSoundsSwitchedOffNoShowMakesASoundAndEveryShowKeepsItsOwn()
    {
        using var folder = new TempFolder();
        var (net, model, kept) = Demo(folder);
        Assert.True(model.PlaySounds);
        await model.AddSound("campfire", folder.File("fire.wav"));
        model.SetSoundOn("ocean", false);
        model.StartShow(Show(model, "aurora"), model.Groups[0].Key);
        model.StartShow(Show(model, "campfire"), model.Groups[1].Key);
        net.Scheduler.AdvanceBy(1_000);
        Assert.Equal(["start aurora.mp3 1", "start campfire.wav 1"], net.Player.Log);

        model.UpdatePlaySounds(false);

        Assert.Equal("stop", net.Player.Log[^1]);
        Assert.Null(model.HeardPlace);
        Assert.Equal(2, model.Playing.Count);
        Assert.All(ShowCatalog.All, show => Assert.False(model.SoundHeard(show.Id)));
        // Whichever a show has, it is left as it is.
        Assert.Equal("fire.wav", model.SoundOf("campfire")?.FileName);
        Assert.True(model.SoundOf("aurora")!.CameWithApp);
        Assert.True(model.SoundOn("aurora"));
        Assert.False(model.SoundOn("ocean"));
        Assert.Equal(["campfire.wav"], Directory.GetFiles(kept).Select(Path.GetFileName));
        // A show started now is silent too, and the switch is remembered on this device.
        model.StartShow(Show(model, "lava"), model.Groups[2].Key);
        net.Scheduler.AdvanceBy(1_000);
        Assert.Equal(3, net.Player.Log.Count);
        Assert.False(net.Start(demo: true).PlaySounds);

        model.UpdatePlaySounds(true);

        // The show started last among those that have a sound is heard again.
        Assert.Equal("start lava.mp3 1", net.Player.Log[^1]);
        Assert.True(net.Start(demo: true).PlaySounds);
    }

    [Fact]
    public async Task OnlyASoundThatIsReallyHeardCounts()
    {
        using var folder = new TempFolder();
        var (net, model, _) = Demo(folder);
        Assert.True(model.SoundHeard("aurora"));

        model.SetSoundVolume("aurora", 0.0);
        Assert.False(model.SoundHeard("aurora"));
        model.SetSoundVolume("aurora", 0.01);
        Assert.True(model.SoundHeard("aurora"));

        model.SetSoundOn("aurora", false);
        Assert.False(model.SoundHeard("aurora"));
        model.SetSoundOn("aurora", true);

        model.UpdatePlaySounds(false);
        Assert.False(model.SoundHeard("aurora"));
        model.UpdatePlaySounds(true);
        Assert.True(model.SoundHeard("aurora"));

        // A file of one's own that is gone is not heard either, and Live Sound never is.
        await model.AddSound("zen", folder.File("bowl.mp3"));
        Assert.True(model.SoundHeard("zen"));
        net.Player.Plays = _ => false;
        model.StartShow(Show(model, "zen"));
        net.Scheduler.AdvanceBy(1_000);
        net.Player.Fail();
        Assert.True(model.SoundMissing("zen"));
        Assert.False(model.SoundHeard("zen"));
        Assert.False(model.SoundHeard(ShowCatalog.All.First(show => show.Listens).Id));
    }

    [Fact]
    public void WithoutTheFolderOfSoundsABuiltInShowIsLikeAnyOtherShow()
    {
        using var folder = new TempFolder();
        var net = new Net { SoundFolder = Path.Combine(folder.Path, "kept") };
        var model = net.Start(demo: true);

        Assert.Null(model.SoundOf("aurora"));
        Assert.False(model.ComesWithSound("aurora"));
        model.SetSoundOn("aurora", false);
        Assert.True(model.SoundOn("aurora"));
        model.StartShow(Show(model, "aurora"));
        net.Scheduler.AdvanceBy(1_000);
        Assert.Empty(net.Player.Log);
    }
}
