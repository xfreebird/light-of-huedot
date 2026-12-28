namespace LightOfHuedot.Core.Tests;

public class StorageTests
{
    private static string TempFile()
    {
        var folder = Path.Combine(Path.GetTempPath(), "loh-tests-" + Guid.NewGuid().ToString("N"));
        return Path.Combine(folder, "nested", "settings.json");
    }

    [Fact]
    public void NothingStoredMeansTheDefaults()
    {
        var storage = new Storage(new MemorySettings());
        Assert.Null(storage.LoadBridge());
        Assert.Null(storage.SelectedGroupId);
        Assert.False(storage.Demo);
        Assert.True(storage.RestoreOnStop);
        Assert.True(storage.KeepAwake);
        Assert.Equal(Appearance.System, storage.Appearance);
        Assert.Null(storage.LoadTuning("aurora"));
        Assert.Empty(storage.LoadCustomShows());
    }

    [Fact]
    public void TheBridgeIsKeptUnderTheNamesTheAndroidAppUses()
    {
        var settings = new MemorySettings();
        var storage = new Storage(settings);
        storage.SaveBridge(new PairedBridge("001788fffe1a2b3c", "192.0.2.20", "Upstairs", "ab12"));
        storage.SelectedGroupId = "r1";

        Assert.Equal("001788fffe1a2b3c", settings.Get("bridge.id"));
        Assert.Equal("192.0.2.20", settings.Get("bridge.host"));
        Assert.Equal("Upstairs", settings.Get("bridge.name"));
        Assert.Equal("ab12", settings.Get("bridge.fingerprint"));
        Assert.Equal("r1", settings.Get("target.group"));
        Assert.Equal(new PairedBridge("001788fffe1a2b3c", "192.0.2.20", "Upstairs", "ab12"), storage.LoadBridge());

        storage.ClearBridge();
        Assert.Null(storage.LoadBridge());
        Assert.Null(settings.Get("bridge.fingerprint"));
        Assert.Null(storage.SelectedGroupId);
    }

    [Fact]
    public void ABridgeWithoutItsCertificateIsNotABridge()
    {
        var settings = new MemorySettings();
        settings.Set([new("bridge.id", "001788fffe1a2b3c"), new("bridge.host", "192.0.2.20")]);
        Assert.Null(new Storage(settings).LoadBridge());
    }

    [Fact]
    public void SwitchesAndTheAppearanceAreRemembered()
    {
        var settings = new MemorySettings();
        var storage = new Storage(settings);
        storage.Demo = true;
        storage.RestoreOnStop = false;
        storage.KeepAwake = false;
        storage.Appearance = Appearance.Dark;

        Assert.Equal("true", settings.Get("demo"));
        Assert.Equal("false", settings.Get("settings.restoreOnStop"));
        Assert.Equal("false", settings.Get("settings.keepAwake"));
        Assert.Equal("dark", settings.Get("settings.appearance"));

        var again = new Storage(settings);
        Assert.True(again.Demo);
        Assert.False(again.RestoreOnStop);
        Assert.False(again.KeepAwake);
        Assert.Equal(Appearance.Dark, again.Appearance);
    }

    [Fact]
    public void ATuningIsKeptPerShowAndBroughtIntoRangeWhenRead()
    {
        var settings = new MemorySettings();
        var storage = new Storage(settings);
        storage.SaveTuning("aurora", new ShowTuning(1.5, 0.4));
        Assert.Equal("1.5", settings.Get("tuning.speed.aurora"));
        Assert.Equal("0.4", settings.Get("tuning.brightness.aurora"));
        Assert.Equal(new ShowTuning(1.5, 0.4), storage.LoadTuning("aurora"));

        settings.Set([new("tuning.speed.zen", "99"), new("tuning.brightness.zen", "nonsense")]);
        Assert.Equal(new ShowTuning(ShowTuning.MaxSpeed, ShowTuning.DefaultBrightness), storage.LoadTuning("zen"));

        storage.RemoveTuning("aurora");
        Assert.Null(storage.LoadTuning("aurora"));
    }

    [Fact]
    public void TheUsersShowsComeBackAsTheyWereSaved()
    {
        var settings = new MemorySettings();
        var storage = new Storage(settings);
        var show = new CustomShow("custom-1", "Evening", CustomShow.StarterSteps());
        storage.SaveCustomShows([show]);

        Assert.Equal([show], new Storage(settings).LoadCustomShows());
        settings.Set([new("customShows", "not json")]);
        Assert.Empty(storage.LoadCustomShows());
    }

    [Fact]
    public void TheSettingsFileIsWrittenWholeAndReadAgain()
    {
        var path = TempFile();
        try
        {
            var first = new JsonFileSettings(path);
            Assert.Null(first.Get("demo"));
            first.Set([new("demo", "true"), new("bridge.name", "Up “stairs” é")]);
            first.Set([new("settings.appearance", "light")]);

            Assert.True(File.Exists(path));
            var second = new JsonFileSettings(path);
            Assert.Equal("true", second.Get("demo"));
            Assert.Equal("Up “stairs” é", second.Get("bridge.name"));
            Assert.Equal("light", second.Get("settings.appearance"));

            // A null takes the value away.
            second.Set([new("demo", null)]);
            Assert.Null(new JsonFileSettings(path).Get("demo"));
            Assert.Equal("light", new JsonFileSettings(path).Get("settings.appearance"));
            // Nothing is left lying beside the file.
            Assert.Equal([Path.GetFileName(path)], Directory.GetFiles(Path.GetDirectoryName(path)!).Select(Path.GetFileName));
        }
        finally
        {
            Directory.Delete(Path.GetDirectoryName(Path.GetDirectoryName(path)!)!, recursive: true);
        }
    }

    [Fact]
    public void ADamagedSettingsFileStartsAfresh()
    {
        var path = TempFile();
        try
        {
            Directory.CreateDirectory(Path.GetDirectoryName(path)!);
            File.WriteAllText(path, "{ this is not json");
            var settings = new JsonFileSettings(path);
            Assert.Null(settings.Get("demo"));
            settings.Set([new("demo", "true")]);
            Assert.Equal("true", new JsonFileSettings(path).Get("demo"));
        }
        finally
        {
            Directory.Delete(Path.GetDirectoryName(Path.GetDirectoryName(path)!)!, recursive: true);
        }
    }

    [Fact]
    public void TheBridgeKeyNeverGoesIntoTheSettings()
    {
        var settings = new MemorySettings();
        var secrets = new MemorySecrets();
        Assert.True(secrets.Put("bridge.appKey", "secret-key"));
        Assert.Equal("secret-key", secrets.Get("bridge.appKey"));
        Assert.Null(settings.Get("bridge.appKey"));
        secrets.Remove("bridge.appKey");
        Assert.Null(secrets.Get("bridge.appKey"));
    }
}
