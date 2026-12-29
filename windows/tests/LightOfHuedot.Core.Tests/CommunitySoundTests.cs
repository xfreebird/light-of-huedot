using System.Security.Cryptography;
using System.Text.Json;

namespace LightOfHuedot.Core.Tests;

/// <summary>
/// The sound of a community show (spec/community-sound.md, sections 3 and 4). The links are read against
/// spec/community-sound-vectors.json; the website is a stand-in, and no test asks the real one.
/// </summary>
public class CommunitySoundTests
{
    private static readonly JsonDocument Vectors = JsonDocument.Parse(Repo.Read("spec", "community-sound-vectors.json"));

    private static CommunitySound? Expected(JsonElement sound) => sound.ValueKind == JsonValueKind.Null
        ? null
        : new CommunitySound(sound.GetProperty("file").GetString()!, sound.GetProperty("size").GetInt32(), sound.GetProperty("sum").GetString()!);

    [Fact]
    public void WhatTheAppHoldsFixedIsWhatTheVectorsSay()
    {
        var root = Vectors.RootElement;
        Assert.Equal(CommunitySound.SoundsAt, root.GetProperty("soundsAt").GetString());
        Assert.Equal(ShowLinkCodec.WebPrefix, root.GetProperty("webPrefix").GetString());
        Assert.Equal(ShowLinkCodec.AppPrefix, root.GetProperty("appPrefix").GetString());
        Assert.Equal(CommunitySound.MaxNameCharacters, root.GetProperty("limits").GetProperty("nameCharacters").GetInt32());
        Assert.Equal(CommunitySound.MaxBytes, root.GetProperty("limits").GetProperty("bytes").GetInt32());
        Assert.Equal(7, root.GetProperty("reading").GetArrayLength());
    }

    [Fact]
    public void EveryLinkIsReadAsTheVectorsSay()
    {
        var root = Vectors.RootElement;
        var token = root.GetProperty("token").GetString()!;
        var name = root.GetProperty("show").GetProperty("name").GetString();
        var steps = root.GetProperty("show").GetProperty("steps").GetArrayLength();
        var cases = root.GetProperty("read").EnumerateArray().ToList();
        Assert.True(cases.Count >= 195);
        var forms = new HashSet<string>();
        foreach (var each in cases)
        {
            var text = each.GetProperty("text").GetString()!;
            var what = each.GetProperty("what").GetString() + ": " + text;
            forms.Add(each.GetProperty("form").GetString()!);
            // A sound never changes which token is found or what show it holds.
            Assert.True(token == ShowLinkCodec.TokenOf(text), what);
            var show = ShowLinkCodec.Decode(text);
            Assert.True(name == show.Name && steps == show.Steps.Count, what);
            Assert.True(Expected(each.GetProperty("sound")) == ShowLinkCodec.SoundOf(text), what);
        }
        // An app link, a web link and pasted text are all among them.
        Assert.Equal(["app", "text", "web"], forms.Order(StringComparer.Ordinal));
    }

    [Fact]
    public void WhatIsNoLinkAtAllHasNoShowAndNoSound()
    {
        var refused = Vectors.RootElement.GetProperty("refuse").EnumerateArray().ToList();
        Assert.NotEmpty(refused);
        foreach (var each in refused)
        {
            var text = each.GetProperty("text").GetString()!;
            Assert.Throws<ShowLinkRefused>(() => ShowLinkCodec.Decode(text));
            Assert.Null(ShowLinkCodec.SoundOf(text));
        }
        Assert.Null(ShowLinkCodec.SoundOf(null));
        Assert.Null(ShowLinkCodec.SoundOf(""));
    }

    [Fact]
    public void TheLinksTheWebsiteWritesAreReadAndTheAppNeverWritesASoundIntoALink()
    {
        foreach (var each in Vectors.RootElement.GetProperty("make").EnumerateArray())
        {
            var expected = Expected(each.GetProperty("sound"));
            Assert.Equal(expected, ShowLinkCodec.SoundOf(each.GetProperty("web").GetString()));
            Assert.Equal(expected, ShowLinkCodec.SoundOf(each.GetProperty("app").GetString()));
            if (expected is not null) Assert.Equal(CommunitySound.SoundsAt + expected.File, expected.Address);
        }
        var show = new CustomShow(CustomShow.NewId(), "Mine", [new TimelineStep(4_000, 1_000, [new StepColor(0.5, 1, 1)])]);
        foreach (var written in new[] { ShowLinkCodec.WebLink(show), ShowLinkCodec.AppLink(show), ShowLinkCodec.ShareText(show) })
        {
            Assert.DoesNotContain("sound=", written);
            Assert.Null(ShowLinkCodec.SoundOf(written));
        }
    }

    // region What the app does

    private static readonly byte[] Audio = Enumerable.Range(0, 3_000).Select(index => (byte)(index * 7)).ToArray();

    private static CommunitySound Named(byte[] bytes, string file = "forest-walk.mp3") =>
        new(file, bytes.Length, Convert.ToHexStringLower(SHA256.HashData(bytes)));

    private static string Link(CommunitySound? sound, string name = "Forest walk")
    {
        var show = new CustomShow(CustomShow.NewId(), name, [new TimelineStep(7_000, 5_000, [new StepColor(0.333, 0.75, 0.62)])]);
        return ShowLinkCodec.AppLink(show) + (sound is null ? "" : $"?sound={sound.File}&size={sound.Size}&sum={sound.Sum}");
    }

    private static (Net Net, AppModel Model, string Kept) Demo(TempFolder folder)
    {
        var kept = Path.Combine(folder.Path, "kept");
        var net = new Net { SoundFolder = kept };
        return (net, net.Start(demo: true), kept);
    }

    private static string[] Files(string kept) =>
        Directory.Exists(kept) ? Directory.GetFiles(kept).Select(path => Path.GetFileName(path)).ToArray() : [];

    [Fact]
    public void NothingIsFetchedBeforeThePersonChooses()
    {
        using var folder = new TempFolder();
        var (net, model, kept) = Demo(folder);
        var sound = Named(Audio);

        Assert.Equal(ImportOutcome.Offered, model.OfferImport(Link(sound)));

        Assert.Equal(sound, model.PendingImportSound);
        Assert.Empty(net.Fetcher.Asked);
        model.DeclineImport();
        Assert.Null(model.PendingImportSound);
        Assert.Empty(model.CustomShows);
        Assert.Empty(net.Fetcher.Asked);

        // Without the sound: the show is added and the website is never asked.
        model.OfferImport(Link(sound));
        model.AcceptImport(withSound: false);
        var show = Assert.Single(model.CustomShows);
        Assert.Null(model.SoundOf(show.Id));
        Assert.False(model.FetchingSound(show.Id));
        Assert.False(model.SoundFetchFailed(show.Id));
        Assert.Empty(net.Fetcher.Asked);
        Assert.Null(net.Settings.Get("sound.offers"));
        Assert.Empty(Files(kept));
        // A link without a sound offers none, and asking for it fetches nothing.
        model.OfferImport(Link(null, "Another"));
        Assert.Null(model.PendingImportSound);
        model.AcceptImport(withSound: true);
        Assert.Equal(2, model.CustomShows.Count);
        Assert.Empty(net.Fetcher.Asked);
    }

    [Fact]
    public void WithItsSoundTheShowIsAddedFirstAndTheSoundJoinsWhenItArrives()
    {
        using var folder = new TempFolder();
        var (net, model, kept) = Demo(folder);
        var sound = Named(Audio);
        var arriving = new TaskCompletionSource<byte[]>();
        net.Fetcher.Answer = _ => arriving.Task;
        model.OfferImport(Link(sound));

        model.AcceptImport(withSound: true);

        var show = Assert.Single(model.CustomShows);
        // Only the fixed address with the file's name is asked, with the size the link gave as the limit.
        Assert.Equal([$"https://xfreebird.github.io/light-of-huedot/community/sounds/forest-walk.mp3 {Audio.Length}"], net.Fetcher.Asked);
        Assert.True(model.FetchingSound(show.Id));
        Assert.False(model.SoundFetchFailed(show.Id));
        Assert.Null(model.SoundOf(show.Id));
        // The show can be played while its sound is on the way.
        model.StartShow(model.ShowFor(show.Id)!);
        net.Scheduler.AdvanceBy(1_000);
        Assert.Single(model.Playing);
        Assert.Empty(net.Player.Log);

        arriving.SetResult(Audio);

        // It is the show's sound as if the person had picked it: under the show's id, named as on the website, at volume 1.
        Assert.Equal(new ShowSound("forest-walk.mp3", 1.0), model.SoundOf(show.Id));
        Assert.False(model.FetchingSound(show.Id));
        Assert.False(model.SoundFetchFailed(show.Id));
        var file = Assert.Single(Files(kept));
        Assert.Equal(SoundFiles.FileName(show.Id) + ".mp3", file);
        Assert.Equal(Audio, File.ReadAllBytes(Path.Combine(kept, file)));
        Assert.Equal([$"start {file} 1"], net.Player.Log);
        Assert.Null(net.Settings.Get("sound.offers"));
        var again = net.Start(demo: true);
        Assert.Equal("forest-walk.mp3", again.SoundOf(show.Id)?.FileName);
        Assert.False(again.SoundFetchFailed(show.Id));
        Assert.Single(net.Fetcher.Asked);
    }

    public static TheoryData<string> Failures => ["not found", "unreachable", "sent elsewhere", "longer", "shorter", "another file", "cannot be played"];

    [Theory]
    [MemberData(nameof(Failures))]
    public async Task WhenTheFetchOrACheckFailsTheShowStaysAndItsScreenOffersToTryAgainOrToLeaveIt(string failure)
    {
        using var folder = new TempFolder();
        var (net, model, kept) = Demo(folder);
        var sound = Named(Audio, "forest-walk.m4a");
        net.Fetcher.Answer = failure switch
        {
            "not found" => _ => throw new SoundFetchRefused(SoundFetchRefused.Reason.NotFound),
            "unreachable" => _ => throw new SoundFetchRefused(SoundFetchRefused.Reason.Unreachable),
            "sent elsewhere" => _ => throw new SoundFetchRefused(SoundFetchRefused.Reason.NotAllowed),
            "longer" => _ => throw new SoundFetchRefused(SoundFetchRefused.Reason.TooLarge),
            "shorter" => _ => Task.FromResult(Audio[..^1]),
            "another file" => _ => Task.FromResult(Audio.Reverse().ToArray()),
            _ => _ => Task.FromResult(Audio),
        };
        if (failure == "cannot be played") net.Player.Plays = _ => false;
        model.OfferImport(Link(sound));

        model.AcceptImport(withSound: true);

        var show = Assert.Single(model.CustomShows);
        Assert.Null(model.SoundOf(show.Id));
        Assert.False(model.FetchingSound(show.Id));
        Assert.True(model.SoundFetchFailed(show.Id));
        Assert.Empty(Files(kept));
        Assert.Single(net.Fetcher.Asked);
        // The offer is kept on the device until one of the two is chosen.
        Assert.Contains("forest-walk.m4a", net.Settings.Get("sound.offers"));
        var later = net.Start(demo: true);
        Assert.True(later.SoundFetchFailed(show.Id));
        Assert.Single(net.Fetcher.Asked);

        // Try again, and this time the website has the file.
        net.Fetcher.Answer = _ => Task.FromResult(Audio);
        net.Player.Plays = _ => true;
        await later.FetchSoundAgain(show.Id);

        Assert.Equal(new ShowSound("forest-walk.m4a", 1.0), later.SoundOf(show.Id));
        Assert.False(later.SoundFetchFailed(show.Id));
        Assert.Equal([SoundFiles.FileName(show.Id) + ".m4a"], Files(kept));
        Assert.Equal(2, net.Fetcher.Asked.Count);
        Assert.Null(net.Settings.Get("sound.offers"));
    }

    [Fact]
    public async Task LeavingItEndsTheOfferAndTheShowStaysWithoutASound()
    {
        using var folder = new TempFolder();
        var (net, model, kept) = Demo(folder);
        model.OfferImport(Link(Named(Audio)));
        model.AcceptImport(withSound: true);
        var show = Assert.Single(model.CustomShows);
        Assert.True(model.SoundFetchFailed(show.Id));

        model.LeaveSound(show.Id);

        Assert.False(model.SoundFetchFailed(show.Id));
        Assert.Single(model.CustomShows);
        Assert.Null(model.SoundOf(show.Id));
        Assert.Null(net.Settings.Get("sound.offers"));
        Assert.False(net.Start(demo: true).SoundFetchFailed(show.Id));
        // There is nothing to try again any more.
        await model.FetchSoundAgain(show.Id);
        Assert.Single(net.Fetcher.Asked);
        Assert.Empty(Files(kept));
    }

    [Fact]
    public async Task AFileOfOnesOwnPickedMeanwhileIsNotReplacedByWhatArrives()
    {
        using var folder = new TempFolder();
        var (net, model, kept) = Demo(folder);
        var arriving = new TaskCompletionSource<byte[]>();
        net.Fetcher.Answer = _ => arriving.Task;
        model.OfferImport(Link(Named(Audio)));
        model.AcceptImport(withSound: true);
        var show = Assert.Single(model.CustomShows);

        Assert.Null(await model.AddSound(show.Id, folder.File("my own.wav")));
        arriving.SetResult(Audio);

        Assert.Equal("my own.wav", model.SoundOf(show.Id)?.FileName);
        Assert.Equal([SoundFiles.FileName(show.Id) + ".wav"], Files(kept));
        Assert.False(model.FetchingSound(show.Id));
        Assert.False(model.SoundFetchFailed(show.Id));
        Assert.Null(net.Settings.Get("sound.offers"));
    }

    [Fact]
    public void AShowDeletedWhileItsSoundIsOnTheWayKeepsNothing()
    {
        using var folder = new TempFolder();
        var (net, model, kept) = Demo(folder);
        var arriving = new TaskCompletionSource<byte[]>();
        net.Fetcher.Answer = _ => arriving.Task;
        model.OfferImport(Link(Named(Audio)));
        model.AcceptImport(withSound: true);
        var show = Assert.Single(model.CustomShows);

        model.DeleteCustomShow(show.Id);
        arriving.SetResult(Audio);

        Assert.Empty(model.CustomShows);
        Assert.Null(model.SoundOf(show.Id));
        Assert.Empty(Files(kept));
        Assert.Null(net.Settings.Get("sound.offers"));
    }

    [Fact]
    public void TheSizeOfTheSoundIsWrittenAsWindowsWritesSizes()
    {
        var before = System.Globalization.CultureInfo.CurrentCulture;
        System.Globalization.CultureInfo.CurrentCulture = System.Globalization.CultureInfo.InvariantCulture;
        try
        {
            Assert.Equal("1 KB", AppModel.SizeText(1));
            Assert.Equal("403 KB", AppModel.SizeText(412_345));
            Assert.Equal("1,023 KB", AppModel.SizeText(1023 * 1024));
            Assert.Equal("1.2 MB", AppModel.SizeText(1_250_000));
            Assert.Equal("5 MB", AppModel.SizeText(CommunitySound.MaxBytes));
        }
        finally
        {
            System.Globalization.CultureInfo.CurrentCulture = before;
        }
    }

    // endregion

    // region The fetch itself, as far as it goes without a network

    [Fact]
    public void OnlyTheSameHostOverHttpsIsEverAsked()
    {
        var first = new Uri(CommunitySound.SoundsAt + "forest-walk.mp3");
        Assert.True(WebSoundFetcher.Allowed(first, first));
        Assert.True(WebSoundFetcher.Allowed(new Uri("https://xfreebird.github.io/elsewhere/forest-walk.mp3"), first));
        Assert.False(WebSoundFetcher.Allowed(new Uri("http://xfreebird.github.io/light-of-huedot/community/sounds/forest-walk.mp3"), first));
        Assert.False(WebSoundFetcher.Allowed(new Uri("https://example.com/forest-walk.mp3"), first));
        Assert.False(WebSoundFetcher.Allowed(new Uri("https://xfreebird.github.io.example.com/forest-walk.mp3"), first));
        Assert.False(WebSoundFetcher.Allowed(new Uri("https://xfreebird.github.io:8443/forest-walk.mp3"), first));
        Assert.False(WebSoundFetcher.Allowed(new Uri("https://someone@xfreebird.github.io/forest-walk.mp3"), first));
    }

    [Fact]
    public async Task AnAddressThatIsNotHttpsIsRefusedBeforeAnythingIsAsked()
    {
        var fetcher = new WebSoundFetcher();
        foreach (var address in new[] { "http://xfreebird.github.io/light-of-huedot/community/sounds/a.mp3", "file:///tmp/a.mp3", "not an address", "" })
        {
            var refused = await Assert.ThrowsAsync<SoundFetchRefused>(() => fetcher.Fetch(address, 10));
            Assert.Equal(SoundFetchRefused.Reason.NotAllowed, refused.Why);
        }
    }

    [Fact]
    public async Task ReadingStopsAsSoonAsMoreThanTheSizeHasArrived()
    {
        Assert.Equal(Audio, await WebSoundFetcher.ReadUpTo(new MemoryStream(Audio), Audio.Length));
        var endless = new Endless();
        var refused = await Assert.ThrowsAsync<SoundFetchRefused>(() => WebSoundFetcher.ReadUpTo(endless, 100_000));
        Assert.Equal(SoundFetchRefused.Reason.TooLarge, refused.Why);
        // It gave up at the first block that went over, and did not read on.
        Assert.InRange(endless.Given, 100_001, 100_000 + 64 * 1024);
    }

    /// <summary>A body that never ends.</summary>
    private sealed class Endless : Stream
    {
        public long Given { get; private set; }
        public override bool CanRead => true;
        public override bool CanSeek => false;
        public override bool CanWrite => false;
        public override long Length => throw new NotSupportedException();
        public override long Position { get => Given; set => throw new NotSupportedException(); }
        public override void Flush() { }

        int Stream_Read(int count)
        {
            Given += count;
            return count;
        }

        public override int Read(byte[] buffer, int offset, int count) => Stream_Read(count);
        public override ValueTask<int> ReadAsync(Memory<byte> buffer, CancellationToken cancellationToken = default) => new(Stream_Read(buffer.Length));
        public override long Seek(long offset, SeekOrigin origin) => throw new NotSupportedException();
        public override void SetLength(long value) => throw new NotSupportedException();
        public override void Write(byte[] buffer, int offset, int count) => throw new NotSupportedException();
    }

    // endregion
}
