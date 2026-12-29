namespace LightOfHuedot.Core;

/// <summary>
/// Feeds commands to the bridge no faster than it can pass them on to the lamps.
///
/// - One send every <c>intervalMs</c>; room-wide (<c>grouped_light</c>) sends at least <c>groupIntervalMs</c> apart.
/// - At most <c>maxInFlight</c> requests waiting for an answer.
/// - A newer command for a light that still has one waiting is folded into it, so a backlog never plays out
///   stale states; the waiting command keeps its place in the line.
/// - A failed command is reported and dropped; "too many requests" also pauses sending for <c>backoffMs</c>.
///
/// Pacing uses the scheduler only (never the wall clock), so tests can drive it with virtual time. All calls
/// and callbacks happen on the scheduler's one thread (the window's thread in the app).
/// </summary>
public sealed class CommandQueue(
    IScheduler scheduler,
    Func<HueCommand, Task> send,
    Action<HueCommand, Exception>? onFailure = null,
    Action<HueCommand>? onSuccess = null,
    long intervalMs = 125,
    long groupIntervalMs = 1_000,
    int maxInFlight = 3,
    long backoffMs = 1_000)
{
    private readonly OrderedDictionary<string, HueCommand> _pending = new();
    private int _inFlight;
    private bool _cooling;
    private bool _groupCooling;
    private bool _backingOff;
    private IDisposable? _backoff;

    public int PendingCount => _pending.Count;

    /// <summary>True when nothing is waiting to be sent and no request is still waiting for its answer.</summary>
    public bool IsIdle => _pending.Count == 0 && _inFlight == 0;

    public void Submit(HueCommand command)
    {
        // Writing to a key that is already present keeps its position.
        _pending[command.Key] = _pending.TryGetValue(command.Key, out var waiting) ? waiting.MergedWith(command) : command;
        Pump();
    }

    /// <summary>Drops everything that has not been sent yet. Requests already on their way are left to finish.</summary>
    public void Clear() => _pending.Clear();

    /// <summary>
    /// Drops the waiting commands with these keys (<see cref="HueCommand.Key"/>), and leaves the others in
    /// line: what one place stops sending is no business of the other places on the bridge.
    /// </summary>
    public void Drop(IEnumerable<string> keys)
    {
        foreach (var key in keys) _pending.Remove(key);
    }

    private void Pump()
    {
        if (_cooling || _backingOff || _inFlight >= maxInFlight) return;
        HueCommand? next = null;
        foreach (var (_, candidate) in _pending)
        {
            if (candidate.IsGroup && _groupCooling) continue;
            next = candidate;
            break;
        }
        if (next is not { } command) return;
        _pending.Remove(command.Key);

        _cooling = true;
        scheduler.After(intervalMs, () =>
        {
            _cooling = false;
            Pump();
        });
        if (command.IsGroup)
        {
            _groupCooling = true;
            scheduler.After(groupIntervalMs, () =>
            {
                _groupCooling = false;
                Pump();
            });
        }

        _inFlight += 1;
        scheduler.Post(() => Send(command));
    }

    private void Send(HueCommand command)
    {
        Task sending;
        try
        {
            sending = send(command);
        }
        catch (Exception error)
        {
            sending = Task.FromException(error);
        }
        if (sending.IsCompleted)
        {
            Finished(command, sending);
            return;
        }
        // The answer comes on a network thread; what follows from it happens on the scheduler's thread.
        sending.ContinueWith(
            done => scheduler.Post(() => Finished(command, done)),
            CancellationToken.None,
            TaskContinuationOptions.ExecuteSynchronously,
            TaskScheduler.Default);
    }

    private void Finished(HueCommand command, Task sent)
    {
        try
        {
            if (sent.IsCompletedSuccessfully)
            {
                onSuccess?.Invoke(command);
            }
            else if (!sent.IsCanceled)
            {
                var error = sent.Exception?.GetBaseException() ?? new InvalidOperationException("The command was not sent.");
                if (error is not OperationCanceledException)
                {
                    if (error is HueException.RateLimited) BackOff();
                    onFailure?.Invoke(command, error);
                }
            }
        }
        finally
        {
            _inFlight -= 1;
            Pump();
        }
    }

    private void BackOff()
    {
        _backingOff = true;
        _backoff?.Dispose();
        _backoff = scheduler.After(backoffMs, () =>
        {
            _backingOff = false;
            Pump();
        });
    }
}
