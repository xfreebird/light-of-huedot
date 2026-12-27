using System.Diagnostics;

namespace LightOfHuedot.Core;

/// <summary>
/// Where everything that is paced gets its time from: the show engine's frames, the command queue's sends and
/// the waits in between. The app runs it on its window's thread; tests run a made-up clock, so no test waits.
/// Every action runs on the scheduler's one thread, never inside the call that asked for it.
/// </summary>
public interface IScheduler
{
    /// <summary>Milliseconds on a clock that only moves forward.</summary>
    long NowMs { get; }

    /// <summary>Runs <paramref name="action"/> after <paramref name="delayMs"/>. Dispose what comes back to call it off.</summary>
    IDisposable After(double delayMs, Action action);

    /// <summary>Runs <paramref name="action"/> as soon as the thread is free.</summary>
    void Post(Action action);
}

public static class SchedulerExtensions
{
    /// <summary>A wait of <paramref name="delayMs"/> on the scheduler's clock; it ends early, as cancelled, with <paramref name="cancel"/>.</summary>
    public static Task Delay(this IScheduler scheduler, double delayMs, CancellationToken cancel = default)
    {
        if (cancel.IsCancellationRequested) return Task.FromCanceled(cancel);
        var done = new TaskCompletionSource();
        var timer = scheduler.After(delayMs, () => done.TrySetResult());
        if (cancel.CanBeCanceled)
        {
            var registration = cancel.Register(() =>
            {
                timer.Dispose();
                done.TrySetCanceled(cancel);
            });
            done.Task.ContinueWith(
                static (_, state) => ((CancellationTokenRegistration)state!).Dispose(),
                registration,
                CancellationToken.None,
                TaskContinuationOptions.ExecuteSynchronously,
                TaskScheduler.Default);
        }
        return done.Task;
    }
}

/// <summary>
/// The scheduler the app uses: real time, with every action handed to one <see cref="SynchronizationContext"/>,
/// which is the window's thread.
/// </summary>
public sealed class ContextScheduler(SynchronizationContext context) : IScheduler
{
    private readonly Stopwatch _clock = Stopwatch.StartNew();

    public long NowMs => _clock.ElapsedMilliseconds;

    public void Post(Action action) => context.Post(static state => ((Action)state!)(), action);

    public IDisposable After(double delayMs, Action action)
    {
        var pending = new Pending(action);
        var due = double.IsFinite(delayMs) ? (long)Math.Clamp(Math.Ceiling(delayMs), 0, int.MaxValue) : 0;
        pending.Timer = new Timer(
            static state => ((Pending)state!).Fire(),
            pending,
            Timeout.InfiniteTimeSpan,
            Timeout.InfiniteTimeSpan);
        pending.Context = context;
        pending.Timer.Change(due, Timeout.Infinite);
        return pending;
    }

    private sealed class Pending(Action action) : IDisposable
    {
        private volatile bool _cancelled;
        public Timer? Timer;
        public SynchronizationContext? Context;

        public void Fire() => Context?.Post(static state => ((Pending)state!).Run(), this);

        private void Run()
        {
            if (_cancelled) return;
            Timer?.Dispose();
            action();
        }

        public void Dispose()
        {
            _cancelled = true;
            Timer?.Dispose();
        }
    }
}
