namespace LightOfHuedot.Core.Tests;

/// <summary>
/// A scheduler with a clock the test moves by hand, so nothing ever really waits. Actions run in the order of
/// their time, and in the order they were asked for when the time is the same.
/// </summary>
public sealed class VirtualScheduler : IScheduler
{
    private sealed class Entry(double at, long order, Action action) : IDisposable
    {
        public double At { get; } = at;
        public long Order { get; } = order;
        public Action Action { get; } = action;
        public bool Cancelled { get; private set; }

        public void Dispose() => Cancelled = true;
    }

    private readonly object _gate = new();
    private readonly List<Entry> _entries = [];
    private double _now;
    private long _order;

    public long NowMs => (long)_now;

    public IDisposable After(double delayMs, Action action)
    {
        lock (_gate)
        {
            var entry = new Entry(_now + Math.Max(0.0, delayMs), _order++, action);
            _entries.Add(entry);
            return entry;
        }
    }

    public void Post(Action action) => After(0.0, action);

    /// <summary>Runs everything that is due right now, and whatever that makes due right now.</summary>
    public void RunCurrent() => RunUntil(_now);

    /// <summary>Moves the clock on by <paramref name="ms"/>, running everything that comes due on the way.</summary>
    public void AdvanceBy(double ms) => RunUntil(_now + ms);

    /// <summary>Runs everything there is to run, however far in the future, moving the clock along.</summary>
    public void AdvanceUntilIdle()
    {
        for (var rounds = 0; rounds < 1_000_000; rounds++)
        {
            double? next;
            lock (_gate)
            {
                _entries.RemoveAll(entry => entry.Cancelled);
                next = _entries.Count == 0 ? null : _entries.Min(entry => entry.At);
            }
            if (next is not { } at) return;
            RunUntil(Math.Max(at, _now));
        }
        throw new InvalidOperationException("The scheduler never comes to rest.");
    }

    /// <summary>How many actions are waiting for their time.</summary>
    public int Waiting
    {
        get
        {
            lock (_gate) return _entries.Count(entry => !entry.Cancelled);
        }
    }

    private void RunUntil(double until)
    {
        while (true)
        {
            Entry? next;
            lock (_gate)
            {
                _entries.RemoveAll(entry => entry.Cancelled);
                next = _entries.Where(entry => entry.At <= until).OrderBy(entry => entry.At).ThenBy(entry => entry.Order).FirstOrDefault();
                if (next is null) break;
                _entries.Remove(next);
                _now = Math.Max(_now, next.At);
            }
            next.Action();
        }
        _now = Math.Max(_now, until);
    }
}
