namespace LightOfHuedot.Core.Tests;

/// <summary>All timing here is virtual: the queue paces itself with the scheduler, never the wall clock.</summary>
public class CommandQueueTests
{
    private static HueCommand Light(string id, double brightness) =>
        new(HueCommand.Light, id, new JsonMap { ["dimming"] = new JsonMap { ["brightness"] = brightness } });

    private static HueCommand Group(string id) =>
        new(HueCommand.GroupedLight, id, new JsonMap { ["on"] = new JsonMap { ["on"] = true } });

    [Fact]
    public void SendsAreAtLeast125MillisecondsApart()
    {
        var time = new VirtualScheduler();
        var sent = new List<(long, string)>();
        var queue = new CommandQueue(time, command =>
        {
            sent.Add((time.NowMs, command.Id));
            return Task.CompletedTask;
        });

        queue.Submit(Light("a", 10.0));
        queue.Submit(Light("b", 20.0));
        queue.Submit(Light("c", 30.0));
        time.AdvanceUntilIdle();

        Assert.Equal([(0L, "a"), (125L, "b"), (250L, "c")], sent);
    }

    [Fact]
    public void DroppingByKeyLeavesTheOtherWaitingCommandsInLine()
    {
        var time = new VirtualScheduler();
        var sent = new List<string>();
        var queue = new CommandQueue(time, command =>
        {
            sent.Add(command.Id);
            return Task.CompletedTask;
        });

        queue.Submit(Light("a", 10.0));
        queue.Submit(Light("b", 20.0));
        queue.Submit(Group("g"));
        queue.Submit(Light("c", 30.0));
        queue.Drop(["light/b", "grouped_light/g", "light/never-sent"]);
        time.AdvanceUntilIdle();

        Assert.Equal(["a", "c"], sent);
    }

    [Fact]
    public void ItIsIdleOnlyOnceEverythingHasBeenSentAndAnswered()
    {
        var time = new VirtualScheduler();
        var queue = new CommandQueue(time, _ => time.Delay(40));
        Assert.True(queue.IsIdle);

        queue.Submit(Light("a", 10.0));
        queue.Submit(Light("b", 20.0));
        time.RunCurrent();
        // "a" is on its way, "b" is waiting its turn.
        Assert.False(queue.IsIdle);

        time.AdvanceBy(130);
        // Nothing is waiting any more, but "b" has not been answered yet.
        Assert.Equal(0, queue.PendingCount);
        Assert.False(queue.IsIdle);

        time.AdvanceUntilIdle();
        Assert.True(queue.IsIdle);
    }

    [Fact]
    public void ANewerCommandForTheSameLightIsFoldedInAndKeepsItsPlace()
    {
        var time = new VirtualScheduler();
        var sent = new List<HueCommand>();
        var queue = new CommandQueue(time, command =>
        {
            sent.Add(command);
            return Task.CompletedTask;
        });

        queue.Submit(Light("first", 1.0));
        queue.Submit(new HueCommand(HueCommand.Light, "a", new JsonMap
        {
            ["dimming"] = new JsonMap { ["brightness"] = 10.0 },
            ["color"] = new JsonMap { ["xy"] = new JsonMap { ["x"] = 0.1, ["y"] = 0.2 } },
        }));
        queue.Submit(Light("b", 20.0));
        queue.Submit(Light("a", 55.0));
        Assert.Equal(2, queue.PendingCount);
        time.AdvanceUntilIdle();

        Assert.Equal(["first", "a", "b"], sent.Select(command => command.Id));
        var merged = sent[1];
        Assert.Equal("""{"brightness":55.0}""", HueJson.Encode(merged.Body["dimming"]));
        Assert.Equal("""{"xy":{"x":0.1,"y":0.2}}""", HueJson.Encode(merged.Body["color"]));
        // The folded command keeps the order of its settings.
        Assert.Equal(["dimming", "color"], merged.Body.Keys);
    }

    [Fact]
    public void RoomCommandsAreASecondApartAndDoNotHoldUpLights()
    {
        var time = new VirtualScheduler();
        var sent = new List<(long, string)>();
        var queue = new CommandQueue(time, command =>
        {
            sent.Add((time.NowMs, command.Key));
            return Task.CompletedTask;
        });

        queue.Submit(Group("g1"));
        queue.Submit(Group("g2"));
        queue.Submit(Light("a", 1.0));
        time.AdvanceUntilIdle();

        Assert.Equal([(0L, "grouped_light/g1"), (125L, "light/a"), (1_000L, "grouped_light/g2")], sent);
    }

    [Fact]
    public void AFailureIsReportedAndTheCommandDropped()
    {
        var time = new VirtualScheduler();
        var failures = new List<string>();
        var successes = new List<string>();
        var queue = new CommandQueue(
            time,
            command => command.Id == "a" ? Task.FromException(new HueException.Unreachable()) : Task.CompletedTask,
            onFailure: (command, error) => failures.Add($"{command.Id}:{error.GetType().Name}"),
            onSuccess: command => successes.Add(command.Id));

        queue.Submit(Light("a", 1.0));
        queue.Submit(Light("b", 2.0));
        time.AdvanceUntilIdle();

        Assert.Equal(["a:Unreachable"], failures);
        Assert.Equal(["b"], successes);
        Assert.Equal(0, queue.PendingCount);
        Assert.True(queue.IsIdle);
    }

    [Fact]
    public void AFailureThatComesLaterOrIsThrownAtOnceIsReportedTheSameWay()
    {
        var time = new VirtualScheduler();
        var failures = new List<string>();
        var queue = new CommandQueue(
            time,
            async command =>
            {
                if (command.Id == "thrown") throw new HueException.Unreachable();
                await time.Delay(30);
                throw new HueException.Unauthorized();
            },
            onFailure: (command, error) => failures.Add($"{command.Id}:{error.GetType().Name}"));

        queue.Submit(Light("thrown", 1.0));
        queue.Submit(Light("late", 2.0));
        time.AdvanceUntilIdle();

        Assert.Equal(["thrown:Unreachable", "late:Unauthorized"], failures);
        Assert.True(queue.IsIdle);
    }

    [Fact]
    public void TooManyRequestsPausesSendingForASecond()
    {
        var time = new VirtualScheduler();
        var sent = new List<(long, string)>();
        var failures = new List<string>();
        var queue = new CommandQueue(
            time,
            command =>
            {
                sent.Add((time.NowMs, command.Id));
                return command.Id == "a" ? Task.FromException(new HueException.RateLimited()) : Task.CompletedTask;
            },
            onFailure: (command, _) => failures.Add(command.Id));

        queue.Submit(Light("a", 1.0));
        queue.Submit(Light("b", 2.0));
        time.AdvanceUntilIdle();

        Assert.Equal(["a"], failures);
        Assert.Equal([(0L, "a"), (1_000L, "b")], sent);
    }

    [Fact]
    public void AtMostThreeRequestsWaitForAnAnswer()
    {
        var time = new VirtualScheduler();
        var started = 0;
        var queue = new CommandQueue(time, _ =>
        {
            started += 1;
            return time.Delay(10_000);
        });

        for (var index = 0; index < 5; index++) queue.Submit(Light($"light{index}", 1.0));
        time.AdvanceBy(5_000);
        Assert.Equal(3, started);

        time.AdvanceUntilIdle();
        Assert.Equal(5, started);
    }

    [Fact]
    public void ClearDropsWhatHasNotBeenSent()
    {
        var time = new VirtualScheduler();
        var sent = new List<string>();
        var queue = new CommandQueue(time, command =>
        {
            sent.Add(command.Id);
            return Task.CompletedTask;
        });

        queue.Submit(Light("a", 1.0));
        queue.Submit(Light("b", 2.0));
        queue.Submit(Light("c", 3.0));
        queue.Clear();
        time.AdvanceUntilIdle();

        Assert.Equal(["a"], sent);
        Assert.Equal(0, queue.PendingCount);
    }
}
