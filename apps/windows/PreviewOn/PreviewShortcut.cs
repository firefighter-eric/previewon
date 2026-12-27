using QueueTimer = Microsoft.UI.Dispatching.DispatcherQueueTimer;
using View = PreviewOn.ExplorerSelection.View;

namespace PreviewOn;

/// <summary>Track Explorer focus on the UI thread while selection checks run on the Shell worker.</summary>
internal sealed class PreviewShortcut : IDisposable
{
    internal delegate View? ReadFocus(out bool inExplorer);
    internal static readonly int[] RetryDelays = [50, 100, 200];
    private const int RecoveryDelay = 750;
    private readonly QueueTimer timer;
    private readonly ReadFocus focus;
    private readonly Func<View, Task<bool>> hasSelection;
    private readonly Func<bool> register;
    private readonly Action unregister;
    private int retryIndex, revision;
    private bool checking, stopped = true;
    internal View? Armed { get; private set; }

    internal PreviewShortcut(QueueTimer timer, ReadFocus focus, Func<View, Task<bool>> hasSelection,
        Func<bool> register, Action unregister)
    {
        this.timer = timer;
        this.focus = focus;
        this.hasSelection = hasSelection;
        this.register = register;
        this.unregister = unregister;
        timer.IsRepeating = false;
        timer.Tick += Check;
    }

    internal void Refresh()
    {
        var current = focus(out bool inExplorer);
        if (!inExplorer) { Stop(); return; }
        ++revision;
        stopped = false;
        // A press can arrive before the Shell query finishes. Only reserve
        // Space provisionally in the file list, never in an edit control.
        if (current != Armed) Disarm();
        if (current is { } view) TryArm(view);
        retryIndex = 0;
        Schedule(10);
    }

    private void Schedule(int milliseconds)
    {
        timer.Interval = TimeSpan.FromMilliseconds(milliseconds);
        timer.Start();
    }

    private void Retry()
    {
        Disarm();
        // Explorer may never send a second event for the same selected item.
        Schedule(retryIndex < RetryDelays.Length ? RetryDelays[retryIndex++] : RecoveryDelay);
    }

    private async void Check(QueueTimer sender, object args)
    {
        if (stopped || checking) return;
        int started = revision;
        checking = true;
        try
        {
            var current = focus(out bool inExplorer);
            if (!inExplorer) { Stop(); return; }
            if (current != Armed) Disarm();
            if (current is not { } view) { Retry(); return; }
            bool selected = await hasSelection(view);
            // A previous tab's delayed reply must not cancel a newer registration.
            if (started != revision) return;
            if (!selected || view != focus(out _) || !TryArm(view)) Retry();
        }
        catch { if (started == revision) Retry(); }
        finally
        {
            checking = false;
            if (!stopped && started != revision && !timer.IsRunning) Schedule(10);
        }
    }

    private bool TryArm(View view)
    {
        if (Armed == view) return true;
        if (!register()) return false;
        Armed = view;
        return true;
    }

    private void Disarm()
    {
        if (Armed != null) unregister();
        Armed = null;
    }

    internal void Stop()
    {
        ++revision;
        stopped = true;
        timer.Stop();
        Disarm();
    }

    public void Dispose()
    {
        Stop();
        timer.Tick -= Check;
    }
}
