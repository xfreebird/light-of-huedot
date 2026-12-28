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
        Assert.Empty(storage.LoadBridges());
        Assert.Null(storage.FormerBridgeId);
        Assert.Null(storage.CurrentPlace);
        Assert.False(storage.Demo);
        Assert.True(storage.RestoreOnStop);
        Assert.True(storage.KeepAwake);
        Assert.Equal(Appearance.System, storage.Appearance);
        Assert.Null(storage.LoadTuning("aurora"));
        Assert.Empty(storage.LoadCustomShows());
    }

    [Fact]
    public void TheBridgesAreKeptUnderTheNamesTheAndroidAppUses()
    {
        var settings = new MemorySettings();
        var storage = new Storage(settings);
        var first = new PairedBridge("001788fffe1a2b3c", "192.0.2.20", "Upstairs", "ab12");
        var second = new PairedBridge("001788fffe4d5e6f", "192.0.2.21", "Garden", "cd34");
        storage.SaveBridges([first, second]);
        storage.CurrentPlace = PlaceKey.Of(second.Id, "r1");

        Assert.Equal("001788fffe1a2b3c,001788fffe4d5e6f", settings.Get("bridges"));
        Assert.Equal("192.0.2.20", settings.Get("bridges.001788fffe1a2b3c.host"));
        Assert.Equal("Upstairs", settings.Get("bridges.001788fffe1a2b3c.name"));
        Assert.Equal("ab12", settings.Get("bridges.001788fffe1a2b3c.fingerprint"));
        Assert.Equal("001788fffe4d5e6f/r1", settings.Get("target.place"));
        // In the order they were paired.
        Assert.Equal([first, second], new Storage(settings).LoadBridges());

        storage.SaveBridges([second]);
        Assert.Equal([second], storage.LoadBridges());
        Assert.Null(settings.Get("bridges.001788fffe1a2b3c.host"));
        Assert.Null(settings.Get("bridges.001788fffe1a2b3c.fingerprint"));

        storage.SaveBridges([]);
        Assert.Empty(storage.LoadBridges());
        Assert.Null(settings.Get("bridges.001788fffe4d5e6f.fingerprint"));
    }

    [Fact]
    public void TheOneBridgeOfAnEarlierVersionBecomesTheFirstOfTheListWithItsPlace()
    {
        var settings = new MemorySettings();
        settings.Set([
            new("bridge.id", "001788fffe1a2b3c"), new("bridge.host", "192.0.2.20"), new("bridge.name", "Upstairs"),
            new("bridge.fingerprint", "ab12"), new("target.group", "r1"),
        ]);
        var storage = new Storage(settings);

        Assert.Equal([new PairedBridge("001788fffe1a2b3c", "192.0.2.20", "Upstairs", "ab12")], storage.LoadBridges());
        Assert.Equal("001788fffe1a2b3c", storage.FormerBridgeId);
        // The place that was chosen stays the current place: it is that place on this bridge.
        Assert.Equal("001788fffe1a2b3c/r1", storage.CurrentPlace);
        Assert.Null(settings.Get("bridge.id"));
        Assert.Null(settings.Get("bridge.fingerprint"));
        Assert.Null(settings.Get("target.group"));
    }

    [Fact]
    public void TheChosenPlaceOfAnEarlierVersionIsReadBeforeTheBridgesAre()
    {
        var settings = new MemorySettings();
        settings.Set([
            new("bridge.id", "001788fffe1a2b3c"), new("bridge.host", "192.0.2.20"),
            new("bridge.fingerprint", "ab12"), new("target.group", "r1"),
        ]);
        Assert.Equal("001788fffe1a2b3c/r1", new Storage(settings).CurrentPlace);
    }

    [Fact]
    public void ABridgeWithoutItsCertificateIsNotABridge()
    {
        var settings = new MemorySettings();
        settings.Set([new("bridge.id", "001788fffe1a2b3c"), new("bridge.host", "192.0.2.20")]);
        Assert.Empty(new Storage(settings).LoadBridges());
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
