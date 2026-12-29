namespace LightOfHuedot.Core.Tests;

/// <summary>
/// The app from the outside, as the window drives it, against a made-up bridge, a made-up network and a clock
/// the test moves by hand. Nothing here waits for real time.
/// </summary>
public class AppModelTests
{
    private const string BridgeId = "001788fffe1a2b3c";
    private const string Host = "192.0.2.20";

    private const string LightsJson = """
        {"errors":[],"data":[
          {"id":"l1","owner":{"rid":"d1","rtype":"device"},"metadata":{"name":"Lamp A"},
           "on":{"on":true},"dimming":{"brightness":40.0},
           "color_temperature":{"mirek":null,"mirek_schema":{"mirek_minimum":153,"mirek_maximum":500}},
           "color":{"xy":{"x":0.4,"y":0.3}}},
          {"id":"l2","owner":{"rid":"d2","rtype":"device"},"metadata":{"name":"Lamp B"},
           "on":{"on":false},"dimming":{"brightness":10.0},
           "color_temperature":{"mirek":null,"mirek_schema":{"mirek_minimum":153,"mirek_maximum":500}},
           "color":{"xy":{"x":0.2,"y":0.2}}},
          {"id":"l3","owner":{"rid":"d3","rtype":"device"},"metadata":{"name":"Lamp C"},
           "on":{"on":true},"dimming":{"brightness":75.0},
           "color_temperature":{"mirek":366,"mirek_schema":{"mirek_minimum":153,"mirek_maximum":454}}}
        ]}
        """;

    private const string RoomsJson = """
        {"errors":[],"data":[
          {"id":"r1","metadata":{"name":"Office"},
           "children":[{"rid":"d1","rtype":"device"},{"rid":"d2","rtype":"device"}],
           "services":[{"rid":"g1","rtype":"grouped_light"}]},
          {"id":"r2","metadata":{"name":"Hall"},
           "children":[{"rid":"d3","rtype":"device"}],
           "services":[{"rid":"g2","rtype":"grouped_light"}]}
        ]}
        """;

    private const string HomeJson = """
        {"errors":[],"data":[{"id":"h","children":[],"services":[{"rid":"gh","rtype":"grouped_light"}]}]}
        """;

    private static readonly HttpResponse Ok = new(200, """{"errors":[],"data":[]}""");

    /// <summary>The network as the app sees it.</summary>
    private sealed class FakeFinder : IBridgeFinder
    {
        public Dictionary<string, DiscoveredBridge> AtAddress { get; } = [];
        public List<Action<DiscoveredBridge>> Searches { get; } = [];
        public int Running;

        public Task<DiscoveredBridge> Probe(string rawHost, CancellationToken cancel = default)
        {
            if (HueHost.Normalise(rawHost) is not { } host)
            {
                return Task.FromException<DiscoveredBridge>(new HueException.Api(0, L10n.ConnectAddressInvalid));
            }
            return AtAddress.TryGetValue(host, out var bridge)
                ? Task.FromResult(bridge)
                : Task.FromException<DiscoveredBridge>(new HueException.Unreachable());
        }

        public Task Search(Action<DiscoveredBridge> found, CancellationToken cancel)
        {
            Searches.Add(found);
            Running += 1;
            cancel.Register(() => Running -= 1);
            return Task.CompletedTask;
        }

        /// <summary>A bridge shows up for every search that was ever started, as a slow answer would.</summary>
        public void Announce(DiscoveredBridge bridge)
        {
            foreach (var search in Searches.ToArray()) search(bridge);
        }
    }

    private sealed class FakeMicrophone : IMicrophone
    {
        public bool IsAllowed { get; set; } = true;
        public bool Opens { get; set; } = true;
        public bool Listening { get; private set; }
        public int Starts { get; private set; }

        public bool Start()
        {
            if (!Opens) return false;
            if (!Listening) Starts += 1;
            Listening = true;
            return true;
        }

        public void Stop() => Listening = false;

        public SoundReading Reading() => Listening ? new SoundReading(1.0, 220.0, 1.0) : SoundReading.Silent;
    }

    /// <summary>Everything a test needs, wired the way the app wires it.</summary>
    private sealed class World
    {
        public VirtualScheduler Scheduler { get; } = new();
        public MemorySettings Settings { get; } = new();
        public MemorySecrets Secrets { get; } = new();
        public FakeFinder Finder { get; } = new();
        public FakeMicrophone Microphone { get; } = new();
        public List<(string Host, FakeBridge.Call Call)> Calls { get; } = [];
        public byte[]? Certificate { get; set; } = [0x30, 0x01, 0x02];
        public HashSet<string> Unreachable { get; } = [];
        public Func<FakeBridge.Call, HttpResponse?>? Answer { get; set; }
        public bool StoreRefusesKeys { get; set; }
        public Storage Storage => new(Settings);

        public static string Fingerprint(byte[] certificate) => BridgeTrust.FingerprintOf(certificate);

        /// <summary>The bridge takes what is put to it and never answers.</summary>
        public bool Silent { get; set; }

        private sealed class MaybeSilent(IHueTransport inner, Func<bool> silent) : IHueTransport
        {
            public string Host => inner.Host;

            public Task<HttpResponse> Request(
                string method,
                string path,
                string? body = null,
                IReadOnlyDictionary<string, string>? headers = null,
                int readTimeoutMs = HueTimeouts.DefaultReadMs,
                CancellationToken cancel = default)
            {
                var answer = inner.Request(method, path, body, headers, readTimeoutMs, cancel);
                return silent() && method == "PUT" ? new TaskCompletionSource<HttpResponse>().Task : answer;
            }
        }

        private IHueTransport TransportTo(string host, BridgeTrust trust) => new MaybeSilent(Answering(host, trust), () => Silent);

        private FakeBridge Answering(string host, BridgeTrust trust) => new FakeBridge(call =>
        {
            Calls.Add((host, call));
            if (Unreachable.Contains(host)) throw new HueException.Unreachable();
            // What the handshake does: the bridge shows its certificate before anything is said.
            if (Certificate is not null && !trust.Accepts(Certificate)) throw new HueException.CertificateChanged();
            if (Answer?.Invoke(call) is { } answer) return answer;
            return call.Path switch
            {
                "/clip/v2/resource/light" => new HttpResponse(200, LightsJson),
                "/clip/v2/resource/room" => new HttpResponse(200, RoomsJson),
                "/clip/v2/resource/zone" => Ok,
                "/clip/v2/resource/bridge_home" => new HttpResponse(200, HomeJson),
                "/api" => new HttpResponse(200, """[{"success":{"username":"the-key"}}]"""),
                _ => Ok,
            };
        }) { Host = host };

        private sealed class RefusingSecrets(MemorySecrets inner, Func<bool> refuses) : ISecretStore
        {
            public bool Put(string name, string value) => !refuses() && inner.Put(name, value);
            public string? Get(string name) => inner.Get(name);
            public void Remove(string name) => inner.Remove(name);
        }

        public AppModel Start(bool demo = false)
        {
            var model = new AppModel(
                Scheduler,
                new Storage(Settings),
                new RefusingSecrets(Secrets, () => StoreRefusesKeys),
                Finder,
                Microphone,
                TransportTo,
                startInDemo: demo);
            Scheduler.RunCurrent();
            return model;
        }

        /// <summary>A world in which the app was paired with the bridge on an earlier day.</summary>
        public World Paired(string? group = "r1")
        {
            Storage.SaveBridges([new PairedBridge(BridgeId, Host, "Upstairs", Fingerprint(Certificate!))]);
            Secrets.Put(AppModel.KeyName(BridgeId), "the-key");
            if (group is not null) Storage.CurrentPlace = PlaceKey.Of(BridgeId, group);
            return this;
        }

        public IEnumerable<FakeBridge.Call> Puts => Calls.Where(entry => entry.Call.Method == "PUT").Select(entry => entry.Call);
    }

    public AppModelTests()
    {
        // Whatever is awaited here finishes on the thread that moves the clock, in the order the test says.
        SynchronizationContext.SetSynchronizationContext(null);
    }

    private static readonly DiscoveredBridge Found = new(BridgeId, Host, "Upstairs", "BSB002");

    /// <summary>A bridge whose button nobody presses.</summary>
    private static HttpResponse? ButtonNotPressed(FakeBridge.Call call) => call.Path == "/api"
        ? new HttpResponse(200, """[{"error":{"type":101,"address":"","description":"link button not pressed"}}]""")
        : null;

    // region Finding and pairing

    [Fact]
    public void WithNothingStoredTheAppLooksForBridges()
    {
        var world = new World();
        var model = world.Start();

        Assert.Equal(Phase.Connect, model.Phase);
        Assert.True(model.Scanning);
        Assert.Empty(model.Discovered);
        Assert.Empty(world.Calls);

        world.Finder.Announce(Found);
        world.Finder.Announce(Found);
        world.Finder.Announce(new DiscoveredBridge("other", "192.0.2.21", null, null));
        world.Scheduler.RunCurrent();
        Assert.Equal([BridgeId, "other"], model.Discovered.Select(bridge => bridge.Id));

        // The search is given twelve seconds.
        world.Scheduler.AdvanceBy(11_999);
        Assert.True(model.Scanning);
        world.Scheduler.AdvanceBy(1);
        Assert.False(model.Scanning);
        Assert.Equal(0, world.Finder.Running);
        // What an ended search still finds is not listed.
        world.Finder.Announce(new DiscoveredBridge("late", "192.0.2.22", null, null));
        world.Scheduler.RunCurrent();
        Assert.Equal(2, model.Discovered.Count);
    }

    [Fact]
    public void ScanningAgainStartsFromAnEmptyList()
    {
        var world = new World();
        var model = world.Start();
        world.Finder.Announce(Found);
        world.Scheduler.RunCurrent();

        model.StartScan();
        Assert.Empty(model.Discovered);
        Assert.True(model.Scanning);
        Assert.Equal(1, world.Finder.Running);
    }

    [Fact]
    public void PairingWaitsForTheButtonThenKeepsTheKeyAndTheCertificate()
    {
        var world = new World();
        var polls = 0;
        world.Answer = call => call.Path == "/api" && ++polls < 3
            ? new HttpResponse(200, """[{"error":{"type":101,"address":"","description":"link button not pressed"}}]""")
            : null;
        var model = world.Start();

        model.BeginPairing(Found);
        Assert.Equal([new Screen.Pairing()], model.Stack);
        Assert.Equal(Found, model.PairTarget);
        Assert.Equal(new PairState.Waiting(30), model.PairState);

        world.Scheduler.AdvanceBy(1_000);
        Assert.Equal(new PairState.Waiting(29), model.PairState);
        Assert.Equal(1, polls);
        world.Scheduler.AdvanceBy(1_000);
        Assert.Equal(2, polls);
        Assert.Null(world.Secrets.Get(AppModel.KeyName(BridgeId)));

        // The button was pressed: the third question, four seconds in, is answered with a key.
        world.Scheduler.AdvanceBy(2_000);
        Assert.Equal(3, polls);
        Assert.Equal("the-key", world.Secrets.Get(AppModel.KeyName(BridgeId)));
        var saved = world.Storage.LoadBridges().FirstOrDefault()!;
        Assert.Equal(new PairedBridge(BridgeId, Host, "Upstairs", World.Fingerprint(world.Certificate!)), saved);
        Assert.Null(world.Settings.Get(AppModel.KeyName(BridgeId)));

        Assert.Equal(Phase.Ready, model.Phase);
        Assert.Empty(model.Stack);
        Assert.Equal(new PairState.Idle(), model.PairState);
        Assert.Null(model.PairTarget);
        Assert.False(model.Scanning);
        // The lights were read straight away, with the new key.
        Assert.Equal(["l1", "l2", "l3"], model.Lights.Select(light => light.Id));
        Assert.Equal("the-key", world.Calls.Last().Call.Headers["hue-application-key"]);
        // The pairing question itself carries no key and introduces the app.
        var question = world.Calls.First(entry => entry.Call.Path == "/api").Call;
        Assert.Equal("""{"devicetype":"light_of_dot#windows"}""", question.Body);
        Assert.Empty(question.Headers);
    }

    [Fact]
    public void PairingGivesUpAfterThirtySeconds()
    {
        var world = new World
        {
            Answer = call => call.Path == "/api"
                ? new HttpResponse(200, """[{"error":{"type":101,"address":"","description":"link button not pressed"}}]""")
                : null,
        };
        var model = world.Start();
        model.BeginPairing(Found);

        world.Scheduler.AdvanceBy(29_999);
        Assert.Equal(new PairState.Waiting(1), model.PairState);
        world.Scheduler.AdvanceBy(1);
        Assert.Equal(new PairState.TimedOut(), model.PairState);
        // Asked every two seconds, fifteen times in all.
        Assert.Equal(15, world.Calls.Count(entry => entry.Call.Path == "/api"));
        Assert.Null(world.Storage.LoadBridges().FirstOrDefault());
        Assert.Equal(Phase.Connect, model.Phase);
    }

    [Fact]
    public void WhatGoesWrongWhilePairingIsShownAndAskingGoesOn()
    {
        var world = new World();
        world.Unreachable.Add(Host);
        var model = world.Start();
        model.BeginPairing(Found);

        world.Scheduler.AdvanceBy(1_000);
        Assert.Equal(new PairState.Waiting(29, L10n.HueErrorUnreachable), model.PairState);

        world.Unreachable.Clear();
        world.Scheduler.AdvanceBy(1_000);
        Assert.Equal(Phase.Ready, model.Phase);
    }

    [Fact]
    public void LeavingThePairingScreenStopsAsking()
    {
        var world = new World
        {
            Answer = call => call.Path == "/api"
                ? new HttpResponse(200, """[{"error":{"type":101,"address":"","description":"link button not pressed"}}]""")
                : null,
        };
        var model = world.Start();
        model.BeginPairing(Found);
        world.Scheduler.AdvanceBy(3_000);
        var asked = world.Calls.Count;

        Assert.True(model.Back());
        Assert.Equal(new PairState.Idle(), model.PairState);
        Assert.Null(model.PairTarget);
        world.Scheduler.AdvanceBy(60_000);
        Assert.Equal(asked, world.Calls.Count);
        Assert.Equal(new PairState.Idle(), model.PairState);
    }

    [Fact]
    public void AFirstGenerationBridgeIsTurnedDownWithoutAsking()
    {
        var world = new World();
        var model = world.Start();
        model.BeginPairing(Found with { ModelId = "BSB001" });

        Assert.Equal(new PairState.Failed(L10n.ConnectOldBridge), model.PairState);
        world.Scheduler.AdvanceBy(5_000);
        Assert.Empty(world.Calls);
    }

    [Fact]
    public void AKeyThatCannotBeStoredIsNotUsed()
    {
        var world = new World { StoreRefusesKeys = true };
        var model = world.Start();
        model.BeginPairing(Found);
        world.Scheduler.RunCurrent();

        Assert.Equal(new PairState.Failed(L10n.PairKeyNotStored), model.PairState);
        Assert.Null(world.Storage.LoadBridges().FirstOrDefault());
        Assert.Equal(Phase.Connect, model.Phase);
    }

    [Fact]
    public void ABridgeThatShowedNoCertificateIsNotPairedWith()
    {
        var world = new World { Certificate = null };
        var model = world.Start();
        model.BeginPairing(Found);
        world.Scheduler.RunCurrent();

        Assert.Equal(new PairState.Failed(L10n.PairNoIdentity), model.PairState);
        Assert.Null(world.Secrets.Get(AppModel.KeyName(BridgeId)));
    }

    [Fact]
    public async Task ATypedAddressIsCheckedBeforePairingStarts()
    {
        var world = new World { Answer = ButtonNotPressed };
        world.Finder.AtAddress[Host] = Found;
        var model = world.Start();

        Assert.Equal(L10n.ConnectAddressInvalid, await model.ConnectManually("not an address!"));
        Assert.Equal(L10n.ConnectNoBridgeAtAddress, await model.ConnectManually("192.0.2.99"));
        Assert.Empty(model.Stack);

        Assert.Null(await model.ConnectManually($" https://{Host}/ "));
        Assert.Equal([Found], model.Discovered);
        Assert.Equal([new Screen.Pairing()], model.Stack);
        Assert.Equal(Found, model.PairTarget);
    }

    // endregion

    // region A bridge the app knows

    [Fact]
    public void AStoredBridgeIsReadAtOnceWithItsKeyAndItsPinnedCertificate()
    {
        var world = new World().Paired(group: null);
        var model = world.Start();

        Assert.Equal(Phase.Ready, model.Phase);
        Assert.False(model.Demo);
        Assert.False(model.Scanning);
        Assert.False(model.Refreshing);
        Assert.Null(model.ErrorMessage);
        Assert.Equal(
            ["/clip/v2/resource/light", "/clip/v2/resource/room", "/clip/v2/resource/zone", "/clip/v2/resource/bridge_home"],
            world.Calls.Select(entry => entry.Call.Path));
        Assert.All(world.Calls, entry => Assert.Equal("the-key", entry.Call.Headers["hue-application-key"]));
        Assert.Equal(["home", "r2", "r1"], model.Groups.Select(group => group.Id));

        // With no room chosen yet the first room is taken. Nothing was chosen, so nothing is remembered.
        Assert.Equal("r2", model.CurrentPlace?.Id);
        Assert.Null(world.Storage.CurrentPlace);
        Assert.Equal("Hall · 1 light", model.TargetLabel);
        Assert.Equal(1, model.TargetCount);
    }

    [Fact]
    public void TheChosenRoomIsKeptAndItsLightsAreTheDots()
    {
        var world = new World().Paired();
        var model = world.Start();

        Assert.Equal("r1", model.CurrentPlace?.Id);
        Assert.Equal(["l1", "l2"], model.TargetLights.Select(light => light.Id));
        Assert.Equal("Office · 2 lights", model.TargetLabel);
        Assert.True(model.GroupAvailable);

        model.SelectPlace(PlaceKey.Of(BridgeId, "home"));
        Assert.Equal(PlaceKey.Of(BridgeId, "home"), world.Storage.CurrentPlace);
        Assert.Equal(3, model.TargetCount);
    }

    [Fact]
    public void AKeyTheBridgeNoLongerAcceptsAsksForPairingAgain()
    {
        var world = new World { Answer = _ => new HttpResponse(403, "") }.Paired();
        var model = world.Start();

        Assert.True(model.NeedsPairing);
        Assert.Equal(L10n.HueErrorNotAccepted, model.ErrorMessage);
        Assert.Empty(model.Lights);
        Assert.Equal(Phase.Ready, model.Phase);
    }

    [Fact]
    public void AnotherDeviceAtTheBridgesAddressIsNotTalkedTo()
    {
        var world = new World().Paired();
        world.Certificate = [0x30, 0x09, 0x09];
        var model = world.Start();

        Assert.True(model.NeedsPairing);
        Assert.Equal(L10n.HueErrorWrongBridge, model.ErrorMessage);
        Assert.Empty(model.Lights);
    }

    [Fact]
    public void ABridgeThatMovedIsFoundAgainByItsId()
    {
        var world = new World().Paired();
        world.Unreachable.Add(Host);
        var model = world.Start();

        Assert.True(model.Refreshing);
        world.Finder.Announce(new DiscoveredBridge("someone-else", "192.0.2.50", null, null));
        world.Finder.Announce(Found with { Host = "192.0.2.44" });
        world.Scheduler.RunCurrent();

        Assert.False(model.Refreshing);
        Assert.Null(model.ErrorMessage);
        Assert.Equal("192.0.2.44", model.Bridge!.Host);
        Assert.Equal("192.0.2.44", world.Storage.LoadBridges().FirstOrDefault()!.Host);
        Assert.Equal(3, model.Lights.Count);
        Assert.Equal(0, world.Finder.Running);
        // The certificate pinned when pairing still has to match at the new address.
        Assert.Equal(World.Fingerprint(world.Certificate!), world.Storage.LoadBridges().FirstOrDefault()!.Fingerprint);
    }

    [Fact]
    public void ABridgeThatIsJustOffSaysSoAfterFiveSeconds()
    {
        var world = new World().Paired();
        world.Unreachable.Add(Host);
        var model = world.Start();

        world.Scheduler.AdvanceBy(4_999);
        Assert.True(model.Refreshing);
        world.Scheduler.AdvanceBy(1);
        Assert.False(model.Refreshing);
        Assert.Equal(L10n.HueErrorUnreachable, model.ErrorMessage);
        Assert.False(model.NeedsPairing);
        Assert.Equal(Host, model.Bridge!.Host);

        // Trying again works once it is back.
        world.Unreachable.Clear();
        model.Refresh();
        world.Scheduler.RunCurrent();
        Assert.Null(model.ErrorMessage);
        Assert.Equal(3, model.Lights.Count);
    }

    [Fact]
    public void DisconnectingForgetsTheBridgeAndItsKey()
    {
        var world = new World().Paired();
        var model = world.Start();
        model.Open(new Screen.Settings());

        model.DisconnectBridge(BridgeId);

        Assert.Null(world.Secrets.Get(AppModel.KeyName(BridgeId)));
        Assert.Null(world.Storage.LoadBridges().FirstOrDefault());
        Assert.Null(world.Storage.CurrentPlace);
        Assert.Null(model.Bridge);
        Assert.Empty(model.Lights);
        Assert.Empty(model.Stack);
        Assert.Equal(Phase.Connect, model.Phase);
        Assert.True(model.Scanning);
    }

    // endregion

    // region Demo mode

    [Fact]
    public void DemoModeForOneRunStoresNothingAndTalksToNoBridge()
    {
        var world = new World().Paired();
        var model = world.Start(demo: true);

        Assert.Equal(Phase.Ready, model.Phase);
        Assert.True(model.Demo);
        Assert.False(world.Storage.Demo);
        Assert.Equal(6, model.TargetCount);
        Assert.True(model.GroupAvailable);
        Assert.Equal("Demo room · 6 dots", model.TargetLabel);
        Assert.Empty(world.Calls);

        model.StartShow(model.ShowFor("aurora")!);
        Assert.Equal("aurora", model.ActiveShowId);
        var engine = model.ActiveEngine!;
        Assert.Equal(6, engine.Dots.Count);
        Assert.True(engine.IsRunning);
        world.Scheduler.AdvanceBy(5_000);
        Assert.True(engine.Frame > 3);
        Assert.Contains(engine.Dots, dot => dot.State.Brightness > 0.0);
        Assert.Empty(world.Calls);

        model.StopShow();
        Assert.Null(model.ActiveShowId);
        Assert.False(engine.IsRunning);
        Assert.False(model.Sending);
        Assert.Empty(world.Calls);

        // Leaving the demo goes back to the bridge the app was paired with.
        model.LeaveDemo();
        world.Scheduler.RunCurrent();
        Assert.False(model.Demo);
        Assert.Equal(Phase.Ready, model.Phase);
        Assert.Equal(3, model.Lights.Count);
    }

    [Fact]
    public void TheDemoButtonIsRememberedUntilTheDemoIsLeft()
    {
        var world = new World { Answer = ButtonNotPressed };
        var model = world.Start();
        model.BeginPairing(Found);

        model.EnterDemo();
        Assert.True(model.Demo);
        Assert.True(world.Storage.Demo);
        Assert.Equal(Phase.Ready, model.Phase);
        Assert.Empty(model.Stack);
        Assert.False(model.Scanning);
        Assert.Equal(new PairState.Idle(), model.PairState);

        // The next start is a demo again.
        Assert.True(world.Start().Demo);

        model.LeaveDemo();
        Assert.False(world.Storage.Demo);
        Assert.Equal(Phase.Connect, model.Phase);
        Assert.True(model.Scanning);
    }

    [Fact]
    public void SwitchingShowsInTheDemoReplacesTheRunningOne()
    {
        var world = new World();
        var model = world.Start(demo: true);
        model.StartShow(model.ShowFor("aurora")!);
        var first = model.ActiveEngine!;

        model.StartShow(model.ShowFor("zen")!);
        Assert.False(first.IsRunning);
        Assert.Equal("zen", model.ActiveShowId);
        Assert.True(model.ActiveEngine!.IsRunning);
    }

    // endregion

    // region Playing on real lights

    [Fact]
    public void AShowReadsTheLightsFirstThenSendsNoFasterThanTheBridgeTakes()
    {
        var world = new World().Paired();
        var model = world.Start();
        world.Calls.Clear();

        model.StartShow(model.ShowFor("running-dot")!);
        Assert.Equal("running-dot", model.ActiveShowId);
        Assert.False(model.Starting);
        // The lights as they are now, to put back later.
        Assert.Equal("/clip/v2/resource/light", world.Calls[0].Call.Path);

        world.Scheduler.AdvanceBy(10_000);
        var puts = world.Puts.ToList();
        Assert.NotEmpty(puts);
        Assert.All(puts, put => Assert.Equal("the-key", put.Headers["hue-application-key"]));
        Assert.All(puts, put => Assert.Equal(HueTimeouts.CommandReadMs, put.ReadTimeoutMs));
        // At most one command every 125 ms: eighty in ten seconds, and one to start with.
        Assert.True(puts.Count <= 81, $"{puts.Count} commands in ten seconds");
        Assert.Contains(puts, put => put.Path is "/clip/v2/resource/light/l1" or "/clip/v2/resource/grouped_light/g1");
        Assert.DoesNotContain(puts, put => put.Path.EndsWith("/l3", StringComparison.Ordinal));
    }

    [Fact]
    public void StoppingPutsTheLightsBackAsTheyWere()
    {
        var world = new World().Paired();
        var model = world.Start();
        model.StartShow(model.ShowFor("aurora")!);
        world.Scheduler.AdvanceBy(3_000);
        world.Calls.Clear();

        model.StopShow();
        Assert.Null(model.ActiveShowId);
        Assert.Null(model.ActiveEngine);
        Assert.True(model.Sending);
        var sent = model.WhenSent();
        Assert.False(sent.IsCompleted);

        world.Scheduler.AdvanceBy(1_000);
        Assert.False(model.Sending);
        Assert.True(sent.IsCompletedSuccessfully);
        var puts = world.Puts.ToList();
        Assert.Equal(
            ["/clip/v2/resource/light/l1", "/clip/v2/resource/light/l2", "/clip/v2/resource/light/l2"],
            puts.Select(put => put.Path));
        Assert.Equal(
            """{"on":{"on":true},"dimming":{"brightness":40.0},"color":{"xy":{"x":0.4,"y":0.3}},"dynamics":{"duration":400}}""",
            puts[0].Body);
        // A light that was off is given its colour and brightness all the same, and only then switched off:
        // writing its state is what ends a drift the bridge may have left in it.
        Assert.Equal("""{"dimming":{"brightness":10.0},"color":{"xy":{"x":0.2,"y":0.2}}}""", puts[1].Body);
        Assert.Equal("""{"on":{"on":false}}""", puts[2].Body);

        // Nothing more goes out afterwards.
        world.Scheduler.AdvanceBy(10_000);
        Assert.Equal(3, world.Puts.Count());
        Assert.True(model.WhenSent().IsCompletedSuccessfully);
    }

    [Fact]
    public void WithRestoringSwitchedOffTheLightsStayAsTheShowLeftThem()
    {
        var world = new World().Paired();
        var model = world.Start();
        model.UpdateRestoreOnStop(false);
        Assert.False(world.Storage.RestoreOnStop);
        model.StartShow(model.ShowFor("aurora")!);
        world.Scheduler.AdvanceBy(3_000);
        world.Calls.Clear();

        model.StopShow();
        world.Scheduler.AdvanceBy(2_000);
        Assert.Empty(world.Puts);
        Assert.False(model.Sending);
    }

    [Fact]
    public void SwitchingShowsKeepsTheFirstPictureOfTheLights()
    {
        var world = new World().Paired();
        var model = world.Start();
        model.StartShow(model.ShowFor("aurora")!);
        world.Scheduler.AdvanceBy(2_000);
        world.Calls.Clear();

        model.StartShow(model.ShowFor("zen")!);
        Assert.Equal("zen", model.ActiveShowId);
        // The lights are not read again: what they show now is the first show, not how they were.
        Assert.DoesNotContain(world.Calls, entry => entry.Call.Method == "GET");

        world.Scheduler.AdvanceBy(2_000);
        world.Calls.Clear();
        model.StopShow();
        world.Scheduler.AdvanceBy(1_000);
        Assert.Equal("""{"on":{"on":false}}""", world.Puts.Last().Body);
    }

    [Fact]
    public void ChoosingAnotherRoomStopsNothing()
    {
        var world = new World().Paired();
        var model = world.Start();
        model.StartShow(model.ShowFor("aurora")!);
        world.Scheduler.AdvanceBy(1_000);

        model.SelectPlace(PlaceKey.Of(BridgeId, "r2"));
        Assert.Equal("r2", model.CurrentPlace?.Id);
        // Nothing plays in the hall, and the show in the office plays on.
        Assert.Null(model.ActiveShowId);
        var playing = Assert.Single(model.Playing);
        Assert.Equal("r1", playing.Place.Id);
        Assert.Equal("aurora", playing.Config.Id);
    }

    [Fact]
    public void ARoomWithoutLightsSaysSoInsteadOfStarting()
    {
        var world = new World
        {
            Answer = call => call.Path == "/clip/v2/resource/light" ? Ok : null,
        }.Paired();
        var model = world.Start();

        model.StartShow(model.ShowFor("aurora")!);
        Assert.Null(model.ActiveShowId);
        Assert.Equal(L10n.ErrorNoPlayableLights, model.ErrorMessage);
    }

    [Fact]
    public void EightFailedCommandsInARowStopTheShow()
    {
        var world = new World().Paired();
        var model = world.Start();
        model.StartShow(model.ShowFor("running-dot")!);
        world.Scheduler.AdvanceBy(1_000);
        Assert.NotNull(model.ActiveShowId);

        world.Unreachable.Add(Host);
        world.Scheduler.AdvanceBy(30_000);
        Assert.Null(model.ActiveShowId);
        Assert.Equal(L10n.ErrorBridgeLost, model.ErrorMessage);
        Assert.False(model.NeedsPairing);
    }

    [Fact]
    public void AFewLostCommandsDoNotStopAShow()
    {
        var world = new World().Paired();
        var model = world.Start();
        var failures = 0;
        world.Answer = call => call.Method == "PUT" && ++failures % 2 == 0 ? new HttpResponse(500, "") : null;
        model.StartShow(model.ShowFor("running-dot")!);

        world.Scheduler.AdvanceBy(30_000);
        Assert.Equal("running-dot", model.ActiveShowId);
        Assert.True(failures > 20);
    }

    [Fact]
    public void AKeyTakenAwayWhileAShowPlaysStopsItAtOnce()
    {
        var world = new World().Paired();
        var model = world.Start();
        model.StartShow(model.ShowFor("running-dot")!);
        world.Scheduler.AdvanceBy(1_000);

        world.Answer = _ => new HttpResponse(403, "");
        world.Scheduler.AdvanceBy(2_000);
        Assert.Null(model.ActiveShowId);
        Assert.True(model.NeedsPairing);
        Assert.Equal(L10n.HueErrorNotAccepted, model.ErrorMessage);
    }

    [Fact]
    public void WithCarryingOnSwitchedOffClosingTheWindowEndsTheShowAndTheLastCommandsStillGoOut()
    {
        var world = new World().Paired();
        var model = world.Start();
        model.UpdateCarryOn(false);
        model.StartShow(model.ShowFor("aurora")!);
        world.Scheduler.AdvanceBy(3_000);
        world.Calls.Clear();

        model.Close();
        var sent = model.WhenSent();
        Assert.False(sent.IsCompleted);
        world.Scheduler.AdvanceBy(1_000);
        Assert.True(sent.IsCompletedSuccessfully);
        Assert.Equal(3, world.Puts.Count());
        // No scene was ever asked about, made or written.
        Assert.DoesNotContain(world.Calls, entry => entry.Call.Path.Contains("/scene", StringComparison.Ordinal));
    }

    [Fact]
    public void TheAppStopsWaitingForABridgeThatNeverAnswers()
    {
        var world = new World().Paired();
        var model = world.Start();
        model.StartShow(model.ShowFor("aurora")!);
        world.Scheduler.AdvanceBy(3_000);

        // From now on the bridge takes the commands and never says a word again.
        world.Silent = true;
        model.Close();
        var sent = model.WhenSent();
        world.Scheduler.AdvanceBy(9_900);
        Assert.False(sent.IsCompleted);
        Assert.True(model.Sending);
        // Ten seconds is the longest the window is kept from closing.
        world.Scheduler.AdvanceBy(200);
        Assert.True(sent.IsCompletedSuccessfully);
        Assert.False(model.Sending);
    }

    // endregion

    // region Live Sound and the window

    [Fact]
    public void LiveSoundDoesNotStartWhileWindowsKeepsTheMicrophoneFromTheApp()
    {
        var world = new World();
        world.Microphone.IsAllowed = false;
        var model = world.Start(demo: true);

        model.StartShow(model.ShowFor("sound")!);
        Assert.True(model.MicrophoneBlocked);
        Assert.Null(model.ActiveShowId);
        Assert.False(world.Microphone.Listening);

        // Allowed in the Windows settings; coming back to the app notices.
        world.Microphone.IsAllowed = true;
        model.OnMinimised();
        model.OnRestored();
        Assert.False(model.MicrophoneBlocked);
        model.StartShow(model.ShowFor("sound")!);
        Assert.Equal("sound", model.ActiveShowId);
        Assert.True(world.Microphone.Listening);
    }

    [Fact]
    public void LiveSoundListensOnlyWhileTheWindowIsOnScreen()
    {
        var world = new World();
        var model = world.Start(demo: true);
        model.StartShow(model.ShowFor("sound")!);
        var engine = model.ActiveEngine!;
        Assert.True(world.Microphone.Listening);
        world.Scheduler.AdvanceBy(2_000);
        var frames = engine.Frame;
        Assert.True(frames > 3);

        model.OnMinimised();
        Assert.False(world.Microphone.Listening);
        Assert.True(engine.IsPaused);
        world.Scheduler.AdvanceBy(5_000);
        Assert.True(engine.Frame <= frames + 1);
        Assert.Equal("sound", model.ActiveShowId);

        model.OnRestored();
        Assert.True(world.Microphone.Listening);
        Assert.False(engine.IsPaused);
        world.Scheduler.AdvanceBy(2_000);
        Assert.True(engine.Frame > frames + 3);

        model.StopShow();
        Assert.False(world.Microphone.Listening);
    }

    [Fact]
    public void AMicrophoneThatCannotBeOpenedEndsLiveSoundWithAReason()
    {
        var world = new World();
        world.Microphone.Opens = false;
        var model = world.Start(demo: true);

        model.StartShow(model.ShowFor("sound")!);
        Assert.Null(model.ActiveShowId);
        Assert.Equal(L10n.ShowMicrophoneUnavailable, model.ErrorMessage);
    }

    [Fact]
    public void AnOrdinaryShowKeepsPlayingWhileTheWindowIsMinimised()
    {
        var world = new World();
        var model = world.Start(demo: true);
        model.StartShow(model.ShowFor("running-dot")!);
        var engine = model.ActiveEngine!;
        world.Scheduler.AdvanceBy(1_000);
        var frames = engine.Frame;

        model.OnMinimised();
        Assert.False(engine.IsPaused);
        world.Scheduler.AdvanceBy(3_000);
        Assert.True(engine.Frame > frames);
        Assert.False(world.Microphone.Listening);
        Assert.Equal(0, world.Microphone.Starts);
    }

    // endregion

    // region Speed, brightness and settings

    [Fact]
    public void SpeedAndBrightnessReachTheRunningShowAndAreKeptWhenLetGo()
    {
        var world = new World();
        var model = world.Start(demo: true);
        Assert.Equal(new ShowTuning(), model.TuningFor("aurora"));
        model.StartShow(model.ShowFor("aurora")!);

        model.SetSpeed("aurora", 99.0);
        model.SetBrightness("aurora", 0.0);
        Assert.Equal(new ShowTuning(ShowTuning.MaxSpeed, ShowTuning.MinBrightness), model.TuningFor("aurora"));
        Assert.Equal(ShowTuning.MaxSpeed, model.ActiveEngine!.Speed);
        Assert.Equal(ShowTuning.MinBrightness, model.ActiveEngine!.Brightness);
        // Another show's sliders do not touch the one that plays.
        model.SetSpeed("zen", 0.5);
        Assert.Equal(ShowTuning.MaxSpeed, model.ActiveEngine!.Speed);

        Assert.Null(world.Storage.LoadTuning("aurora"));
        model.SaveTuning("aurora");
        Assert.Equal(model.TuningFor("aurora"), world.Storage.LoadTuning("aurora"));

        // The next start of the app, and of the show, has them.
        var again = world.Start(demo: true);
        Assert.Equal(new ShowTuning(ShowTuning.MaxSpeed, ShowTuning.MinBrightness), again.TuningFor("aurora"));
        again.StartShow(again.ShowFor("aurora")!);
        Assert.Equal(ShowTuning.MaxSpeed, again.ActiveEngine!.Speed);
    }

    [Fact]
    public void SettingsAreKeptForTheNextStart()
    {
        var world = new World();
        var model = world.Start(demo: true);
        Assert.Equal(Appearance.System, model.Appearance);
        Assert.True(model.RestoreOnStop);
        Assert.True(model.KeepAwake);

        model.UpdateAppearance(Appearance.Light);
        model.UpdateKeepAwake(false);
        model.UpdateRestoreOnStop(false);

        var again = world.Start(demo: true);
        Assert.Equal(Appearance.Light, again.Appearance);
        Assert.False(again.KeepAwake);
        Assert.False(again.RestoreOnStop);
    }

    [Fact]
    public void SeveralChangesMadeInOneGoAreReportedOnce()
    {
        var world = new World();
        var model = world.Start(demo: true);
        var reports = 0;
        model.Changed += () => reports += 1;

        model.UpdateAppearance(Appearance.Dark);
        model.UpdateKeepAwake(false);
        model.Open(new Screen.Settings());
        Assert.Equal(0, reports);
        world.Scheduler.RunCurrent();
        Assert.Equal(1, reports);

        // Setting something to what it already is reports nothing.
        model.UpdateAppearance(Appearance.Dark);
        world.Scheduler.RunCurrent();
        Assert.Equal(1, reports);
    }

    // endregion

    // region Screens, the editor and the user's own shows

    [Fact]
    public void ScreensStackAndBackLeavesTheTopOne()
    {
        var world = new World();
        var model = world.Start(demo: true);
        Assert.False(model.Back());

        model.Open(new Screen.Settings());
        model.Open(new Screen.Settings());
        Assert.Equal([new Screen.Settings()], model.Stack);

        Assert.True(model.OpenShow("aurora"));
        Assert.True(model.OpenShow("zen"));
        // One show screen at a time: a second one replaces the first.
        Assert.Equal([new Screen.Settings(), new Screen.Show("zen")], model.Stack);
        Assert.False(model.OpenShow("nope"));

        Assert.True(model.Back());
        Assert.True(model.Back());
        Assert.Empty(model.Stack);
    }

    [Fact]
    public void ANewShowIsKeptOnlyWhenItIsSaved()
    {
        var world = new World();
        var model = world.Start(demo: true);

        model.OpenEditor(null);
        var draft = model.EditorDraft!;
        Assert.True(model.EditorIsNew);
        Assert.Equal("My show", draft.Name);
        Assert.StartsWith(CustomShow.IdPrefix, draft.Id);
        Assert.Equal([new Screen.Editor(null)], model.Stack);
        Assert.False(model.EditorHasChanges);
        Assert.Empty(model.CustomShows);

        model.UpdateDraft(draft with { Name = "Evening" });
        Assert.True(model.EditorHasChanges);

        // Leaving without saving keeps nothing.
        model.Back();
        Assert.Null(model.EditorDraft);
        Assert.Empty(model.CustomShows);
        Assert.Empty(world.Storage.LoadCustomShows());

        model.OpenEditor(null);
        model.UpdateDraft(model.EditorDraft! with { Name = "Evening" });
        var id = model.EditorDraft!.Id;
        model.SaveDraft();
        Assert.Equal("Evening", Assert.Single(model.CustomShows).Name);
        Assert.Equal("Evening", Assert.Single(world.Storage.LoadCustomShows()).Name);
        Assert.Equal([new Screen.Show(id)], model.Stack);
        Assert.Null(model.EditorDraft);
        Assert.Equal(PatternKind.Timeline, model.ShowFor(id)!.Pattern);
        Assert.Equal(18, model.AllShows.Count);

        // The next new show gets a name that is not taken.
        model.SaveCustomShow(model.NewCustomShow());
        Assert.Equal("My show", model.CustomShows[1].Name);
        Assert.Equal("My show 2", model.NewCustomShow().Name);
    }

    [Fact]
    public void EditingAShowThatPlaysEndsItAndDeletingTakesItsSettingsAlong()
    {
        var world = new World();
        var model = world.Start(demo: true);
        var show = model.NewCustomShow();
        model.SaveCustomShow(show);
        model.SetSpeed(show.Id, 2.0);
        model.SaveTuning(show.Id);
        model.OpenShow(show.Id);
        model.StartShow(model.ShowFor(show.Id)!);
        Assert.Equal(show.Id, model.ActiveShowId);

        model.OpenEditor(show.Id);
        Assert.False(model.EditorIsNew);
        Assert.Equal([new Screen.Show(show.Id), new Screen.Editor(show.Id)], model.Stack);
        model.UpdateDraft(model.EditorDraft! with { Name = "Changed" });
        model.SaveDraft();
        Assert.Null(model.ActiveShowId);
        Assert.Equal("Changed", model.CustomShowFor(show.Id)!.Name);
        Assert.Equal([new Screen.Show(show.Id)], model.Stack);

        model.OpenEditor(show.Id);
        model.DeleteDraft();
        Assert.Empty(model.CustomShows);
        Assert.Empty(model.Stack);
        Assert.Empty(world.Storage.LoadCustomShows());
        Assert.Null(world.Storage.LoadTuning(show.Id));
        Assert.Equal(new ShowTuning(), model.TuningFor(show.Id));
        Assert.Null(model.ShowFor(show.Id));
    }

    // endregion

    // region Sharing and links

    private static string Vector(string group, int index, string field)
    {
        using var vectors = System.Text.Json.JsonDocument.Parse(Repo.Read("spec", "show-link-vectors.json"));
        return vectors.RootElement.GetProperty(group)[index].GetProperty(field).GetString()!;
    }

    [Fact]
    public void AShowOfTheUsersIsSharedAsAMessageWithItsLink()
    {
        var world = new World();
        var model = world.Start(demo: true);
        var show = model.NewCustomShow() with { Name = "Evening" };
        model.SaveCustomShow(show);

        var text = model.ShareTextFor(show.Id)!;
        Assert.Equal("“Evening”, a light show for Light of Huedot\n" + ShowLinkCodec.WebLink(show), text);
        Assert.StartsWith("https://xfreebird.github.io/light-of-huedot/show/#1", text.Split('\n')[1]);
        // Built-in shows are in every copy of the app; there is nothing to share.
        Assert.Null(model.ShareTextFor("aurora"));

        // From the editor, what is shared is the show as it is right now.
        model.OpenEditor(show.Id);
        model.UpdateDraft(model.EditorDraft! with { Name = "Later" });
        Assert.StartsWith("“Later”", model.ShareTextForDraft());
        Assert.Equal("Evening", model.CustomShowFor(show.Id)!.Name);
    }

    [Fact]
    public void ALinkWithAShowIsOfferedAndAddedOnlyWhenTheUserSaysSo()
    {
        var world = new World();
        var model = world.Start(demo: true);
        var link = Vector("decode", 0, "web");

        Assert.Equal(ImportOutcome.Offered, model.OfferImport("Look at this: " + link));
        var offered = model.PendingImport!;
        Assert.Equal(Vector("decode", 0, "token"), ShowLinkCodec.Encode(offered));
        Assert.StartsWith(CustomShow.IdPrefix, offered.Id);
        Assert.Null(model.Notice);
        // Nothing is kept and nothing plays because a link arrived.
        Assert.Empty(model.CustomShows);
        Assert.Empty(world.Storage.LoadCustomShows());
        Assert.Null(model.ActiveShowId);
        Assert.Empty(model.Stack);

        model.DeclineImport();
        Assert.Null(model.PendingImport);
        Assert.Empty(model.CustomShows);

        model.OfferImport(link);
        model.AcceptImport();
        Assert.Null(model.PendingImport);
        var added = Assert.Single(model.CustomShows);
        Assert.Equal(offered.Name, added.Name);
        Assert.Single(world.Storage.LoadCustomShows());
        Assert.Equal([new Screen.Show(added.Id)], model.Stack);
        Assert.Null(model.ActiveShowId);

        // The same show again, from the app link this time, is not added twice: the one there is opened.
        model.Back();
        Assert.Equal(ImportOutcome.AlreadyThere, model.OfferImport(Vector("decode", 0, "app")));
        Assert.Null(model.PendingImport);
        Assert.Equal(L10n.ImportAlready, model.Notice);
        Assert.Single(model.CustomShows);
        Assert.Equal([new Screen.Show(added.Id)], model.Stack);
        model.ClearNotice();
        Assert.Null(model.Notice);
    }

    [Fact]
    public void AnImportNeverReplacesAShowEvenWithTheSameName()
    {
        var world = new World();
        var model = world.Start(demo: true);
        model.OfferImport(Vector("decode", 0, "token"));
        var name = model.PendingImport!.Name;
        model.DeclineImport();
        var mine = model.NewCustomShow() with { Name = name };
        model.SaveCustomShow(mine);

        Assert.Equal(ImportOutcome.Offered, model.OfferImport(Vector("decode", 0, "token")));
        model.AcceptImport();
        Assert.Equal(2, model.CustomShows.Count);
        Assert.Equal(mine, model.CustomShowFor(mine.Id));
    }

    [Fact]
    public void ATextThatHoldsNoShowChangesNothingAndSaysSo()
    {
        var world = new World();
        var model = world.Start(demo: true);

        foreach (var text in new[] { null, "", "hello there", Vector("refuse", 2, "text"), "https://xfreebird.github.io/light-of-huedot/privacy/" })
        {
            Assert.Equal(ImportOutcome.Invalid, model.OfferImport(text));
            Assert.Equal(L10n.ImportInvalid, model.Notice);
            Assert.Null(model.PendingImport);
        }
        Assert.Empty(model.CustomShows);
    }

    [Fact]
    public void ALinkFromOutsideOpensAScreenOrOffersAShowAndNeverPlays()
    {
        var world = new World();
        var model = world.Start(demo: true);

        model.OpenLink("lightofhuedot://show/aurora");
        Assert.Equal([new Screen.Show("aurora")], model.Stack);
        Assert.Null(model.ActiveShowId);
        Assert.Null(model.PendingImport);

        model.OpenLink("lightofhuedot://show/nope");
        Assert.Equal([new Screen.Show("aurora")], model.Stack);

        model.OpenLink(Vector("decode", 1, "app"));
        Assert.Equal("One", model.PendingImport!.Name);
        Assert.Null(model.ActiveShowId);

        model.DeclineImport();
        model.OpenLink("lightofhuedot://nonsense");
        Assert.Equal(L10n.ImportInvalid, model.Notice);
    }

    [Fact]
    public void ALinkThatArrivesBeforeABridgeIsKnownStillOffersItsShow()
    {
        var world = new World();
        var model = world.Start();
        Assert.Equal(Phase.Connect, model.Phase);

        model.OpenLink(Vector("decode", 1, "app"));
        Assert.NotNull(model.PendingImport);
        model.AcceptImport();
        // It is kept, but there are no lights and no demo to show it on yet, so its screen does not open.
        Assert.Single(model.CustomShows);
        Assert.Empty(model.Stack);

        // A link to a show's screen has nothing to open yet.
        model.OpenLink("lightofhuedot://show/aurora");
        Assert.Empty(model.Stack);
    }

    [Fact]
    public void AShowAcceptedBeforeABridgeIsKnownIsKeptAndTheAppSaysSo()
    {
        var world = new World();
        var model = world.Start();
        Assert.Equal(Phase.Connect, model.Phase);

        Assert.Equal(ImportOutcome.Offered, model.OfferImport(Vector("decode", 0, "web")));
        // The question is asked without a word beside it.
        Assert.Null(model.Notice);
        model.AcceptImport();

        // The Connect screen stays, so only the message tells that the show was kept.
        Assert.Equal(Phase.Connect, model.Phase);
        Assert.Empty(model.Stack);
        Assert.Null(model.PendingImport);
        Assert.Equal(L10n.ImportNote, model.Notice);
        var kept = Assert.Single(model.CustomShows);
        Assert.Single(world.Storage.LoadCustomShows());
        Assert.Null(model.ActiveShowId);

        // The same link once more: nothing is added twice, and the message is the one for a show already there.
        model.ClearNotice();
        Assert.Equal(ImportOutcome.AlreadyThere, model.OfferImport(Vector("decode", 0, "app")));
        Assert.Equal(L10n.ImportAlready, model.Notice);
        Assert.Single(model.CustomShows);
        Assert.Empty(model.Stack);

        // A declined show leaves no message behind.
        model.ClearNotice();
        model.OfferImport(Vector("decode", 1, "app"));
        model.DeclineImport();
        Assert.Null(model.Notice);
        Assert.Single(model.CustomShows);

        // In demo mode the show is among the user's own, and from there on its screen is the answer to a link.
        model.EnterDemo();
        Assert.Equal(Phase.Ready, model.Phase);
        Assert.Equal(kept.Id, Assert.Single(model.CustomShows).Id);
        model.OfferImport(Vector("decode", 1, "app"));
        model.AcceptImport();
        Assert.Null(model.Notice);
        Assert.Equal(2, model.CustomShows.Count);
        Assert.IsType<Screen.Show>(Assert.Single(model.Stack));
    }

    // endregion
}
